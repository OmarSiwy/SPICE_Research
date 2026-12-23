// What a parabola costs beside a replay's test: r7c-bend's `tangent`, in f32 storage (as a program would keep it) and f64 arithmetic, over
// 4,343 transistors, a third of them picked at random as a list, 48 numbers of curvature each. Median of 101 passes, ns a transistor.
//     g++ -std=c++17 -O3 -march=native -ffp-contract=off tangent_time.cpp -o /tmp/r7c/tangent && timed.sh /tmp/r7c/tangent
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <random>
#include <vector>
struct Model { double at[4], f[4], g[16], q[4], c[16]; };
struct Curved { float H[3][3][8]; };           // the row last, so that the eight rows are one vector
int main() {
    const int n = 4343;
    std::mt19937 pick(1);
    std::uniform_real_distribution<double> u(-1, 1);
    std::vector<Model> from(n), to(n);
    std::vector<Curved> curved(n);
    std::vector<double> point(4 * n);
    for (auto& m : from) for (double* p = m.at; p < m.at + 44; p++) *p = u(pick);
    for (auto& c : curved) for (float* p = &c.H[0][0][0]; p < &c.H[0][0][0] + 72; p++) *p = u(pick);
    for (double& v : point) v = u(pick);
    std::vector<int> list;
    for (int i = 0; i < n; i++) if (pick() % 3 == 0) list.push_back(i);
    static const int T[3] = {0, 1, 3};
    std::vector<double> times;
    for (int pass = 0; pass < 101; pass++) {
        const auto began = std::chrono::steady_clock::now();
        for (int i : list) {
            const Model& a = from[i]; Model& m = to[i]; const double* p = &point[4 * i];
            double d[3], h[3][8], s[3][8], value[8] = {}, sum[8] = {};
            for (int k = 0; k < 3; k++) d[k] = (p[T[k]] - p[2]) - (a.at[T[k]] - a.at[2]);
            for (int k = 0; k < 3; k++) for (int r = 0; r < 8; r++) h[k][r] = curved[i].H[k][0][r] * d[0] + curved[i].H[k][1][r] * d[1] + curved[i].H[k][2][r] * d[2];
            for (int k = 0; k < 3; k++) for (int r = 0; r < 4; r++) { s[k][r] = a.g[4 * r + T[k]]; s[k][r + 4] = a.c[4 * r + T[k]]; }
            for (int k = 0; k < 3; k++) for (int r = 0; r < 8; r++) { value[r] += (s[k][r] + .5 * h[k][r]) * d[k]; s[k][r] += h[k][r]; sum[r] += h[k][r]; }
            for (int r = 0; r < 4; r++) {
                for (int k = 0; k < 3; k++) { m.g[4 * r + T[k]] = s[k][r]; m.c[4 * r + T[k]] = s[k][r + 4]; }
                m.g[4 * r + 2] = a.g[4 * r + 2] - sum[r]; m.c[4 * r + 2] = a.c[4 * r + 2] - sum[r + 4];
                m.f[r] = a.f[r] + value[r]; m.q[r] = a.q[r] + value[r + 4]; m.at[r] = p[r];
            }
        }
        times.push_back(std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - began).count() / list.size());
        point[pass] += to[list[pass]].f[0] * 1e-9;
    }
    std::sort(times.begin(), times.end());
    std::printf("%zu transistors: %.1f ns each in the median, %.1f to %.1f\n", list.size(), times[50], times[10], times[90]);
}
