// The transistor library alone: which kernel each card of a case was admitted to, and ns an evaluation by batch.
// kernel_time <case.txt>
#include "circuit.hpp"
#include "device.hpp"
#include <chrono>
#include <cstdio>
#include <vector>
int main(int, char** argv) {
    const Circuit c = Circuit::read(argv[1]);
    for (size_t k = 0; k < c.cards.size(); k++) {
        long used = 0;
        for (auto& d : c.devices) used += d.card == (int)k;
        printf("card %zu, %ld devices, kernel %d:", k, used, c.cards[k].kernel);
        for (size_t n : {1, 8, 64, 512}) {
            std::vector<std::array<double, 4>> x(n);
            std::vector<std::array<double, 40>> out(n);
            for (size_t j = 0; j < n; j++) x[j] = {.1 + 1e-3 * j, .7, 0, 0};
            const long repeats = 200000 / n;
            const auto t = std::chrono::steady_clock::now();
            for (long r = 0; r < repeats; r++) { x[r % n][0] += 1e-9; evaluate_points(c.cards[k], n, (const double(*)[4])x.data(), (double(*)[40])out.data()); }
            printf("  batch %zu: %.0f ns", n, std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t).count() / (repeats * n));
        }
        printf("\n");
    }
}
