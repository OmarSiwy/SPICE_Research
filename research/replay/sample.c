// LD_PRELOAD sampling profiler for a program of ours: every 250 us of processor time the program counter goes into a table,
// written at exit to $SAMPLES, the program's own mapping first. Where the time goes, never how much there is.
#define _GNU_SOURCE
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <ucontext.h>

#define ROOM (1 << 20)
static unsigned long at[ROOM];
static volatile long count;

static void hit(int signal, siginfo_t* info, void* context) {
    long k = __sync_fetch_and_add(&count, 1);
    if (k < ROOM) at[k] = ((ucontext_t*)context)->uc_mcontext.gregs[REG_RIP];
}

__attribute__((constructor)) static void begin(void) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_sigaction = hit;
    action.sa_flags = SA_SIGINFO | SA_RESTART;
    sigaction(SIGPROF, &action, 0);
    struct itimerval every = {{0, 250}, {0, 250}};
    setitimer(ITIMER_PROF, &every, 0);
}

__attribute__((destructor)) static void end(void) {
    const char* path = getenv("SAMPLES");
    FILE* out = path ? fopen(path, "w") : 0;
    if (!out) return;
    char line[512];
    FILE* maps = fopen("/proc/self/maps", "r");
    if (fgets(line, sizeof line, maps)) fputs(line, out);
    for (long k = 0; k < count && k < ROOM; k++) fprintf(out, "%lx\n", at[k]);
    fclose(out);
}
