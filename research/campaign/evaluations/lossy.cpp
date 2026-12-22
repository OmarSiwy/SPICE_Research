// es-ltra: what the history of a lossy line costs, and three ways to pay less. The line is the uniform RC line without
// end, whose current is sqrt(c / (r pi)) times the half-order integral of the voltage's slope: the kernel 1 / sqrt(t) has the
// long memory of ngspice's LTRA (which evaluates Bessel functions or erfc in the same place, so its loop costs more).
// Every accepted point sums over all segments before it, on steps of unlike length, as a transient makes them.
//   scalar      the loop as SPICE writes it
//   history     weights once a step, then each line's sum in eight lanes along the history (rounding differs)
//   lines       eight lines of one circuit at once: the times are shared, so are the weights; each line's sum in order (exact)
//   exponents   1 / sqrt(t) as a sum of exponentials, each moved on by one multiplication a step: no history at all
// Known answer: a ramp v = t gives 2 sqrt(t) times the constant; a ramp that stops gives 2 (sqrt(t) - sqrt(t - t0)).
//
// Kill lines, written before the first run: `history` or `lines` under 2x less time a line and step than `scalar` at 1,000
// points; `exponents` over 1e-5 relative error against the exact sum, or not the fastest at 1,000 points.
//   lossy <points> [repeats]; times count only under timed.sh
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>
using Vec = std::vector<double>;
static double now() { return std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
const int L = 8;

// Weights of 1 / sqrt(t) = 2 / sqrt(pi) * integral of exp(-t e^{2 u}) e^u du: the trapezoid in u, exact to rounding for its step.
static void exponents(double shortest, double longest, Vec& rate, Vec& weight) {
    const double step = .35, from = std::log(1e-3 / std::sqrt(longest)), to = std::log(5 / std::sqrt(shortest));
    // Below `from` the exponentials are one over the run: one constant term holds them.
    for (double u = from; u <= to; u += step) { rate.push_back(std::exp(2 * u)); weight.push_back(2 / std::sqrt(M_PI) * step * std::exp(u)); }
    weight[0] += 2 / std::sqrt(M_PI) * (std::exp(from) - .5 * step * std::exp(from));
}

int main(int argc, char** argv) {
    const int n = argc > 1 ? std::atoi(argv[1]) : 1000, repeats = argc > 2 ? std::atoi(argv[2]) : 5;
    std::mt19937_64 random(1);
    std::uniform_real_distribution<double> length(.2, 1);
    Vec t(n + 1, 0);
    for (int k = 1; k <= n; k++) t[k] = t[k - 1] + 10e-12 * length(random);
    std::vector<Vec> v(L, Vec(n + 1));
    const double stop = t[n] / 3;
    for (int l = 0; l < L; l++) for (int k = 0; k <= n; k++) v[l][k] = l == 0 ? t[k] / t[n] : l == 1 ? std::min(t[k], t[n / 3]) / t[n] : std::sin(l * 1e9 * t[k]);
    (void)stop;
    std::vector<Vec> slope(L, Vec(n)), scalar(L, Vec(n + 1)), history = scalar, lines = scalar, sums = scalar;
    for (int l = 0; l < L; l++) for (int k = 0; k < n; k++) slope[l][k] = (v[l][k + 1] - v[l][k]) / (t[k + 1] - t[k]);
    Vec interleaved(L * n);
    for (int k = 0; k < n; k++) for (int l = 0; l < L; l++) interleaved[L * k + l] = slope[l][k];
    double best[4] = {1e300, 1e300, 1e300, 1e300};
    size_t terms = 0;
    for (int repeat = 0; repeat < repeats; repeat++) {
        double t0 = now();
        for (int l = 0; l < L; l++) for (int m = 1; m <= n; m++) {
            double sum = 0, root = std::sqrt(t[m]);
            for (int k = 0; k < m; k++) { const double next = std::sqrt(t[m] - t[k + 1]); sum += slope[l][k] * (root - next); root = next; }
            scalar[l][m] = 2 * sum;
        }
        double t1 = now();
        best[0] = std::min(best[0], t1 - t0);
        Vec root(n + 1), w(n);
        for (int m = 1; m <= n; m++) {
            const double *at = t.data(), end = t[m];
            double *r = root.data(), *weight = w.data();
            #pragma omp simd simdlen(8)
            for (int k = 0; k <= m; k++) r[k] = std::sqrt(end - at[k]);
            #pragma omp simd simdlen(8)
            for (int k = 0; k < m; k++) weight[k] = r[k] - r[k + 1];
            for (int l = 0; l < L; l++) {
                double sum = 0;
                const double* s = slope[l].data();
                #pragma omp simd reduction(+ : sum) simdlen(8)
                for (int k = 0; k < m; k++) sum += s[k] * weight[k];
                history[l][m] = 2 * sum;
            }
        }
        double t2 = now();
        best[1] = std::min(best[1], t2 - t1);
        for (int m = 1; m <= n; m++) {
            double sum[L] = {}, root = std::sqrt(t[m]);
            for (int k = 0; k < m; k++) {
                const double next = std::sqrt(t[m] - t[k + 1]), w = root - next;
                #pragma omp simd simdlen(8)
                for (int l = 0; l < L; l++) sum[l] += interleaved[L * k + l] * w;
                root = next;
            }
            for (int l = 0; l < L; l++) lines[l][m] = 2 * sum[l];
        }
        double t3 = now();
        best[2] = std::min(best[2], t3 - t2);
        // The last segment is taken exactly; what lies a step or more behind goes through the exponentials.
        Vec rate, weight;
        double shortest = 1e300;
        for (int k = 0; k < n; k++) shortest = std::min(shortest, t[k + 1] - t[k]);
        exponents(shortest, t[n], rate, weight);
        const int E = terms = rate.size();
        Vec decay(E), gain(E);
        std::vector<Vec> state(L, Vec(E, 0));
        for (int m = 1; m <= n; m++) {
            const double h = t[m] - t[m - 1], before = m > 1 ? t[m - 1] - t[m - 2] : 0;
            for (int e = 0; e < E; e++) { decay[e] = std::exp(-rate[e] * h); gain[e] = -std::expm1(-rate[e] * before) / rate[e]; }
            for (int l = 0; l < L; l++) {
                double sum = 0, *z = state[l].data();
                const double last = m > 1 ? slope[l][m - 2] : 0;
                #pragma omp simd reduction(+ : sum) simdlen(8)
                for (int e = 0; e < E; e++) { z[e] = (z[e] + last * gain[e]) * decay[e]; sum += weight[e] * z[e]; }
                sums[l][m] = sum + 2 * slope[l][m - 1] * std::sqrt(h);
            }
        }
        best[3] = std::min(best[3], now() - t3);
    }
    // z keeps the integral over segments up to t[m-1], seen from t[m-1], then moved on by h: the order above does both.
    double known = 0, apart[3] = {}, size = 0;
    for (int m = 1; m <= n; m++) {
        known = std::max(known, std::fabs(scalar[0][m] - 2 * std::sqrt(t[m]) / t[n]) / (2 * std::sqrt(t[m]) / t[n]));
        const double held = 2 * (std::sqrt(t[m]) - std::sqrt(std::max(0., t[m] - t[n / 3]))) / t[n];
        known = std::max(known, std::fabs(scalar[1][m] - held) / held);
    }
    for (int l = 0; l < L; l++) {
        size = 0;
        for (double x : scalar[l]) size = std::max(size, std::fabs(x));
        for (int m = 1; m <= n; m++) { int j = 0; for (auto* w : {&history, &lines, &sums}) { apart[j] = std::max(apart[j], std::fabs((*w)[l][m] - scalar[l][m]) / size); j++; } }
    }
    std::printf("%d points, %d lines: scalar off the known answer by %.1e | ns a line and step: scalar %.0f, history %.0f (%.1fx, apart %.1e), lines %.0f (%.1fx, apart %.1e), %zu exponentials %.0f (%.1fx, apart %.1e)\n",
                n, L, known, best[0] / L / n, best[1] / L / n, best[0] / best[1], apart[0], best[2] / L / n, best[0] / best[2], apart[1], terms, best[3] / L / n, best[0] / best[3], apart[2]);
}
