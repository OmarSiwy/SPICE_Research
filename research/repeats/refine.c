// refine.c: the coarsest partition of a flat deck's nodes and elements in which equal ones see equal ones, with a work list
// (Paige and Tarjan, SIAM J. Comput. 16(6), 1987; every part but the largest of a split class goes back on the list).
//   cc -O2 -o refine refine.c;  refine <deck.cir> <times>     prints classes and, by `perf stat` at 1 and 101 times, its cost.
// Nodes and elements are one table of vertices; an edge is an element's terminal. A resistor's and a capacitor's two ends are one label.
// A node that a source holds against ground is known and never split. `.ic` and `.nodeset` are not read: it is here for its cost.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

typedef uint32_t u32; typedef uint64_t u64;
static u64 mix(u64 x) { x ^= x >> 30; x *= 0xbf58476d1ce4e5b9ull; x ^= x >> 27; x *= 0x94d049bb133111ebull; return x ^ x >> 31; }
static u64 hash(const char *s, size_t n) { u64 h = n; for (size_t i = 0; i < n; i++) h = mix(h * 31 + (unsigned char)s[i]); return h | 1; }

enum { slots = 1 << 22 };
static u64 keys[slots]; static u32 values[slots], used;
static u32 idOf(u64 h, u32 fresh) { u32 i = h & (slots - 1); while (keys[i] && keys[i] != h) i = (i + 1) & (slots - 1); if (!keys[i]) { keys[i] = h; values[i] = fresh; used++; } return values[i]; }

static u32 n, m, node_count;                       // vertices, edges
static u64 *kind; static unsigned char *held;       // of a vertex: what it is before anything is seen; whether a source holds it at known volts
static u32 *first, *to; static unsigned char *label; // the edges of a vertex, both ways

typedef struct { u64 mark; u32 vertex; } Seen;
static int bySeen(const void *a, const void *b) { u64 x = ((const Seen *)a)->mark, y = ((const Seen *)b)->mark; return x < y ? -1 : x > y; }

static u32 *order, *place, *of, *from, *len, *list, *touched, *hit, *heads; static u64 *mark; static unsigned char *listed; static Seen *seen;
static u32 refine(void) {
    // One class a kind.
    for (u32 v = 0; v < n; v++) seen[v] = (Seen){ kind[v], v };
    qsort(seen, n, sizeof *seen, bySeen);
    u32 classes = 0, waiting = 0;
    for (u32 i = 0; i < n; i++) {
        if (i == 0 || seen[i].mark != seen[i - 1].mark) { from[classes] = i; len[classes] = 0; hit[classes] = 0; listed[classes] = 1; list[waiting++] = classes++; }
        order[i] = seen[i].vertex; place[order[i]] = i; of[order[i]] = classes - 1; len[classes - 1]++; mark[i] = 0;
    }
    while (waiting) {
        u32 by = list[--waiting]; listed[by] = 0;
        // What every neighbour sees of this class.
        u32 count = 0;
        for (u32 i = from[by]; i < from[by] + len[by]; i++) for (u32 v = order[i], e = first[v]; e < first[v + 1]; e++) {
            u32 w = to[e]; if (held[w] || len[of[w]] == 1) continue; // known, or alone already
            if (!mark[w]) touched[count++] = w;
            mark[w] += mix(label[e] + 1);
        }
        // Those that saw something go to the end of their class.
        u32 parted = 0;
        for (u32 t = 0; t < count; t++) {
            u32 w = touched[t], c = of[w], p = place[w];
            if (!hit[c]) heads[parted++] = c;
            u32 last = from[c] + len[c] - ++hit[c], other = order[last];
            order[last] = w; place[w] = last; order[p] = other; place[other] = p;
        }
        for (u32 h = 0; h < parted; h++) {
            u32 c = heads[h], some = hit[c], rest = len[c] - some, at = from[c] + rest; hit[c] = 0;
            int even = 1; u64 one = mark[order[at]];
            for (u32 i = 0; i < some; i++) { seen[i] = (Seen){ mark[order[at + i]], order[at + i] }; even &= seen[i].mark == one; mark[order[at + i]] = 0; }
            if (even && rest == 0) continue;
            if (!even) { qsort(seen, some, sizeof *seen, bySeen); for (u32 i = 0; i < some; i++) { order[at + i] = seen[i].vertex; place[seen[i].vertex] = at + i; } }
            // The first part keeps the class's number: those that saw nothing, or else the first group.
            u32 begin = 0, before = classes, keep = rest;
            if (!rest) { while (begin < some && seen[begin].mark == seen[0].mark) begin++; keep = begin; }
            len[c] = keep; u32 most = c;
            while (begin < some) {
                u32 end = begin; u32 d = classes++;
                while (end < some && seen[end].mark == seen[begin].mark) of[seen[end++].vertex] = d;
                from[d] = at + begin; len[d] = end - begin; hit[d] = 0; listed[d] = 0; begin = end;
                if (len[d] > len[most]) most = d;
            }
            for (u32 d = before; d < classes; d++) if (listed[c] || d != most) { listed[d] = 1; list[waiting++] = d; }
            if (!listed[c] && most != c) { listed[c] = 1; list[waiting++] = c; }
        }
    }
    return classes;
}

int main(int argc, char **argv) {
    FILE *f = fopen(argv[1], "r"); static char line[1 << 20]; int times = argc > 2 ? atoi(argv[2]) : 1;
    u32 room = 1 << 20, ends = 0, most = 1 << 22; u32 *a = malloc(4 * most), *b = malloc(4 * most); unsigned char *l = malloc(most); u64 *what = malloc(8 * room);
    u32 elements = 0; unsigned char *source = calloc(room, 1);
    idOf(hash("0", 1), node_count++);
    while (fgets(line, sizeof line, f) && strncmp(line, ".control", 8)) {
        const char *k = strchr("mrclvdqj", line[0] | 32); if (!k || !line[0] || line[0] == '*' || line[0] == '.') continue;
        int pins = *k == 'm' ? 4 : *k == 'q' || *k == 'j' ? 3 : 2;
        char *s = strtok(line, " \n");
        for (int p = 0; p < pins; p++) { s = strtok(NULL, " \n"); a[ends] = elements; b[ends] = idOf(hash(s, strlen(s)), node_count); if (b[ends] == node_count) node_count++; l[ends++] = *k == 'r' || *k == 'c' ? 0 : p; }
        source[elements] = *k == 'v'; s = strtok(NULL, "\n"); what[elements++] = mix(hash(s ? s : "", s ? strlen(s) : 0) + *k);
    }
    n = node_count + elements; m = 2 * ends;
    kind = malloc(8 * n); first = calloc(n + 2, 4); to = malloc(4 * m); label = malloc(m);
    for (u32 v = 0; v < n; v++) kind[v] = v == 0 ? 3 : v < node_count ? 5 : what[v - node_count];
    held = calloc(n, 1); held[0] = 1;
    // Both ends of a source lie side by side in the list.
    for (u32 e = 0; e + 1 < ends; e++) if (a[e] == a[e + 1] && source[a[e]] && (b[e] == 0) != (b[e + 1] == 0)) { u32 v = b[e] + b[e + 1]; held[v] = 1; kind[v] = mix(what[a[e]] + (b[e] == 0)); }
    for (u32 e = 0; e < ends; e++) { first[b[e] + 2]++; first[node_count + a[e] + 2]++; }
    for (u32 v = 0; v <= n; v++) first[v + 1] += first[v];
    for (u32 e = 0; e < ends; e++) { u32 x = b[e], y = node_count + a[e]; to[first[x + 1]] = y; label[first[x + 1]++] = l[e]; to[first[y + 1]] = x; label[first[y + 1]++] = l[e]; }
    order = malloc(4 * n); place = malloc(4 * n); of = malloc(4 * n); from = malloc(4 * n); len = malloc(4 * n); list = malloc(4 * n); touched = malloc(4 * n); hit = calloc(n, 4); heads = malloc(4 * n);
    mark = calloc(n, 8); listed = calloc(n, 1); seen = malloc(sizeof(Seen) * n);
    u32 classes = 0; for (int i = 0; i < times; i++) classes = refine();
    u32 nodes = 0; static unsigned char had[1 << 23]; for (u32 v = 0; v < node_count; v++) if (!had[of[v]]) { had[of[v]] = 1; nodes++; }
    printf("%s: %u nodes in %u classes, %u elements in %u\n", argv[1], node_count, nodes, elements, classes - nodes);
}
