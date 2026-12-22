// D-RM2: what it costs to move scattered devices in and out of full vector blocks, on the lists of a real run
// (cA11-latency's `trace`): 4 voltages gathered and 40 outputs written back a device, one array a field.
//   pack_time <case.txt> <trace>          times count only under timed.sh
#include "../../testbed/engine/circuit.hpp"
#include <chrono>
#include <cstdio>
#include <immintrin.h>
Card make_card(const std::string&) { return {nullptr, 1, 0}; }
static double now() { return std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

int main(int argc, char** argv) {
    if (argc < 3) return 2;
    const Circuit c = Circuit::read(argv[1]);
    const int N = c.nodes, D = c.devices.size(), fields = 40;
    std::vector<Ints> lists;
    std::vector<Vec> xs;
    FILE* f = std::fopen(argv[2], "rb");
    for (Vec x(N); std::fread(x.data(), 8, N, f) == (size_t)N;) {
        int n;
        if (std::fread(&n, 4, 1, f) != 1) break;
        Ints list(n);
        double skip;
        for (int& i : list) if (std::fread(&i, 4, 1, f) != 1 || std::fread(&skip, 8, 1, f) != 1) return 1;
        lists.push_back(list);
        xs.push_back(x);
    }
    std::vector<Ints> node(4, Ints(D));
    for (int i = 0; i < D; i++) for (int k = 0; k < 4; k++) node[k][i] = c.devices[i].node[k];
    std::vector<Vec> out(fields, Vec(D + 8));
    alignas(64) double block[44][8] = {};
    double best = 1e300, check = 0;
    long devices = 0;
    for (int repeat = 0; repeat < 5; repeat++) {
        double t = now();
        devices = 0;
        for (size_t round = 0; round < lists.size(); round++) {
            Ints& list = lists[round];
            const int n = list.size();
            for (int j = 0; j < n; j += 8) {
                const __mmask8 lanes = n - j >= 8 ? 255 : (1 << (n - j)) - 1;
                const __m256i id = _mm256_maskz_loadu_epi32(lanes, &list[j]);
                for (int k = 0; k < 4; k++) _mm512_store_pd(block[k], _mm512_i32gather_pd(_mm256_i32gather_epi32(node[k].data(), id, 4), xs[round].data(), 8));
                asm volatile("" : : "r"(block) : "memory");      // the kernel would run here
                for (int q = 0; q < fields; q++) _mm512_mask_i32scatter_pd(out[q].data(), lanes, id, _mm512_load_pd(block[4 + q]), 8);
            }
            devices += n;
        }
        best = std::min(best, now() - t);
        check += out[3][5];
    }
    std::printf("%s: %d devices, %.0f a round: %.1f ns a device moved, %.2f ns a value%s\n", argv[1], D, double(devices) / lists.size(), best / devices, best / devices / 44, check == 1 ? "!" : "");
}
