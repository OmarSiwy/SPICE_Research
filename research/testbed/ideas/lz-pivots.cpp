// idea: ES-C8
// name: Order again when pivots left the diagonal
// changes: nothing: KLU as ngspice calls it, with two more factors beside every pivoted one, for their counts alone
// class: exact (a census)
// bench: op, tran
// hooks: the linear solver
// term: factor_pairs
// kill: no pivoted factor of an operating point has over 2 times the pairs of the same order with its pivots kept on the diagonal
// record: ../campaign/last/REPORT.md
#include "../engine/run.hpp"
#include "klu.h"
#include <algorithm>

namespace {

struct Census : LinearSolver {
    klu_common common;
    Ints start, row, from, start2, row2;
    Vec values, values2;
    klu_symbolic* symbolic = nullptr;
    klu_numeric* numeric = nullptr;
    int n = 0;
    double most = 0, most_again = 0, all = 0, all_diagonal = 0, all_again = 0, fresh = 0, over = 0, moved = 0;
    const char* name() const override { return "KLU, counted twice"; }
    Census() { klu_defaults(&common); }
    ~Census() { drop(); if (symbolic) klu_free_symbolic(&symbolic, &common); }
    void drop() { if (numeric) klu_free_numeric(&numeric, &common); }
    void analyse(const Rows& rows, Counts& count) override {
        n = rows.n;
        start.assign(n + 1, 0);
        for (int c : rows.column) start[c + 1]++;
        for (int c = 0; c < n; c++) start[c + 1] += start[c];
        Ints next = start;
        row.resize(rows.column.size()); from.resize(row.size()); values.resize(row.size());
        for (int r = 0; r < n; r++) for (int p = rows.start[r]; p < rows.start[r + 1]; p++) { const int q = next[rows.column[p]]++; row[q] = r; from[q] = p; }
        drop();
        if (symbolic) klu_free_symbolic(&symbolic, &common);
        symbolic = klu_analyze(n, start.data(), row.data(), &common);
        count.analyses++;
    }
    void choose_pivots() override { drop(); }
    // Pairs of a factor of `v` on the given pattern and order, pivots by threshold `tol`; -1 where it fails.
    double pairs(Ints& s, Ints& r, Vec& v, klu_symbolic* order, double tol) {
        klu_common c = common;
        c.tol = tol;
        klu_numeric* f = klu_factor(s.data(), r.data(), v.data(), order, &c);
        if (!f) return -1;
        klu_flops(order, f, &c);
        klu_free_numeric(&f, &c);
        return c.flops / 2;
    }
    void census(Counts& count) {
        klu_flops(symbolic, numeric, &common);
        const double here = common.flops / 2, straight = pairs(start, row, values, symbolic, 1e-30);
        // The rows moved so that every chosen pivot lies on the diagonal, ordered again.
        Ints to(n);
        for (int k = 0; k < n; k++) to[numeric->Pnum[k]] = symbolic->Q[k];
        start2 = start; row2 = row; values2 = values;
        for (int c = 0; c < n; c++) {
            std::vector<std::pair<int, double>> e;
            for (int q = start[c]; q < start[c + 1]; q++) e.push_back({to[row[q]], values[q]});
            std::sort(e.begin(), e.end());
            for (int q = start[c]; q < start[c + 1]; q++) { row2[q] = e[q - start[c]].first; values2[q] = e[q - start[c]].second; }
        }
        klu_common c = common;
        klu_symbolic* order = klu_analyze(n, start2.data(), row2.data(), &c);
        const double again = order ? pairs(start2, row2, values2, order, common.tol) : -1;
        if (order) klu_free_symbolic(&order, &c);
        fresh++;
        moved = std::max(moved, (double)numeric->noffdiag);
        if (straight > 0) { most = std::max(most, here / straight); over += here > 2 * straight; }
        if (again > 0) most_again = std::max(most_again, here / again);
        all += here; all_diagonal += straight; all_again += again;
        count.notes["pivoted factors"] = fresh;
        count.notes["pairs over the diagonal's, worst"] = most;
        count.notes["pairs over a second order's, worst"] = most_again;
        count.notes["over 2 times"] = over;
        count.notes["pivots off the diagonal, most"] = moved;
        count.notes["all pivoted over all diagonal"] = all / std::max(all_diagonal, 1.);
        count.notes["all pivoted over all ordered again"] = all / std::max(all_again, 1.);
        count.notes["pairs of the diagonal's, mean"] = all_diagonal / fresh;
    }
    bool factor(const Vec& v, Vec&, Counts& count) override {
        for (size_t q = 0; q < values.size(); q++) values[q] = v[from[q]];
        const bool good = numeric && klu_refactor(start.data(), row.data(), values.data(), symbolic, numeric, &common);
        if (!good || common.status != KLU_OK) {
            drop();
            numeric = klu_factor(start.data(), row.data(), values.data(), symbolic, &common);
            if (!numeric) return false;
            census(count);
        }
        count.factors++;
        count.factor_pairs += (long)(common.flops / 2);
        return true;
    }
    void solve(const Vec&, const Vec&, Vec& y, Counts& count) override { klu_solve(symbolic, numeric, n, 1, y.data(), &common); count.solves++; }
};

} // namespace

IDEA(lz_pivots, "ES-C8") {
    run.install_solver(idea, std::make_shared<Census>());
}
