/* Which logical CPUs share a physical core, found by timing rather than read
 * from the topology a virtual machine reports. One thread pinned to CPU 0
 * runs a busy loop (16 independent multiply-add chains) alone; then a
 * thread on CPU 0 and one on CPU j run it at once. Two threads on one core
 * share its issue slots and each slows; on separate cores each keeps its
 * own speed. Output: one line per CPU j, the slowdown of the
 * pair over the thread alone (median of 3). Then the same loop on CPUs
 * 0 .. k-1 at once for k = 1, 2, 4, ... up to every CPU: a virtual machine
 * whose CPUs are threads of fewer host cores shows a slowdown near 2 once k
 * passes the host cores it runs on, whatever pairs it reports.
 * Build: gcc -O2 -fno-tree-vectorize -pthread (scalar, unfused). Measured on
 * Zen 4 the loop runs one chain's multiply-add in about 2 cycles, bound by
 * its loads, stores and loop control rather than by the arithmetic ports, so
 * two threads on one core would show about 1.2, not 2 (REPORT.md, host).
 * Usage: siblings [cpus]   (default: every CPU of the affinity mask) */
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

enum { chains = 16, steps = 5000000, repeats = 3 };

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + 1e-9 * (double)t.tv_nsec;
}

struct job { int cpu; double seconds; double sink; pthread_barrier_t *barrier; };

static void *work(void *argument) {
    struct job *job = argument;
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET(job->cpu, &set);
    if (pthread_setaffinity_np(pthread_self(), sizeof set, &set) != 0) { perror("affinity"); exit(2); }
    volatile double seed = 1.0;
    double a[chains];
    for (int k = 0; k < chains; k++) a[k] = seed + k;
    if (job->barrier) pthread_barrier_wait(job->barrier);
    double start = now();
    for (int s = 0; s < steps; s++)
        for (int k = 0; k < chains; k++) a[k] = a[k] * 0.9999999 + 1e-7;
    job->seconds = now() - start;
    double total = 0;
    for (int k = 0; k < chains; k++) total += a[k];
    job->sink = total;
    return NULL;
}

static int compare(const void *x, const void *y) {
    double a = *(const double *)x, b = *(const double *)y;
    return (a > b) - (a < b);
}

static double alone(int cpu) {
    double runs[repeats];
    for (int r = 0; r < repeats; r++) {
        struct job job = { cpu, 0, 0, NULL };
        pthread_t thread;
        pthread_create(&thread, NULL, work, &job);
        pthread_join(thread, NULL);
        runs[r] = job.seconds;
    }
    qsort(runs, repeats, sizeof runs[0], compare);
    return runs[repeats / 2];
}

enum { threads_max = 256 };

/* The slowest of `count` threads on `cpus` running the loop at once, median of `repeats`. */
static double together(const int *cpus, int count) {
    double runs[repeats];
    for (int r = 0; r < repeats; r++) {
        pthread_barrier_t barrier;
        pthread_barrier_init(&barrier, NULL, (unsigned)count);
        struct job jobs[threads_max];
        pthread_t threads[threads_max];
        for (int k = 0; k < count; k++) {
            jobs[k] = (struct job){ cpus[k], 0, 0, &barrier };
            pthread_create(&threads[k], NULL, work, &jobs[k]);
        }
        double slowest = 0;
        for (int k = 0; k < count; k++) {
            pthread_join(threads[k], NULL);
            if (jobs[k].seconds > slowest) slowest = jobs[k].seconds;
        }
        pthread_barrier_destroy(&barrier);
        runs[r] = slowest;
    }
    qsort(runs, repeats, sizeof runs[0], compare);
    return runs[repeats / 2];
}

int main(int argc, char **argv) {
    cpu_set_t mask;
    sched_getaffinity(0, sizeof mask, &mask);
    int count = argc > 1 ? atoi(argv[1]) : CPU_COUNT(&mask);
    if (count > threads_max) count = threads_max;
    double base = alone(0);
    printf("cpu0_alone_s %.4f\n", base);
    printf("cpu\talone_s\tpair_with_0_s\tslowdown\n");
    for (int cpu = 1; cpu < count; cpu++) {
        if (!CPU_ISSET(cpu, &mask)) continue;
        double single = alone(cpu);
        int pair_cpus[2] = { 0, cpu };
        double pair = together(pair_cpus, 2);
        printf("%d\t%.4f\t%.4f\t%.3f\n", cpu, single, pair, pair / base);
        fflush(stdout);
    }
    int all[threads_max];
    int listed = 0;
    for (int cpu = 0; cpu < CPU_SETSIZE && listed < count; cpu++)
        if (CPU_ISSET(cpu, &mask)) all[listed++] = cpu;
    printf("threads\tslowest_s\tslowdown\n");
    for (int k = 1; k <= listed; k = k * 2 > listed && k < listed ? listed : k * 2) {
        double slowest = together(all, k);
        printf("%d\t%.4f\t%.3f\n", k, slowest, slowest / base);
        fflush(stdout);
    }
    return 0;
}
