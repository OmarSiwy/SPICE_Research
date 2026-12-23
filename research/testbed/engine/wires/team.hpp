// A team of threads that spin between regions, for the timed programs: `run(f)` calls f(t) on every thread and returns
// when all are done; inside, `wait()` is a barrier and `sum` a reduction whose result is the same on every thread.
#pragma once
#include <atomic>
#include <functional>
#include <pthread.h>
#include <thread>
#include <vector>

namespace wires {     // a-wires.cpp's own, beside engine/team.hpp

struct Team {
    const int size;
    explicit Team(int n) : size(n), parts(n) {
        for (int t = 1; t < n; t++) others.emplace_back([this, t] {
            for (int seen = 0;;) {
                int now;
                while ((now = begun.load(std::memory_order_acquire)) == seen) __builtin_ia32_pause();
                seen = now;
                if (!work) return;
                work->operator()(t);
                wait(t);
            }
        });
    }
    ~Team() { work = nullptr; begun.fetch_add(1, std::memory_order_release); for (auto& t : others) t.join(); }
    template <class F> void run(F&& f) {
        if (size == 1) { f(0); return; }
        const std::function<void(int)> body = std::ref(f);
        work = &body;
        begun.fetch_add(1, std::memory_order_release);
        f(0);
        wait(0);
    }
    void wait(int t) {
        if (size == 1) return;
        const int now = ++parts[t].round;
        if (arrived.fetch_add(1, std::memory_order_acq_rel) + 1 == size) { arrived.store(0, std::memory_order_relaxed); round.store(now, std::memory_order_release); return; }
        while (round.load(std::memory_order_acquire) != now) __builtin_ia32_pause();
    }
    // Adds up `count` values of every thread, in the order of the threads.
    void sum(int t, double* values, int count) {
        if (size == 1) return;
        for (int k = 0; k < count; k++) parts[t].value[k] = values[k];
        wait(t);
        for (int k = 0; k < count; k++) { double all = 0; for (const Part& p : parts) all += p.value[k]; values[k] = all; }
        wait(t);
    }
    void most_of(int t, double* values, int count) {
        if (size == 1) return;
        for (int k = 0; k < count; k++) parts[t].value[k] = values[k];
        wait(t);
        for (int k = 0; k < count; k++) for (const Part& p : parts) if (!(p.value[k] <= values[k])) values[k] = p.value[k];
        wait(t);
    }
    void most(int t, double& value) {
        if (size == 1) return;
        parts[t].value[0] = value;
        wait(t);
        for (const Part& p : parts) if (!(p.value[0] <= value)) value = p.value[0];
        wait(t);
    }
    static int cut(int n, int t, int size, int by = 1) { return t == size ? n : int((long)n * t / size) / by * by; }
    int from(int n, int t, int by = 1) const { return cut(n, t, size, by); }
    int to(int n, int t, int by = 1) const { return cut(n, t + 1, size, by); }

private:
    static const int most_values = 128;
    struct alignas(64) Part { int round = 0; double value[most_values]; };
    std::vector<Part> parts;
    std::vector<std::thread> others;
    const std::function<void(int)>* work = nullptr;
    alignas(64) std::atomic<int> begun{0};
    alignas(64) std::atomic<int> arrived{0};
    alignas(64) std::atomic<int> round{0};
};

} // namespace wires
