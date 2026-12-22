#include "linear.hpp"
#include "counts.hpp"
#include "run.hpp"
#include "klu.h"
#include <algorithm>
#include <cmath>
#include <functional>

// ---- the testbed's own LU ----

Ints StaticLU::order(const std::vector<Ints>& neighbours) const {
    // Minimum degree with ties by number; the graph is kept explicitly, which is enough for the sizes of the transient bench.
    std::vector<Ints> adj = neighbours;
    const int count = adj.size();
    std::vector<char> done(count, 0);
    std::vector<std::pair<int, int>> heap;
    auto later = std::greater<std::pair<int, int>>();
    for (int i = 0; i < count; i++) heap.push_back({(int)adj[i].size(), i});
    std::make_heap(heap.begin(), heap.end(), later);
    Ints sequence, merged;
    while ((int)sequence.size() < count) {
        std::pop_heap(heap.begin(), heap.end(), later);
        auto [degree, v] = heap.back();
        heap.pop_back();
        if (done[v] || degree != (int)adj[v].size()) continue;
        done[v] = 1;
        sequence.push_back(v);
        for (int u : adj[v]) {
            merged.clear();
            std::set_union(adj[u].begin(), adj[u].end(), adj[v].begin(), adj[v].end(), std::back_inserter(merged));
            merged.erase(std::remove_if(merged.begin(), merged.end(), [&](int z) { return z == u || z == v; }), merged.end());
            adj[u] = merged;
            heap.push_back({(int)adj[u].size(), u});
            std::push_heap(heap.begin(), heap.end(), later);
        }
    }
    return sequence;
}

void StaticLU::analyse(const Rows& rows, Counts& count) {
    n = rows.n;
    std::vector<Ints> adj(n);
    for (int r = 0; r < n; r++)
        for (int p = rows.start[r]; p < rows.start[r + 1]; p++)
            if (rows.column[p] != r) { adj[r].push_back(rows.column[p]); adj[rows.column[p]].push_back(r); }
    for (auto& a : adj) { std::sort(a.begin(), a.end()); a.erase(std::unique(a.begin(), a.end()), a.end()); }
    const Ints sequence = order(adj);
    place.assign(n, 0);
    for (int k = 0; k < n; k++) place[sequence[k]] = k;

    // The filled pattern: a step's row is its own entries and those of the steps it is the first target of.
    std::vector<Ints> row(n), children(n);
    Ints mark(n, -1), level(n, 0);
    for (int k = 0; k < n; k++) {
        mark[k] = k;
        auto add = [&](int j) { if (j > k && mark[j] != k) { mark[j] = k; row[k].push_back(j); } };
        for (int j : adj[sequence[k]]) add(place[j]);
        for (int child : children[k]) for (int j : row[child]) add(j);
        std::sort(row[k].begin(), row[k].end());
        if (!row[k].empty()) children[row[k][0]].push_back(k);
    }
    start.assign(n + 1, 0);
    index.clear();
    levels = 0;
    for (int k = 0; k < n; k++) {
        index.insert(index.end(), row[k].begin(), row[k].end());
        start[k + 1] = index.size();
        for (int j : row[k]) level[j] = std::max(level[j], level[k] + 1);
        levels = std::max(levels, level[k] + 1);
    }
    const int m = index.size();
    auto position = [&](int r, int c) {
        if (r == c) return r;
        int k = std::min(r, c), other = std::max(r, c);
        int e = std::lower_bound(index.begin() + start[k], index.begin() + start[k + 1], other) - index.begin();
        return r < c ? n + e : n + m + e;
    };
    double pairs = 0;
    for (int k = 0; k < n; k++) pairs += double(row[k].size()) * row[k].size();
    if (pairs > 3e8) refuse("the testbed's own LU lists every product, and this factor has " + std::to_string((long)pairs) + ": bring a solver with blocks");
    targets.clear();
    targets.reserve((size_t)pairs);
    for (int k = 0; k < n; k++)
        for (int a = start[k]; a < start[k + 1]; a++) for (int b = start[k]; b < start[k + 1]; b++) targets.push_back(position(index[a], index[b]));
    entry_of.assign(rows.column.size(), 0);
    for (int r = 0; r < n; r++)
        for (int p = rows.start[r]; p < rows.start[r + 1]; p++) entry_of[p] = position(place[r], place[rows.column[p]]);
    work.assign(n, 0);
    count.analyses++;
    count.notes["levels"] = levels;                        // the longest chain of dependent pivots
}

bool StaticLU::factor(const Vec& values, Vec& f, Counts& count) {
    f.assign(entries(), 0);
    for (size_t p = 0; p < values.size(); p++) f[entry_of[p]] += values[p];
    const int m = index.size();
    const int* target = targets.data();
    double *u = f.data() + n, *l = f.data() + n + m;
    for (int k = 0; k < n; k++) {
        const double pivot = f[k] = 1 / f[k];
        const int from = start[k], to = start[k + 1];
        for (int a = from; a < to; a++) {
            const double factor = l[a] *= pivot;
            for (int b = from; b < to; b++) f[*target++] -= factor * u[b];
        }
    }
    count.factors++;
    count.factor_pairs += targets.size();
    count.factor_entries += entries();
    count.bytes += 20. * targets.size() + 16. * entries();
    return true;
}

void StaticLU::solve(const Vec&, const Vec& f, Vec& y, Counts& count) {
    const int m = index.size();
    const double *u = f.data() + n, *l = f.data() + n + m;
    for (int i = 0; i < n; i++) work[place[i]] = y[i];
    for (int k = 0; k < n; k++) for (int a = start[k]; a < start[k + 1]; a++) work[index[a]] -= l[a] * work[k];
    for (int k = n - 1; k >= 0; k--) {
        double t = work[k];
        for (int a = start[k]; a < start[k + 1]; a++) t -= u[a] * work[index[a]];
        work[k] = t * f[k];
    }
    for (int i = 0; i < n; i++) y[i] = work[place[i]];
    count.solves++;
    count.solve_entries += entries();
    count.bytes += 12. * entries() + 16. * n;
}

// ---- KLU ----

struct Klu::State {
    klu_common common;
    klu_symbolic* symbolic = nullptr;
    klu_numeric* numeric = nullptr;
    int n = 0;
    Ints column_start, row, from;   // KLU reads columns; from[q] is the entry of the row form
    Vec values;
};

Klu::Klu() : state(new State) { klu_defaults(&state->common); }
Klu::~Klu() {
    if (state->numeric) klu_free_numeric(&state->numeric, &state->common);
    if (state->symbolic) klu_free_symbolic(&state->symbolic, &state->common);
}

void Klu::analyse(const Rows& rows, Counts& count) {
    State& s = *state;
    s.n = rows.n;
    s.column_start.assign(rows.n + 1, 0);
    for (int c : rows.column) s.column_start[c + 1]++;
    for (int c = 0; c < rows.n; c++) s.column_start[c + 1] += s.column_start[c];
    Ints next = s.column_start;
    s.row.resize(rows.column.size());
    s.from.resize(rows.column.size());
    for (int r = 0; r < rows.n; r++)
        for (int p = rows.start[r]; p < rows.start[r + 1]; p++) { int q = next[rows.column[p]]++; s.row[q] = r; s.from[q] = p; }
    s.values.resize(rows.column.size());
    if (s.numeric) klu_free_numeric(&s.numeric, &s.common);
    if (s.symbolic) klu_free_symbolic(&s.symbolic, &s.common);
    s.symbolic = klu_analyze(s.n, s.column_start.data(), s.row.data(), &s.common);
    count.analyses++;
}

void Klu::choose_pivots() { if (state->numeric) klu_free_numeric(&state->numeric, &state->common); }

bool Klu::factor(const Vec& values, Vec&, Counts& count) {
    State& s = *state;
    for (size_t q = 0; q < s.values.size(); q++) s.values[q] = values[s.from[q]];
    bool good = s.numeric && klu_refactor(s.column_start.data(), s.row.data(), s.values.data(), s.symbolic, s.numeric, &s.common);
    if (!good || s.common.status != KLU_OK) {
        if (s.numeric) klu_free_numeric(&s.numeric, &s.common);
        s.numeric = klu_factor(s.column_start.data(), s.row.data(), s.values.data(), s.symbolic, &s.common);
        if (!s.numeric) return false;
        klu_flops(s.symbolic, s.numeric, &s.common);     // two operations a pair, one a division
    }
    count.factors++;
    count.factor_pairs += (long)(s.common.flops / 2);
    count.factor_entries += s.numeric->lnz + s.numeric->unz + s.numeric->nzoff;
    count.bytes += 10. * s.common.flops + 12. * (s.numeric->lnz + s.numeric->unz);
    return true;
}

void Klu::solve(const Vec&, const Vec&, Vec& y, Counts& count) {
    State& s = *state;
    klu_solve(s.symbolic, s.numeric, s.n, 1, y.data(), &s.common);
    count.solves++;
    const long touched = s.numeric->lnz + s.numeric->unz + s.numeric->nzoff;
    count.solve_entries += touched;
    count.bytes += 12. * touched + 16. * s.n;
}
