/* rate <threads> <first core> <MB in all>: what the memory gives. read: sums of f32; triad: a = b + s c, f32, with its write allocate (4 lines moved for 3 named).
   Every thread has a stretch of its own, touched by it first, and is pinned to a core of its own. Best of 7. */
#define _GNU_SOURCE
#include <immintrin.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <time.h>
static int threads, first; static size_t each; static pthread_barrier_t gate; static double best[2]; static volatile float sink[64][16];
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }
static void *work(void *at) {
    long me = (long)at; cpu_set_t set; CPU_ZERO(&set); CPU_SET(first + me, &set); sched_setaffinity(0, sizeof set, &set);
    size_t n = each / 4 / 3 / 32 * 32; float *a = mmap(0, 3 * n * 4 + (1 << 21), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    madvise(a, 3 * n * 4 + (1 << 21), MADV_HUGEPAGE); float *b = a + n, *c = b + n; for (size_t i = 0; i < 3 * n; i++) a[i] = 1.0f;
    for (int kind = 0; kind < 2; kind++) for (int turn = 0; turn < 7; turn++) {
        pthread_barrier_wait(&gate); double t = now();
        if (kind == 0) { __m256 s[4] = {_mm256_setzero_ps(), _mm256_setzero_ps(), _mm256_setzero_ps(), _mm256_setzero_ps()};
            for (size_t i = 0; i < 3 * n; i += 32) for (int k = 0; k < 4; k++) s[k] = _mm256_add_ps(s[k], _mm256_loadu_ps(a + i + 8 * k));
            _mm256_storeu_ps((float *)sink[me], _mm256_add_ps(_mm256_add_ps(s[0], s[1]), _mm256_add_ps(s[2], s[3]))); }
        else { __m256 k = _mm256_set1_ps(1e-3f); for (size_t i = 0; i < n; i += 8) _mm256_storeu_ps(a + i, _mm256_add_ps(_mm256_loadu_ps(b + i), _mm256_mul_ps(k, _mm256_loadu_ps(c + i)))); }
        pthread_barrier_wait(&gate); t = now() - t;
        if (me == 0) { double r = (kind ? 4.0 / 3 : 1) * 3 * n * 4 * threads / t / 1e9; if (r > best[kind]) best[kind] = r; }
    }
    return 0;
}
int main(int argc, char **argv) {
    threads = atoi(argv[1]); first = atoi(argv[2]); each = (size_t)atol(argv[3]) * 1000000 / threads; pthread_barrier_init(&gate, 0, threads); pthread_t t[64];
    for (long k = 0; k < threads; k++) pthread_create(&t[k], 0, work, (void *)k);
    for (int k = 0; k < threads; k++) pthread_join(t[k], 0);
    float all = 0; for (int k = 0; k < threads; k++) for (int j = 0; j < 8; j++) all += sink[k][j];
    if (all == 1.5f) puts("");
    printf("%d threads from core %d, %s MB: read %.1f GB/s, triad moves %.1f GB/s\n", threads, first, argv[3], best[0], best[1]);
}
