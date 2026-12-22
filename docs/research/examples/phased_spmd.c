/* Shows: one parallel region per analysis. Every worker enters once, owns a contiguous run of devices and the
 * rows they stamp, evaluates and assembles its own, and meets the others at a two-level barrier (one arrival
 * line a worker, a leader per 8, one release word a group). A waiter spins, then yields, so more threads than
 * CPUs still move. Parts are fixed at 16, whatever the worker count, so 1 and N workers give the same bytes.
 * Topic: ../11-cpu-architecture.md   Source: r5/runtime R1, R2, R3, R9 and modal/runtime_bench.c
 * Run: gcc -O3 -march=native -ffp-contract=off -pthread phased_spmd.c -o /tmp/spmd -lm && /tmp/spmd */
#define _GNU_SOURCE
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#define PARTS 16
#define WORKERS_MAX 16
#define ROWS 512
#define DEVICES (2 * ROWS)
#define ITERATIONS 30
typedef struct { _Alignas(128) atomic_uint v; } Word; /* a line pair a word: no false sharing */
static Word arrived[WORKERS_MAX], released[WORKERS_MAX / 8];
static int workers;

static void wait_for(Word *w, unsigned epoch) {
    for (unsigned spins = 0; atomic_load_explicit(&w->v, memory_order_acquire) != epoch; spins++) {
        if (spins < 2000) __builtin_ia32_pause(); /* some microseconds; the core would then park after 50 us */
        else sched_yield();
    }
}

static void barrier(int w, unsigned *epoch) {
    unsigned e = ++*epoch;
    int leader = w & ~7;
    if (w == leader) {
        for (int i = w + 1; i < w + 8 && i < workers; i++) wait_for(&arrived[i], e);
        if (w == 0) for (int i = 8; i < workers; i += 8) wait_for(&arrived[i], e);
    }
    if (w) atomic_store_explicit(&arrived[w].v, e, memory_order_release);
    if (w == 0) for (int i = 0; i < workers; i += 8) atomic_store_explicit(&released[i / 8].v, e, memory_order_release);
    else wait_for(&released[leader / 8], e);
}

/* A chain of rows; device i sits on rows i / 2 and i / 2 - 1. Staged cells stay with their owner. */
static _Alignas(64) double x[ROWS], diagonal[ROWS], lower[ROWS], upper[ROWS], rhs[ROWS], stage[DEVICES][2];
static _Alignas(128) double moved[PARTS][16];
static int first_row(int part) { return part * ROWS / PARTS; }

static void evaluate(int i) {
    int a = i / 2, b = a - 1;
    double v = x[a] - (b < 0 ? 0 : x[b]), k = i & 1 ? 1e-3 : 2e-3;
    stage[i][0] = k * tanh(v), stage[i][1] = k * (1 - tanh(v) * tanh(v)) + 1e-6;
}

static void assemble(int row) { /* its own two devices, then the next row's two, always in this order */
    double d = 1e-3, f = 1e-3 * (x[row] - 0.7);
    for (int i = 2 * row; i < 2 * row + 2; i++) d += stage[i][1], f += stage[i][0];
    lower[row] = row ? -(stage[2 * row][1] + stage[2 * row + 1][1]) : 0;
    upper[row] = 0;
    if (row + 1 < ROWS) for (int i = 2 * row + 2; i < 2 * row + 4; i++) d += stage[i][1], f -= stage[i][0], upper[row] -= stage[i][1];
    diagonal[row] = d, rhs[row] = f;
}

static void solve(void) { /* the thin factor stays serial: its graph is a path */
    for (int i = 1; i < ROWS; i++) {
        double m = lower[i] / diagonal[i - 1];
        diagonal[i] -= m * upper[i - 1], rhs[i] -= m * rhs[i - 1];
    }
    for (int i = ROWS - 1; i >= 0; i--) rhs[i] = (rhs[i] - (i + 1 < ROWS ? upper[i] * rhs[i + 1] : 0)) / diagonal[i];
}

static void *region(void *arg) {
    int w = (int)(long)arg, from = w * PARTS / workers, to = (w + 1) * PARTS / workers;
    unsigned epoch = 0;
    for (int it = 0; it < ITERATIONS; it++) {
        for (int i = 2 * first_row(from); i < 2 * first_row(to); i++) evaluate(i);
        barrier(w, &epoch); /* a border row reads its neighbour's cells */
        for (int row = first_row(from); row < first_row(to); row++) assemble(row);
        barrier(w, &epoch);
        if (w == 0) solve();
        barrier(w, &epoch);
        for (int part = from; part < to; part++) {
            moved[part][0] = 0;
            for (int row = first_row(part); row < first_row(part + 1); row++) x[row] -= rhs[row], moved[part][0] = fmax(moved[part][0], fabs(rhs[row]));
        }
        barrier(w, &epoch);
    }
    return 0;
}

static double run(int count) {
    pthread_t threads[WORKERS_MAX];
    struct timespec a, b;
    workers = count;
    memset(arrived, 0, sizeof arrived), memset(released, 0, sizeof released), memset(x, 0, sizeof x);
    clock_gettime(CLOCK_MONOTONIC, &a);
    for (long w = 1; w < count; w++) pthread_create(&threads[w], 0, region, (void *)w);
    region(0);
    for (int w = 1; w < count; w++) pthread_join(threads[w], 0);
    clock_gettime(CLOCK_MONOTONIC, &b);
    return (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) * 1e-6;
}

int main(void) {
    static double one[ROWS];
    double ms = run(1), last = 0;
    memcpy(one, x, sizeof x);
    for (int part = 0; part < PARTS; part++) last = fmax(last, moved[part][0]);
    printf("1 worker %.2f ms, last Newton step %.1e V\n", ms, last);
    if (last > 1e-12) return 1;
    for (int count = 2; count <= WORKERS_MAX; count *= 2) {
        ms = run(count);
        printf("%d workers %.2f ms, bytes equal: %d\n", count, ms, !memcmp(one, x, sizeof x));
        if (memcmp(one, x, sizeof x)) return 2;
    }
    return 0;
}
