/* KLU, from ngspice's own sources, on dumped Newton systems (dump.patch): the line theirs.zig prints, as ngspice sets KLU
   (its defaults: BTF, AMD, scaling by the row's largest, tol 1e-3).  Usage: klu <file.sys>... */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "ngspice/klu.h"

static long now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000L + t.tv_nsec; }
static int less(const void *a, const void *b) { long x = *(const long *)a, y = *(const long *)b; return (x > y) - (x < y); }
static long median(long *t, int n) { qsort(t, n, sizeof *t, less); return t[n / 2]; }

int main(int argc, char **argv) {
  for (int f = 1; f < argc; f++) {
    FILE *file = fopen(argv[f], "rb");
    fseek(file, 0, SEEK_END); long bytes = ftell(file); rewind(file);
    int head[2]; fread(head, 4, 2, file);
    int n = head[0], z = head[1], count = (int)((bytes - 4L * (3 + n + z)) / (8L * (z + n)));
    int *starts = malloc(4L * (n + 1)), *rows = malloc(4L * z);
    double *plane = malloc(8L * (z + n) * count), *x = malloc(8L * n), *r = malloc(8L * n), *size = malloc(8L * n);
    fread(starts, 4, n + 1, file); fread(rows, 4, z, file); fread(plane, 8, (long)(z + n) * count, file); fclose(file);
    klu_common c; klu_defaults(&c);
    klu_symbolic *s = 0; klu_numeric *u = 0; long setup[5], first[5];
    for (int k = 0; k < 5; k++) {
      if (u) klu_free_numeric(&u, &c);
      if (s) klu_free_symbolic(&s, &c);
      long t0 = now(); s = klu_analyze(n, starts, rows, &c);
      long t1 = now(); u = klu_factor(starts, rows, plane, s, &c);
      first[k] = now() - t1; setup[k] = t1 - t0;
    }
    if (!u) { printf("%s singular\n", argv[f]); continue; }
    static long factors[2001], solves[2001]; int done = 0; double worst = 0;
    for (long begin = now(); done < 2001 && (done < 3 || now() - begin < 150000000L); done++) {
      long factoring = 0, solving = 0;
      for (int k = 0; k < count; k++) {
        double *a = plane + (long)k * (z + n), *b = a + z;
        memcpy(x, b, 8L * n);
        long t0 = now(); klu_refactor(starts, rows, a, s, u, &c);
        long t1 = now(); klu_solve(s, u, n, 1, x, &c);
        solving += now() - t1; factoring += t1 - t0;
        if (done) continue;
        for (int i = 0; i < n; i++) r[i] = b[i], size[i] = fabs(b[i]);
        for (int j = 0; j < n; j++) for (int p = starts[j]; p < starts[j + 1]; p++) r[rows[p]] -= a[p] * x[j], size[rows[p]] += fabs(a[p] * x[j]);
        for (int i = 0; i < n; i++) if (size[i] > 0) worst = fmax(worst, fabs(r[i]) / size[i]);
      }
      factors[done] = factoring / count; solves[done] = solving / count;
    }
    klu_flops(s, u, &c);
    char *name = strrchr(argv[f], '/') ? strrchr(argv[f], '/') + 1 : argv[f]; *strrchr(name, '.') = 0;
    printf("%s klu 1 setup %ld first %ld refactor %ld solve %ld residual %.1e fill %d pairs %.0f blocks %d\n", name, median(setup, 5), median(first, 5),
           median(factors, done), median(solves, done), worst, u->lnz + u->unz - n + s->nzoff, c.flops / 2, s->nblocks);
  }
}
