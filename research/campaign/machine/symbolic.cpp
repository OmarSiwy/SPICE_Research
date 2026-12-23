// lin-symbolic-large: the factor's structure from the elimination tree against the depth-first walk the core does.
//   symbolic <matrices file> <order file: int32, step -> unknown>
// Both give, for every step, the sorted rows of L of A + A^T in the given order; they must agree entry by entry.
#include "common.hpp"
#include <numeric>
typedef std::vector<int> Ints;

int main(int argc, char** argv) {
    if (argc < 3) return 2;
    FILE* f = std::fopen(argv[1], "rb");
    long head[3];
    if (!f || std::fread(head, 8, 3, f) != 3) return 1;
    const int n = head[0];
    Ints start(n + 1), column(head[1]), order(n), step(n);
    if (std::fread(start.data(), 4, n + 1, f) != (size_t)n + 1 || std::fread(column.data(), 4, head[1], f) != (size_t)head[1]) return 1;
    std::fclose(f);
    f = std::fopen(argv[2], "rb");
    if (!f || std::fread(order.data(), 4, n, f) != (size_t)n) return 1;
    std::fclose(f);
    for (int k = 0; k < n; k++) step[order[k]] = k;

    // A + A^T in steps, both triangles, each row sorted once.
    double t = now_ns();
    std::vector<Ints> near(n);
    for (int r = 0; r < n; r++) for (int j = start[r]; j < start[r + 1]; j++) if (column[j] != r) { near[step[r]].push_back(step[column[j]]); near[step[column[j]]].push_back(step[r]); }
    for (Ints& v : near) { std::sort(v.begin(), v.end()); v.erase(std::unique(v.begin(), v.end()), v.end()); }
    const double t_pattern = now_ns() - t;

    // The tree, then every row's subtree: time in proportion to the entries of L.
    t = now_ns();
    Ints parent(n, -1), ancestor(n, -1), mark(n, -1), counts(n);
    for (int i = 0; i < n; i++) for (int k : near[i]) { if (k >= i) break; for (int a = k; a != -1 && a < i;) { const int next = ancestor[a]; ancestor[a] = i; if (next == -1) parent[a] = i; a = next; } }
    for (int i = 0; i < n; i++) { mark[i] = i; for (int k : near[i]) { if (k >= i) break; for (int a = k; mark[a] != i; a = parent[a]) { mark[a] = i; counts[a]++; } } }
    std::vector<long> at(n + 1);
    for (int k = 0; k < n; k++) at[k + 1] = at[k] + counts[k];
    Ints rows(at[n]);
    std::vector<long> fill(at.begin(), at.end() - 1);
    std::fill(mark.begin(), mark.end(), -1);
    for (int i = 0; i < n; i++) { mark[i] = i; for (int k : near[i]) { if (k >= i) break; for (int a = k; mark[a] != i; a = parent[a]) { mark[a] = i; rows[fill[a]++] = i; } } }
    const double t_tree = now_ns() - t;
    double pairs = 0;
    for (int c : counts) pairs += (double)c * c;

    // The walk: column by column, everything reached through the columns of L done so far; `prune` stops a column's list at
    // its first entry (its parent), which reaches the rest: symmetric pruning.
    for (bool prune : {false, true}) {
        t = now_ns();
        std::vector<Ints> low(n);
        std::fill(mark.begin(), mark.end(), -1);
        Ints stack, place(n), found;
        for (int i = 0; i < n; i++) {                       // column i: reach of near[i] through finished columns
            found.clear();
            mark[i] = i;
            for (int k : near[i]) {
                if (mark[k] == i) continue;
                if (k > i) { mark[k] = i; found.push_back(k); continue; }
                stack = {k}; mark[k] = i; place[k] = 0;
                while (!stack.empty()) {
                    const int s = stack.back();
                    const int end = prune ? std::min<size_t>(1, low[s].size()) : low[s].size();
                    bool deeper = false;
                    while (place[s] < end) {
                        const int r = low[s][place[s]++];
                        if (mark[r] == i) continue;
                        mark[r] = i;
                        if (r < i) { place[r] = 0; stack.push_back(r); deeper = true; break; }
                        found.push_back(r);
                    }
                    if (!deeper) {
                        if (prune) for (size_t j = 1; j < low[s].size(); j++) { const int r = low[s][j]; if (r > i && mark[r] != i) { mark[r] = i; found.push_back(r); } }
                        stack.pop_back();
                    }
                }
            }
            std::sort(found.begin(), found.end());
            low[i] = found;
        }
        const double t_walk = now_ns() - t;
        long wrong = 0, entries = 0;
        for (int k = 0; k < n; k++) { entries += low[k].size(); if ((long)low[k].size() != at[k + 1] - at[k] || !std::equal(low[k].begin(), low[k].end(), rows.begin() + at[k])) wrong++; }
        if (!prune) std::printf("%s: %d unknowns, %ld entries in L, %.2e pairs; pattern %.1f ms, tree %.1f ms", argv[1], n, at[n], pairs, t_pattern / 1e6, t_tree / 1e6);
        std::printf(", %s %.1f ms (%ld columns differ)", prune ? "pruned walk" : "walk", t_walk / 1e6, wrong);
    }
    std::printf("; one refactor at 0.434 ns a pair %.1f ms\n", pairs * .434 / 1e6);
}
