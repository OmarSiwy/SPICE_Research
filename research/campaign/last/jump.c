/* r5-jump: a spinner that sees by the clock that its processor was taken, against simply yielding.
     gcc -O2 -pthread jump.c -o jump && ./jump <threads> <processes> <barriers> [work ns]
   Each process runs a team that meets at a barrier; processes x threads may exceed the processors. Ways of waiting:
     spin    a pause loop, never lets go
     yield   a pause loop for 2 us, then sched_yield in turn with pauses
     jump    spin, and only once the time-stamp counter jumped by over 20 us between two pauses, yield for the rest of the run
     sleep   2 us of pauses, then a futex
   Printed: us a barrier (median and mean over the processes), the work between two barriers taken off. */
#define _GNU_SOURCE
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <x86intrin.h>
enum { SPIN, YIELD, JUMP, SLEEP };
static const char *names[] = {"spin", "yield", "jump", "sleep"};
static int threads, way; static long barriers, work;
static _Alignas(64) atomic_int arrived; static _Alignas(64) atomic_int epoch; static _Alignas(64) atomic_int sleepers; static _Alignas(64) atomic_long jumps;
static double ghz;
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e6 + t.tv_nsec / 1e3; }
static void busy(long ns) { unsigned long long end = __rdtsc() + (unsigned long long)(ns * ghz); while (__rdtsc() < end) ; }
static void meet(int *taken) {
    int e = atomic_load_explicit(&epoch, memory_order_relaxed);
    if (atomic_fetch_add(&arrived, 1) == threads - 1) {
        atomic_store(&arrived, 0); atomic_store(&epoch, e + 1);
        if (way == SLEEP && atomic_load(&sleepers)) syscall(SYS_futex, &epoch, FUTEX_WAKE_PRIVATE, 1 << 30, 0, 0, 0);
        return;
    }
    unsigned long long began = __rdtsc(), last = began;
    while (atomic_load_explicit(&epoch, memory_order_acquire) == e) {
        _mm_pause();
        unsigned long long t = __rdtsc();
        if (way == JUMP) { if (t - last > 20e3 * ghz) { *taken = 1; atomic_fetch_add_explicit(&jumps, 1, memory_order_relaxed); } last = t; if (*taken) { sched_yield(); last = __rdtsc(); } }
        if (way == YIELD && t - began > 2e3 * ghz) sched_yield();
        if (way == SLEEP && t - began > 2e3 * ghz) { atomic_fetch_add(&sleepers, 1); syscall(SYS_futex, &epoch, FUTEX_WAIT_PRIVATE, e, 0, 0, 0); atomic_fetch_sub(&sleepers, 1); }
    }
}
static void *worker(void *unused) { (void)unused; int taken = 0; for (long k = 0; k < barriers; k++) { busy(work); meet(&taken); } return 0; }
int main(int argc, char **argv) {
    threads = atoi(argv[1]); int processes = atoi(argv[2]); barriers = atol(argv[3]); work = argc > 4 ? atol(argv[4]) : 2000;
    double a = now(); unsigned long long c = __rdtsc(); usleep(50000); ghz = (__rdtsc() - c) / ((now() - a) * 1e3);
    double *out = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    long *seen = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    printf("%ld processors, %d processes of %d threads, %ld barriers with %ld ns of work each\n", sysconf(_SC_NPROCESSORS_ONLN), processes, threads, barriers, work);
    for (int turn = 0; turn < 3; turn++) for (way = 0; way < 4; way++) {
        fflush(stdout);
        for (int p = 0; p < processes; p++) if (!fork()) {
            pthread_t t[64]; double b = now();
            for (int k = 1; k < threads; k++) pthread_create(&t[k], 0, worker, 0);
            worker(0); for (int k = 1; k < threads; k++) pthread_join(t[k], 0);
            out[p] = (now() - b) / barriers - work / 1e3; seen[p] = jumps; _exit(0);
        }
        while (wait(0) > 0) ;
        double sum = 0; long all = 0; for (int p = 0; p < processes; p++) { sum += out[p]; all += seen[p]; }
        printf("  turn %d %-5s %8.2f us a barrier%s", turn, names[way], sum / processes, way == JUMP ? "" : "\n");
        if (way == JUMP) printf(", %ld jumps seen\n", all);
    }
}
