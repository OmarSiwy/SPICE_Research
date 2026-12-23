// A team of threads that spin between regions, for the timed programs: `run(f)` calls f(t) on every thread and returns
// when all are done; inside, `wait()` is a barrier, and `alone(t, who, g)` one inside which thread `who` alone runs g: g sees
// all that the others wrote before it, they all that g wrote. A reduction is an `alone` over values that the threads left in
// places of their own.
#pragma once
#include <algorithm>
#include <atomic>
#include <functional>
#include <pthread.h>
#include <thread>
#include <vector>
#include <x86intrin.h>

// What a run on one thread says of one on as many cores as there are parts: between two meetings the longest part counts, and
// what one thread does alone counts whole. Of a phase of the program: the sum of the parts' times, the path, and the meetings.
struct Trace {
    bool on = false;
    struct Phase { unsigned long long parts = 0, path = 0, alone = 0; long meetings = 0; };
    std::vector<Phase> phases = std::vector<Phase>(9);
    int phase = 0;
    std::vector<unsigned long long> since;          // by part, since the last meeting: its own work and its waits
    template <class F> void part(int p, F&& f) { parts(p, p + 1, f); }
    // Work of the parts from lo to hi together: it begins when the last of them is there, and all go on when it is done.
    template <class F> void parts(int lo, int hi, F&& f) {
        const unsigned long long from = __rdtsc();
        f();
        const unsigned long long took = __rdtsc() - from;
        if ((int)since.size() < hi) since.resize(hi);
        const unsigned long long done = *std::max_element(since.begin() + lo, since.begin() + hi) + took;
        std::fill(since.begin() + lo, since.begin() + hi, done);
        phases[phase].parts += took;
    }
    void meet() {
        unsigned long long most = 0;
        for (auto& v : since) { most = std::max(most, v); v = 0; }
        phases[phase].path += most; phases[phase].meetings++;
    }
    // Work in pieces that go to whoever is free: at most an even share and the longest piece.
    void shared(unsigned long long all, unsigned long long longest, int cores) { phases[phase].parts += all; phases[phase].path += all / cores + (longest - longest / cores); }
};

struct Team {
    Trace trace;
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
        if (size == 1) { if (trace.on) trace.meet(); return; }
        const int now = ++parts[t].round;
        if (arrived.fetch_add(1, std::memory_order_acq_rel) + 1 == size) { arrived.store(0, std::memory_order_relaxed); round.store(now, std::memory_order_release); return; }
        while (round.load(std::memory_order_acquire) != now) __builtin_ia32_pause();
    }
    template <class F> void alone(int t, int who, F&& f) {
        if (size == 1) {
            if (!trace.on) { f(); return; }
            trace.meet();
            const unsigned long long from = __rdtsc();
            f();
            trace.phases[trace.phase].alone += __rdtsc() - from;
            return;
        }
        const int now = ++parts[t].round;
        if (t != who) { arrived.fetch_add(1, std::memory_order_acq_rel); while (round.load(std::memory_order_acquire) != now) __builtin_ia32_pause(); return; }
        while (arrived.load(std::memory_order_acquire) != size - 1) __builtin_ia32_pause();
        arrived.store(0, std::memory_order_relaxed);
        f();
        round.store(now, std::memory_order_release);
    }
    static int cut(int n, int t, int size, int by = 1) { return t == size ? n : int((long)n * t / size) / by * by; }
    int from(int n, int t, int by = 1) const { return cut(n, t, size, by); }
    int to(int n, int t, int by = 1) const { return cut(n, t + 1, size, by); }

private:
    struct alignas(64) Part { int round = 0; };
    std::vector<Part> parts;
    std::vector<std::thread> others;
    const std::function<void(int)>* work = nullptr;
    alignas(64) std::atomic<int> begun{0};
    alignas(64) std::atomic<int> arrived{0};
    alignas(64) std::atomic<int> round{0};
};
