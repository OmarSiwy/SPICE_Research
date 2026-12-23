// Columns of a symmetric factor by class: columns <pattern> <order> [border]
//   pattern: 32-bit words n, entries, column starts, rows; order: the unknown eliminated at each step (ordering-data).
//   border: that many last steps are counted apart. Pairs of a column with c entries below its pivot: c * c.
// Prints pairs and entries of all, of the border, and by the width of the supernode a column lies in.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>
typedef std::vector<uint32_t> Words;
static Words read(const char* p) { FILE* f = fopen(p, "rb"); if (!f) exit(2); fseek(f, 0, SEEK_END); Words w(ftell(f) / 4); rewind(f); if (fread(w.data(), 4, w.size(), f) != w.size()) exit(3); fclose(f); return w; }
int main(int argc, char** argv) {
    const Words a = read(argv[1]), order = read(argv[2]);
    const uint32_t n = a[0], *start = &a[2], *row = &a[n + 3], border = argc > 3 ? atoi(argv[3]) : 0;
    Words step(n); for (uint32_t k = 0; k < n; k++) step[order[k]] = k;
    std::vector<Words> earlier(n);                               // of step k: the earlier steps joined to it, both triangles
    for (uint32_t c = 0; c < n; c++) for (uint32_t p = start[c]; p < start[c + 1]; p++) if (row[p] != c) { uint32_t i = step[c], j = step[row[p]]; if (i < j) std::swap(i, j); earlier[i].push_back(j); }
    std::vector<int64_t> parent(n, -1), below(n, 0); Words mark(n, 0xffffffffu);
    for (uint32_t k = 0; k < n; k++) { mark[k] = k; for (uint32_t j : earlier[k]) for (uint32_t i = j; mark[i] != k; i = parent[i]) { if (parent[i] < 0) parent[i] = k; below[i]++; mark[i] = k; } }
    double pairs = 0, entries = 0, last = 0, by[5] = {}, held[5] = {}; long columns[5] = {};
    for (uint32_t k = 0; k < n;) {
        uint32_t e = k + 1; while (e < n && parent[e - 1] == (int64_t)e && below[e] + 1 == below[e - 1]) e++;
        const uint32_t w = e - k; const int cls = w == 1 ? 0 : w < 4 ? 1 : w < 8 ? 2 : w < 32 ? 3 : 4;
        for (; k < e; k++) { const double c = below[k]; pairs += c * c; entries += c; by[cls] += c * c; held[cls] += c; columns[cls]++; if (k >= n - border) last += c * c; }
    }
    printf("%u %.6g %.6g %.6g", n, pairs, entries, last);
    for (int c = 0; c < 5; c++) printf(" %ld %.6g %.6g", columns[c], by[c], held[c]);
    printf("\n");
}
