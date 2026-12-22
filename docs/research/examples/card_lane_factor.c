/* A batched refactor the way a card must run it: many threads inside one lane, lanes adjacent.
 *
 * Shows   a frozen-pattern LU as one launch per level. Threads of a level may run in any
 *         order (here: shuffled); every (row, lane) keeps its own subtraction order, so each
 *         lane has the bits of its own one-lane run, and no atomic is used. Lanes of one
 *         entry are adjacent: v[entry * W + lane].
 * Topic   ../08-gpu.md, ../verdicts/08b-gpu-factor-and-solve.md (U1, CORE-LEVEL, ES-G9)
 * Source  sources/r4/gpu/REPORT.md section 1 (level kernel), cut from src/bench.cu
 * Run     gcc -O2 -ffp-contract=off card_lane_factor.c -lm -o /tmp/clf && /tmp/clf
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define G 6
#define N (G * G)
#define W 8
static int at[N][N], cols[N * N], nnz, level[N], levels;
static int node[N];
static double *A, *V;

static void fail(const char *why) { printf("FAIL %s\n", why); exit(1); }

static int near(int i, int j) {
    int a = node[i], b = node[j], dy = abs(a / G - b / G), dx = abs(a % G - b % G);
    return dx + dy == 1;
}

static void symbolic(void) {
    static char p[N][N];
    int n = 0;
    for (int colour = 0; colour < 2; colour++) /* a grid in two colours: half the rows wait for nobody */
        for (int i = 0; i < N; i++) if ((i / G + i % G) % 2 == colour) node[n++] = i;
    for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) p[i][j] = near(i, j) || i == j;
    for (int k = 0; k < N; k++)
        for (int i = k + 1; i < N; i++)
            if (p[i][k]) for (int j = k + 1; j < N; j++) p[i][j] |= p[k][j];
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) at[i][j] = p[i][j] ? (cols[nnz] = j, nnz++) : -1;
    for (int i = 0; i < N; i++) { /* a row waits for every row it subtracts */
        for (int k = 0; k < i; k++) if (at[i][k] >= 0 && level[k] + 1 > level[i]) level[i] = level[k] + 1;
        if (level[i] + 1 > levels) levels = level[i] + 1;
    }
}

/* What one card thread does: one row of one lane, its pivot rows in ascending order. */
static void thread_body(double *v, int i, int lane, int lanes) {
    for (int k = 0; k < i; k++) {
        if (at[i][k] < 0) continue;
        double l = v[at[i][k] * lanes + lane] / v[at[k][k] * lanes + lane];
        v[at[i][k] * lanes + lane] = l;
        for (int j = k + 1; j < N; j++)
            if (at[k][j] >= 0) v[at[i][j] * lanes + lane] -= l * v[at[k][j] * lanes + lane];
    }
}

static void launch(double *v, int lanes, unsigned seed) {
    static int work[N * W][2];
    for (int lv = 0; lv < levels; lv++) {
        int n = 0;
        for (int i = 0; i < N; i++)
            if (level[i] == lv) for (int w = 0; w < lanes; w++) work[n][0] = i, work[n++][1] = w;
        for (int t = n - 1; t > 0; t--) { /* the card's order is not ours to choose */
            seed = seed * 1664525u + 1013904223u;
            int u = (int)(seed >> 8) % (t + 1), a = work[t][0], b = work[t][1];
            work[t][0] = work[u][0], work[t][1] = work[u][1], work[u][0] = a, work[u][1] = b;
        }
        for (int t = 0; t < n; t++) thread_body(v, work[t][0], work[t][1], lanes);
    }
}

int main(void) {
    symbolic();
    A = calloc(nnz * W, 8), V = malloc(nnz * W * 8);
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) {
            int e = at[i][j];
            if (e >= 0) for (int w = 0; w < W; w++)
                A[e * W + w] = i == j ? 4.0 + 0.1 * w + 0.01 * i : near(i, j) ? -1.0 / (1 + 0.03 * w) : 0.0;
        }
    memcpy(V, A, nnz * W * 8);
    launch(V, W, 1);
    double *again = malloc(nnz * W * 8), *one = malloc(nnz * 8);
    memcpy(again, A, nnz * W * 8);
    launch(again, W, 99);
    if (memcmp(V, again, nnz * W * 8)) fail("thread order changed bits");
    for (int w = 0; w < W; w++) {
        for (int e = 0; e < nnz; e++) one[e] = A[e * W + w];
        for (int i = 0; i < N; i++) thread_body(one, i, 0, 1); /* the scalar oracle */
        for (int e = 0; e < nnz; e++) if (one[e] != V[e * W + w]) fail("a lane differs from its own run");
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++) {
                double s = 0;
                for (int k = 0; k <= i && k <= j; k++)
                    if (at[i][k] >= 0 && at[k][j] >= 0) s += (k == i ? 1.0 : one[at[i][k]]) * one[at[k][j]];
                if (fabs(s - (at[i][j] >= 0 ? A[at[i][j] * W + w] : 0.0)) > 1e-13) fail("LU is not A");
            }
    }
    printf("%d rows in %d launches, %d lanes, any thread order: bits equal\nPASS\n", N, levels, W);
    return 0;
}
