/* Shows: the device side of first-order replay. Per element: the move since its last evaluation; if quiet,
 * f = f_ref + G dv, else append it to a pending list. The list is then evaluated in full vectors of 8 and gives
 * new references. An element whose Vds changed sign is never quiet; nor is one with a NaN voltage.
 * Checks: the error falls with the square of the threshold, is larger without the sign rule, and the bytes
 * do not depend on where a worker's range starts.
 * Topic: ../10-device-evaluation.md   Source: r5/timeloop exp/replay_bench.c, section 2.1; r5/small section 2
 * Run: gcc -O3 -march=native -ffp-contract=off replay_device_side.c -o /tmp/replay -lm && /tmp/replay */
#include <math.h>
#include <stdio.h>
#include <string.h>
#define N 4096
#define W 8
enum { G, D, S, T };
typedef struct { double v[T][N], f[N], g[T][N]; } Plane; /* one array a field */
static double x[T][N], step[T][N], start[T][N];
static Plane now, ref;

/* A symmetric square-law transistor plus a term in |vds|, the kink BSIM4's charges have at vds = 0. */
static void evaluate(double in[T][W], double *f, double out[T][W]) {
    for (int l = 0; l < W; l++) {
        double vg = in[G][l], vd = in[D][l], vs = in[S][l], hi = fmax(vd, vs), lo = fmin(vd, vs), vds = hi - lo;
        double ov = fmax(vg - lo - 0.4, 0), sign = vd < vs ? -1 : 1, u = fmin(vds, ov), k = 1e-3, m = 1 + 0.3 * vds, kink = 2e-5;
        double core = k * (ov - 0.5 * u) * u, di_ov = k * u * m, di_vds = k * (ov - u) * m + 0.3 * core;
        double d_lo = -(ov > 0 ? di_ov : 0) - di_vds;
        f[l] = sign * core * m + kink * vds;
        out[G][l] = sign * (ov > 0 ? di_ov : 0);
        out[D][l] = (vd < vs ? -d_lo : di_vds) + sign * kink;
        out[S][l] = (vd < vs ? -di_vds : d_lo) - sign * kink;
    }
}

/* Elements first .. end. `sign_rule`: refuse replay when Vds changed sign. Returns the evaluations made. */
static int stage(double threshold, int sign_rule, int first, int end) {
    static int pending[N];
    int count = 0;
    for (int e = first; e < end; e++) {
        double a = x[G][e] - ref.v[G][e], b = x[D][e] - ref.v[D][e], c = x[S][e] - ref.v[S][e];
        int quiet = (fabs(a) <= threshold) & (fabs(b) <= threshold) & (fabs(c) <= threshold);
        int flip = (x[D][e] - x[S][e] < 0) != (ref.v[D][e] - ref.v[S][e] < 0);
        now.f[e] = ref.f[e] + (ref.g[G][e] * a + ref.g[D][e] * b + ref.g[S][e] * c);
        pending[count] = e;
        count += (!quiet) | (sign_rule & flip);
    }
    for (int at = 0; at < count; at += W) {
        double in[T][W], f[W], g[T][W];
        for (int l = 0; l < W; l++) for (int k = 0; k < T; k++) /* a short tail repeats its last element */
            in[k][l] = x[k][pending[at + l < count ? at + l : count - 1]];
        evaluate(in, f, g);
        for (int l = 0; l < W && at + l < count; l++) {
            int e = pending[at + l];
            now.f[e] = ref.f[e] = f[l];
            for (int k = 0; k < T; k++) ref.g[k][e] = g[k][l], ref.v[k][e] = in[k][l];
        }
    }
    return count;
}

/* Two iterates, `threshold` apart, on two workers' ranges cut at `cut`; the worst error of the second. */
static double run(double threshold, int sign_rule, int cut, int *evaluations) {
    for (int k = 0; k < T; k++) for (int e = 0; e < N; e++) ref.v[k][e] = NAN; /* nothing evaluated yet */
    memcpy(x, start, sizeof x);
    stage(threshold, sign_rule, 0, cut), stage(threshold, sign_rule, cut, N);
    for (int k = 0; k < T; k++) for (int e = 0; e < N; e++) x[k][e] = start[k][e] + threshold * step[k][e];
    *evaluations = stage(threshold, sign_rule, 0, cut) + stage(threshold, sign_rule, cut, N);
    double worst = 0;
    for (int at = 0; at < N; at += W) {
        double in[T][W], f[W], g[T][W];
        for (int k = 0; k < T; k++) memcpy(in[k], &x[k][at], sizeof in[k]);
        evaluate(in, f, g);
        for (int l = 0; l < W; l++) worst = fmax(worst, fabs(f[l] - now.f[at + l]));
    }
    return worst;
}

static double uniform(void) {
    static unsigned r = 1;
    return ((r = r * 1664525u + 1013904223u) >> 8) / (double)(1 << 24);
}

int main(void) {
    for (int e = 0; e < N; e++) {
        for (int k = 0; k < T; k++) {
            start[k][e] = 1.8 * uniform();
            step[k][e] = (e % 16 ? 1.0 : 3.0) * (2 * uniform() - 1); /* one in 16 is not quiet */
        }
        if (e % 4 == 0) start[G][e] = 1.8, start[S][e] = start[D][e]; /* at rest: Vds = 0, where the model kinks */
    }
    int evaluated, unused;
    double coarse = run(1e-3, 1, N / 2, &unused), without = run(1e-4, 0, N / 2, &unused), fine = run(1e-4, 1, N / 2, &evaluated);
    printf("worst error: 1e-3 V %.1e A, 1e-4 V %.1e A (%.0f times less); without the sign rule %.1e A; evaluated %d of %d\n",
           coarse, fine, coarse / fine, without, evaluated, N);
    if (coarse < 50 * fine || without < 10 * fine || evaluated > N / 2) return 1;
    static Plane halves;
    halves = now;
    run(1e-4, 1, 1001, &unused);
    return memcmp(halves.f, now.f, sizeof now.f) ? 2 : 0;
}
