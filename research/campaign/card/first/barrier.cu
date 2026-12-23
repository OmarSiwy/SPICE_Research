// What a meeting of all blocks inside one kernel costs, against ending the kernel and launching the next.
//   barrier [repeats] [blocks a processor at most: 8; 4 on an RTX 3070, which holds 1,024 threads]
//                                      g++ -O2 -std=c++17 -pthread -x c++ barrier.cu   checks the meeting itself with threads as blocks
// Phase p of the work writes y[e] from an x far away, which another block wrote in phase p - 1: an answer equal to the
// launches' in every bit (both products are exact, so that a fused multiply-add changes nothing) says that every phase saw all of the one before it. A block that waits 0.2 s gives up.
// Line, before its first run: dead when a meeting costs over 2 us on an H100 with the card full of blocks (the slope between 50
// and 1,050 empty phases), or a bit differs. With work: said beside it, no line.
#include "both.hpp"
#include <atomic>
#include <thread>

struct Meeting { int arrived, open, stuck; };
HD void phase(const double* x, double* y, int N, int p, int e) { const int from = (int)((e + (long long)N / 2 + p * 7919LL) % N); y[e] = .5 * x[from] + 0x1p-10 * (e & 1023) + 1; }

#ifdef CARD
__device__ __forceinline__ void meet(Meeting* m, int round, int blocks) {
    __threadfence();
    __syncthreads();
    if (threadIdx.x == 0) {
        if (atomicAdd(&m->arrived, 1) + 1 == blocks * round) { __threadfence(); atomicExch(&m->open, round); }
        else { const long long began = clock64(); while (*(volatile int*)&m->open < round && !*(volatile int*)&m->stuck) if (clock64() - began > 400000000LL) atomicExch(&m->stuck, round); }
    }
    __syncthreads();
    __threadfence();
}
__global__ void live(double* x, double* y, int N, int phases, Meeting* m) {
    const int threads = gridDim.x * blockDim.x, me = blockIdx.x * blockDim.x + threadIdx.x;
    for (int p = 1; p <= phases; p++) {
        for (int e = me; e < N; e += threads) phase(x, y, N, p, e);
        meet(m, p, gridDim.x);
        double* z = x; x = y; y = z;
    }
}
__global__ void once(const double* x, double* y, int N, int p) { const int e = blockIdx.x * blockDim.x + threadIdx.x; if (e < N) phase(x, y, N, p, e); }
#endif

int main(int argc, char** argv) {
    const int repeats = argc > 1 ? std::atoi(argv[1]) : 40, P = 50, most = argc > 2 ? std::atoi(argv[2]) : 8;
    std::printf("== barrier on %s\n", card_name().c_str());
    bool same = true;
    double at_most = 0;
    for (int N : {0, 49092, 167104}) {                       // empty; 12 steps of digital_pll_use; 32 steps of logic_10k
        std::vector<double> start(std::max(N, 1), 1.0), want = start, other = start;
        for (int p = 1; p <= P; p++) { for (int e = 0; e < N; e++) phase(want.data(), other.data(), N, p, e); std::swap(want, other); }
#ifdef CARD
        double *x = put(start), *y = room<double>(start.size());
        Meeting* m = room<Meeting>(1);
        cudaDeviceProp prop; ok(cudaGetDeviceProperties(&prop, 0));
        auto check = [&](const char* what) { std::vector<double> got(start.size()); get(got, P % 2 ? y : x); const bool good = !N || !std::memcmp(got.data(), want.data(), 8 * got.size()); same = same && good; if (!good) std::printf("   %s: other bits than the host\n", what); };
        auto fresh = [&] { ok(cudaMemcpy(x, start.data(), 8 * start.size(), cudaMemcpyHostToDevice)); ok(cudaMemset(m, 0, sizeof *m)); wait(); };
        Times launched;
        if (N) { for (int r = 0; r < repeats; r++) { fresh(); const double t = now(); for (int p = 1; p <= P; p++) once<<<(N + PER - 1) / PER, PER>>>(p % 2 ? x : y, p % 2 ? y : x, N, p); wait(); if (r > 4) launched.add(now() - t); } check("launches"); std::printf("N %7d: %d launches %.1f us (p10 %.1f, p90 %.1f), %.2f each\n", N, P, launched.at(.5), launched.at(.1), launched.at(.9), launched.at(.5) / P); }
        for (int per : {1, 2, 4, most}) {
            const int blocks = prop.multiProcessorCount * per;
            double middle[2];
            for (int k = 0; k < (N ? 1 : 2); k++) {
                const int phases = k ? P + 1000 : P; Times t;
                Meeting left{};
                for (int r = 0; r < repeats && !left.stuck; r++) { fresh(); const double b = now(); live<<<blocks, PER>>>(x, y, N, phases, m); wait(); if (r > 4) t.add(now() - b); ok(cudaMemcpy(&left, m, sizeof left, cudaMemcpyDeviceToHost)); }
                if (left.stuck || left.open != phases) { std::printf("N %d: %d blocks a processor: STUCK in phase %d\n", N, per, left.stuck); same = false; break; }
                if (N) check("one kernel");
                middle[k] = t.at(.5);
                std::printf("N %7d: one kernel, %4d blocks (%d a processor), %4d phases: %.1f us (p10 %.1f, p90 %.1f)\n", N, blocks, per, phases, t.at(.5), t.at(.1), t.at(.9));
                if (k) { const double each = (middle[1] - middle[0]) / 1000; if (per == most) at_most = each; std::printf("   a meeting: %.3f us\n", each); }
            }
            std::fflush(stdout);
        }
#else
        // Blocks are threads of the machine; the meeting is the card's, on the same three numbers.
        (void)repeats;
        const int blocks = 4;
        std::vector<double> a = start, b = start;
        std::atomic<int> arrived{0}, open{0};
        std::vector<std::thread> all;
        for (int k = 0; k < blocks; k++) all.emplace_back([&, k] {
            double *x = a.data(), *y = b.data();
            for (int p = 1; p <= P; p++) {
                for (int e = k; e < N; e += blocks) phase(x, y, N, p, e);
                if (arrived.fetch_add(1) + 1 == blocks * p) open.store(p); else while (open.load() < p) std::this_thread::yield();
                std::swap(x, y);
            }
        });
        for (auto& t : all) t.join();
        const bool good = open == P && !std::memcmp((P % 2 ? b : a).data(), want.data(), 8 * want.size() * (N > 0));
        same = same && good;
        std::printf("N %7d: %d phases on %d threads: %s\n", N, P, blocks, good ? "the bits of one after another" : "OTHER BITS");
#endif
    }
    std::printf("BARRIER %.3f us a meeting, bits %s\n", at_most, same ? "equal" : "DIFFER");
    return same ? 0 : 1;
}
