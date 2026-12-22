/* An AC sweep as one kernel: fill G + jwC, factor and solve fused, eight frequencies a vector, one pivot order.
 * Topic: ../06-linear-solver.md   Source: ../sources/r5/solver/REPORT.md (S3; ac.c, cut down to a banded amplifier)
 * Run: gcc -O3 -march=native -ffp-contract=off ac_lanes.c -lm -o /tmp/ac && /tmp/ac
 * Checks: every frequency's bits equal its one-point sweep (width 1 is the oracle), and the KCL residual. */
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
typedef double V8 __attribute__((vector_size(64)));
typedef double V1 __attribute__((vector_size(8)));
enum { N = 100, POINTS = 1000 }; /* a chain of RC stages with gain: row i reads i-1, i and i+1 */
static double g_low[N], g_mid[N], g_high[N], c_low[N], c_mid[N], c_high[N], w[POINTS];

/* The same body at width 1 and at width 8. Real and imaginary parts are split; the reciprocal pivot is folded into a
 * running growth maximum instead of a branch, so a lane that needs another pivot order is found after the sweep. */
#define SWEEP(NAME, V, W)                                                                                              \
    __attribute__((noinline)) static double NAME(double *re, double *im) {                                             \
        V worst = {0}, dr[N], di[N], yr[N], yi[N], ur[N], ui[N];                                                       \
        for (int f = 0; f < POINTS; f += W) {                                                                          \
            V omega; memcpy(&omega, w + f, sizeof omega);                                                              \
            V pr = {0}, pi = {0}; /* the row above, already eliminated */                                              \
            for (int i = 0; i < N; i++) {                                                                              \
                V ar = g_mid[i] + (V){0}, ai = omega * c_mid[i], br = (i == 0) + (V){0}, bi = {0};                     \
                ur[i] = g_high[i] + (V){0}; ui[i] = omega * c_high[i];                                                 \
                if (i) {                                                                                               \
                    const V xr = g_low[i] + (V){0}, xi = omega * c_low[i];                                             \
                    const V lr = xr * pr - xi * pi, li = xr * pi + xi * pr; /* times the pivot's reciprocal */         \
                    ar -= lr * ur[i - 1] - li * ui[i - 1]; ai -= lr * ui[i - 1] + li * ur[i - 1];                      \
                    br -= lr * yr[i - 1] - li * yi[i - 1]; bi -= lr * yi[i - 1] + li * yr[i - 1];                      \
                }                                                                                                      \
                const V size = 1.0 / (ar * ar + ai * ai);                                                              \
                pr = ar * size; pi = -ai * size; dr[i] = pr; di[i] = pi; yr[i] = br; yi[i] = bi;                       \
                const __typeof__(size > worst) over = size > worst; /* a mask, not a branch */                         \
                worst = (V)(((__typeof__(over))size & over) | ((__typeof__(over))worst & ~over));                      \
            }                                                                                                          \
            for (int i = N - 1; i >= 0; i--) {                                                                         \
                V tr = yr[i], ti = yi[i];                                                                              \
                if (i + 1 < N) { tr -= ur[i] * yr[i + 1] - ui[i] * yi[i + 1]; ti -= ur[i] * yi[i + 1] + ui[i] * yr[i + 1]; } \
                yr[i] = tr * dr[i] - ti * di[i]; yi[i] = tr * di[i] + ti * dr[i];                                      \
                memcpy(re + (size_t)i * POINTS + f, yr + i, sizeof(V)); memcpy(im + (size_t)i * POINTS + f, yi + i, sizeof(V)); \
            }                                                                                                          \
        }                                                                                                              \
        double most = 0;                                                                                               \
        for (int l = 0; l < W; l++) most = fmax(most, worst[l]);                                                       \
        return most;                                                                                                   \
    }
SWEEP(sweep1, V1, 1)
SWEEP(sweep8, V8, 8)

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }
static double re1[N * POINTS], im1[N * POINTS], re8[N * POINTS], im8[N * POINTS];

int main(void) {
    for (int i = 0; i < N; i++) {
        g_mid[i] = 2e-3 + 1e-5 * i; g_low[i] = i % 5 ? -1e-3 : -4e-3; g_high[i] = -1e-3;
        c_mid[i] = 3e-15; c_low[i] = c_high[i] = -1e-15;
    }
    for (int f = 0; f < POINTS; f++) w[f] = 2 * M_PI * pow(10, 3 + 7.0 * f / POINTS);
    double t1 = 1, t8 = 1, growth = 0;
    for (int r = 0; r < 20; r++) {
        double t = now(); sweep1(re1, im1); t1 = fmin(t1, now() - t);
        t = now(); growth = sweep8(re8, im8); t8 = fmin(t8, now() - t);
    }
    double residual = 0;
    for (int f = 0; f < POINTS; f++)
        for (int i = 0; i < N; i++) {
            double r = -(i == 0), m = 0;
            const double g[3] = {g_low[i], g_mid[i], g_high[i]}, c[3] = {c_low[i], c_mid[i], c_high[i]};
            for (int k = 0; k < 3; k++) {
                const int j = i + k - 1; if (j < 0 || j >= N) continue;
                const double xr = re8[j * POINTS + f], xi = im8[j * POINTS + f];
                r += g[k] * xr - w[f] * c[k] * xi; m += g[k] * xi + w[f] * c[k] * xr;
            }
            residual = fmax(residual, hypot(r, m));
        }
    const int equal = !memcmp(re1, re8, sizeof re1) && !memcmp(im1, im8, sizeof im1);
    printf("%d points: width 1 %.0f ns a point, width 8 %.0f ns (%.1fx); bits equal %s; residual %.1e; growth %.1e\n",
           POINTS, t1 * 1e9 / POINTS, t8 * 1e9 / POINTS, t1 / t8, equal ? "yes" : "NO", residual, growth);
    return !(equal && residual < 1e-9);
}
