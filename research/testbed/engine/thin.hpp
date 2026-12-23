// The exact factor and solve of a thin matrix for a team of threads: L U without exchanges on the tree of parts (parts.hpp), and
// both substitutions, all as one kind of step,
//     place = source - sum of products of earlier places,      then times a pivot's reciprocal, or its own reciprocal,
// taken eight at a time: steps of one level of waiting, one kind and as many products each. A step's arithmetic does not
// depend on the steps beside it (the same order, fused one after another), so the bits do not depend on the threads. Good for
// a few products a row; a thick matrix has tiles.
#pragma once
#include "pulls.hpp"
#include <cmath>

// The pattern of L for `order`, columns below the diagonal, for a symmetric pattern; empty where the products pass `most`.
inline SparseFactor whole_pattern(const Rows& rows, const Ints& order, double most) {
    const int n = rows.n;
    SparseFactor l;
    l.n = n; l.start = {0};
    Ints step(n), mark(n, -1), first(n, -1), next(n, -1), column;
    for (int k = 0; k < n; k++) step[order[k]] = k;
    for (int j = 0; j < n; j++) {
        column.clear();
        const auto meet = [&](int i) { if (i > j && mark[i] != j) { mark[i] = j; column.push_back(i); } };
        for (int p = rows.start[order[j]]; p < rows.start[order[j] + 1]; p++) meet(step[rows.column[p]]);
        for (int k = first[j]; k >= 0; k = next[k]) for (int p = l.start[k]; p < l.start[k + 1]; p++) meet(l.row[p]);
        std::sort(column.begin(), column.end());
        l.row.insert(l.row.end(), column.begin(), column.end());
        l.start.push_back(l.row.size());
        l.products += double(column.size()) * column.size();
        if (l.products > most) return {};
        if (!column.empty()) { next[j] = first[column[0]]; first[column[0]] = j; }
    }
    return l;
}

struct ThinFactor {
    enum Kind { upper, below, right, pivot, answer };       // U; L; L^-1 b; 1 / pivot; the solution
    struct Group { Kind kind; int terms, first, wide, end; size_t at; };    // steps first .. first + 8 wide by eights, the rest alone
    struct Program { std::vector<Group> groups; };
    std::vector<Program> rising, falling;                   // by set of the shares
    Ints source, by;                                        // of a step: where it starts from, the pivot's place
    Ints one, other;                                        // of a product, side by side for eight steps
    Ints answer_at;                                         // by row
    Lines<double> value;                                    // a place a step, in the order they are made
    double terms = 0, steps = 0, products = 0;

    // `rows` in the tree's order; `nothing`: a place of the values that holds zero.
    void build(const Rows& rows, const Parts& parts, const Shares& shares, int nothing) {
        const int n = rows.n;
        Ints same(n);
        std::iota(same.begin(), same.end(), 0);
        const SparseFactor l = whole_pattern(rows, same, 1e300);
        const int below_ = l.row.size(), all = 3 * n + 2 * below_;
        products = l.products;
        const auto U = [&](int q) { return 3 * n + q; };
        const auto L = [&](int q) { return 3 * n + below_ + q; };
        const auto Y = [&](int j) { return n + j; };
        const auto X = [&](int j) { return 2 * n + j; };
        const auto at = [&](int column, int row) { return int(std::lower_bound(l.row.begin() + l.start[column], l.row.begin() + l.start[column + 1], row) - l.row.begin()); };
        const auto entry = [&](int i, int j) { const auto from = rows.column.begin() + rows.start[i], to = rows.column.begin() + rows.start[i + 1], p = std::lower_bound(from, to, j); return p != to && *p == j ? int(p - rows.column.begin()) : nothing; };
        std::vector<std::vector<std::pair<int, int>>> of(all);
        for (int k = 0; k < n; k++) for (int a = l.start[k]; a < l.start[k + 1]; a++) {
            const int i = l.row[a];
            of[Y(i)].push_back({L(a), Y(k)});
            of[X(k)].push_back({U(a), X(i)});
            for (int b = l.start[k]; b < l.start[k + 1]; b++) { const int j = l.row[b]; of[i == j ? i : i < j ? U(at(i, j)) : L(at(j, i))].push_back({L(a), U(b)}); }
        }
        Ints kind(all), from(all), pivot_of(all, 0), set(all), level(all, 0), set_of(parts.node.size());
        for (size_t s = 0; s < shares.set.size(); s++) for (int v : shares.set[s].nodes) set_of[v] = s;
        const auto place_level = [&](int step) {
            int most = 0;
            const bool down = kind[step] == answer;
            const auto wait = [&](int s) { if (set[s] == set[step] && (kind[s] == answer) == down) most = std::max(most, level[s] + 1); };
            for (auto [a, b] : of[step]) { wait(a); wait(b); }
            if (kind[step] == below || down) wait(pivot_of[step]);
            if (down) wait(from[step]);
            level[step] = most;
        };
        for (int j = 0; j < n; j++) {
            const int s = set_of[parts.node_of[j]];
            const auto step = [&](int id, Kind k, int source_) { kind[id] = k; from[id] = source_; pivot_of[id] = j; set[id] = s; place_level(id); };
            step(j, pivot, entry(j, j));
            step(Y(j), right, j);
            for (int q = l.start[j]; q < l.start[j + 1]; q++) { step(U(q), upper, entry(j, l.row[q])); step(L(q), below, entry(l.row[q], j)); }
        }
        for (int j = n - 1; j >= 0; j--) { const int id = X(j); kind[id] = answer; from[id] = Y(j); pivot_of[id] = j; set[id] = set_of[parts.node_of[j]]; place_level(id); }
        Ints order(all), place(all);
        std::iota(order.begin(), order.end(), 0);
        const auto key = [&](int a) { return std::make_tuple(set[a], kind[a] == answer, level[a], kind[a], (int)of[a].size()); };
        std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return key(a) < key(b); });
        for (int k = 0; k < all; k++) place[order[k]] = k;
        rising.assign(shares.set.size(), {}); falling.assign(shares.set.size(), {});
        source.resize(all); by.resize(all); value.assign(all, 0); answer_at.resize(n);
        for (int j = 0; j < n; j++) answer_at[j] = place[X(j)];
        for (int i = 0; i < all;) {
            int j = i;
            while (j < all && key(order[j]) == key(order[i])) j++;
            const int a = order[i], count = of[a].size();
            const Group g{(Kind)kind[a], count, i, (j - i) / 8, j, one.size()};
            for (int k = i; k < j; k++) { const int s = order[k]; source[k] = kind[s] == answer ? place[from[s]] : from[s]; by[k] = place[pivot_of[s]]; }
            const auto add = [&](int k, int t) { one.push_back(place[of[order[k]][t].first]); other.push_back(place[of[order[k]][t].second]); };
            for (int v = 0; v < g.wide; v++) for (int t = 0; t < count; t++) for (int lane = 0; lane < 8; lane++) add(i + 8 * v + lane, t);
            for (int k = i + 8 * g.wide; k < j; k++) for (int t = 0; t < count; t++) add(k, t);
            (kind[a] == answer ? falling : rising)[set[a]].groups.push_back(g);
            i = j;
        }
        terms = one.size(); steps = all;
    }

    // One set's steps on the way up (factor and L^-1 b) or down. False: a pivot failed.
    bool run(const Program& p, const double* matrix, const double* b) {
        double* v = value.data();
        bool good = true;
        for (const Group& g : p.groups) {
            const double* from = g.kind == right ? b : g.kind == answer ? v : matrix;
            const int *o = one.data() + g.at, *q = other.data() + g.at;
            int k = g.first;
            for (int w = 0; w < g.wide; w++, k += 8) {
                Eight sum = Eight::take(from, &source[k]);
                for (int t = 0; t < g.terms; t++, o += 8, q += 8) sum.less(Eight::take(v, o), Eight::take(v, q));
                if (g.kind == below || g.kind == answer) sum.times(Eight::take(v, &by[k]));
                sum.store(v + k);
                if (g.kind == pivot) for (int l = 0; l < 8; l++) good &= reciprocal(v[k + l], from[source[k + l]]);
            }
            for (; k < g.end; k++) {
                double sum = from[source[k]];
                for (int t = 0; t < g.terms; t++, o++, q++) sum = __builtin_fma(-v[*o], v[*q], sum);
                if (g.kind == below || g.kind == answer) sum *= v[by[k]];
                v[k] = sum;
                if (g.kind == pivot) good &= reciprocal(v[k], from[source[k]]);
            }
        }
        return good;
    }
private:
    static bool reciprocal(double& v, double was) { const bool good = std::fabs(v) > 1e-13 * std::fabs(was) && std::isfinite(v); v = 1 / v; return good; }
};
