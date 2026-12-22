/* C1 stage 2, the supernode tile: a source panel's rank-k update applied to several target columns at once, eight
 * rows a vector, held in registers, bitwise the column walk because every entry takes its subtractions in step order
 * and no product is fused. Topic: ../06-linear-solver.md
 * Source: ../sources/espice/04-levers-cpu.md (C1), ../sources/r5/audit-linear/REPORT.md (section 2)
 * Run: gcc -O3 -march=native -ffp-contract=off supernode_tile.c -o /tmp/tile && /tmp/tile
 * The 16 by 8 block needs 32 vector registers (AVX-512). On AVX2 it spills and loses to the walk (0.6x here): the block
 * is a property of the machine. Checks: the tile's bits equal the scalar walk's; prints ns a pair of each, on the
 * shape real fronts have (tall and narrow). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
typedef double V8 __attribute__((vector_size(64)));
enum { ROWS = 512, STEPS = 32, TARGETS = 64, WIDE = 8, BLOCK = 2 }; /* k = 32 pivots under a border of 512 */
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }

/* The oracle: one target column, one source column, one row at a time. A sparse code also reads a row index a pair. */
__attribute__((noinline)) static void walk(double *restrict target, const double *restrict source, const double *restrict u, const int *restrict row) {
    for (int j = 0; j < TARGETS; j++)
        for (int k = 0; k < STEPS; k++) {
            const double factor = u[j * STEPS + k];
            for (int i = 0; i < ROWS; i++) target[j * ROWS + row[i]] -= source[k * ROWS + i] * factor;
        }
}

/* The tile: 16 rows by 8 targets stay in 16 registers while all k steps pass over them. Each source value read from
 * memory then feeds 8 pairs, so the loop is bound by arithmetic and not by the 12 bytes a pair the walk streams. */
__attribute__((noinline)) static void tile(double *restrict target, const double *restrict source, const double *restrict u) {
    for (int j = 0; j < TARGETS; j += WIDE)
        for (int i = 0; i < ROWS; i += 8 * BLOCK) {
            V8 held[WIDE][BLOCK];
            #pragma GCC unroll 8
            for (int c = 0; c < WIDE; c++)
                #pragma GCC unroll 2
                for (int b = 0; b < BLOCK; b++) held[c][b] = *(const V8 *)(target + (j + c) * ROWS + i + 8 * b);
            for (int k = 0; k < STEPS; k++) {
                const V8 low = *(const V8 *)(source + k * ROWS + i), high = *(const V8 *)(source + k * ROWS + i + 8);
                #pragma GCC unroll 8
                for (int c = 0; c < WIDE; c++) {
                    const double factor = u[(j + c) * STEPS + k];
                    held[c][0] -= low * factor; /* a multiply, then a subtract: two roundings, as the walk has */
                    held[c][1] -= high * factor;
                }
            }
            #pragma GCC unroll 8
            for (int c = 0; c < WIDE; c++)
                #pragma GCC unroll 2
                for (int b = 0; b < BLOCK; b++) *(V8 *)(target + (j + c) * ROWS + i + 8 * b) = held[c][b];
        }
}

int main(void) {
    const size_t size = sizeof(double) * ROWS * TARGETS;
    double *source = aligned_alloc(64, sizeof(double) * ROWS * STEPS), *u = aligned_alloc(64, sizeof(double) * STEPS * TARGETS);
    double *start = aligned_alloc(64, size), *by_walk = aligned_alloc(64, size), *by_tile = aligned_alloc(64, size); /* 64-byte aligned: 6 to 8% */
    int row[ROWS];
    srand(1);
    for (int i = 0; i < ROWS; i++) row[i] = i;
    for (int i = 0; i < ROWS * STEPS; i++) source[i] = rand() / (double)RAND_MAX - 0.5;
    for (int i = 0; i < STEPS * TARGETS; i++) u[i] = rand() / (double)RAND_MAX - 0.5;
    for (int i = 0; i < ROWS * TARGETS; i++) start[i] = rand() / (double)RAND_MAX;
    double best_walk = 1, best_tile = 1;
    for (int repeat = 0; repeat < 60; repeat++) {
        memcpy(by_walk, start, size); double t = now(); walk(by_walk, source, u, row); t = now() - t; if (t < best_walk) best_walk = t;
        memcpy(by_tile, start, size); t = now(); tile(by_tile, source, u); t = now() - t; if (t < best_tile) best_tile = t;
    }
    const double pairs = (double)ROWS * STEPS * TARGETS;
    const int equal = !memcmp(by_walk, by_tile, size);
    printf("column walk %.3f ns a pair, tile %.3f ns a pair (%.1fx), bits equal: %s\n", best_walk * 1e9 / pairs, best_tile * 1e9 / pairs, best_walk / best_tile, equal ? "yes" : "NO");
    return equal ? 0 : 1;
}
