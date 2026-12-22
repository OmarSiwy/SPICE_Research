/* Shows: memory by lifetime. A batch that maps and unmaps its planes faults every page again; an arena that
 * is kept between batches, aligned to 2 MiB and marked for huge pages, faults once. The gate's pass mark is
 * at most 64 faults in a second run.
 * Topic: ../11-cpu-architecture.md   Source: r5/audit-loops F3 and section 6; r5/runtime R8
 * Run: gcc -O2 arena_kept.c -o /tmp/arena && /tmp/arena */
#define _GNU_SOURCE
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#define HUGE ((size_t)2 << 20)
typedef struct { char *base, *mapped; size_t size, used; } Arena;

static long faults(void) {
    struct rusage u;
    getrusage(RUSAGE_SELF, &u);
    return u.ru_minflt;
}
static Arena arena_open(size_t size) {
    size = (size + HUGE - 1) / HUGE * HUGE;
    char *mapped = mmap(0, size + HUGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    assert(mapped != MAP_FAILED);
    Arena a = {(char *)(((size_t)mapped + HUGE - 1) / HUGE * HUGE), mapped, size, 0};
    madvise(a.base, size, MADV_HUGEPAGE); /* a hint: the host may refuse */
    return a;
}
static void *arena_take(Arena *a, size_t bytes) { /* every plane starts on its own line */
    void *at = a->base + a->used;
    a->used += (bytes + 63) / 64 * 64;
    assert(a->used <= a->size);
    return at;
}
static double batch(double *cells, double *state, size_t n) { /* the owner writes its part first */
    for (size_t i = 0; i < n; i++) cells[i] = i * 0.5, state[i] = 1;
    double sum = 0;
    for (size_t i = 0; i < n; i++) sum += cells[i] * state[i];
    return sum;
}

int main(void) {
    size_t n = 1 << 20, bytes = n * sizeof(double);
    long mapped[2], kept[2];
    double check[4];
    for (int run = 0; run < 2; run++) {
        long before = faults();
        double *cells = mmap(0, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        double *state = mmap(0, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        check[run] = batch(cells, state, n);
        munmap(cells, bytes), munmap(state, bytes);
        mapped[run] = faults() - before;
    }
    Arena arena = arena_open(2 * bytes + 128);
    for (int run = 0; run < 2; run++) {
        long before = faults();
        arena.used = 0; /* a reset, not a free */
        double *cells = arena_take(&arena, bytes), *state = arena_take(&arena, bytes);
        assert((size_t)cells % 64 == 0 && (size_t)state % 64 == 0);
        check[2 + run] = batch(cells, state, n);
        kept[run] = faults() - before;
    }
    munmap(arena.mapped, arena.size + HUGE);
    printf("page faults, first and second batch: mapped each time %ld, %ld; arena kept %ld, %ld\n", mapped[0], mapped[1], kept[0], kept[1]);
    for (int i = 1; i < 4; i++) if (check[i] != check[0]) return 1;
    return kept[1] <= 64 && mapped[1] > 64 ? 0 : 2;
}
