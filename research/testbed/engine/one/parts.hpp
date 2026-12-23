// The unknowns of a timed program cut into parts that never meet in the held factor: whole subtrees of a thinned L's
// elimination tree, and the top that all of them lead to. The parts are fixed for the run and do not depend on the number of
// threads, so that every sum over them is made in one order: the same bits on one thread and on more. An entry by which a later
// factor would join two parts is left out of it, as small ones are.
//
// A thread owns the rows of whole parts, and a share of the top's rows, in everything but the sweeps through the top.
#pragma once
#include "sparse_factor.hpp"
#include <algorithm>
#include <functional>
#include <new>
#include <numeric>

namespace one {        // a-one.cpp's own, as engine/parts.hpp stood when round 7 c counted it

template <class T> struct Lined {                           // a vector's memory on a line of its own
    using value_type = T;
    Lined() = default;
    template <class U> Lined(const Lined<U>&) {}
    T* allocate(size_t n) { return static_cast<T*>(::operator new(n * sizeof(T), std::align_val_t(64))); }
    void deallocate(T* p, size_t) { ::operator delete(p, std::align_val_t(64)); }
    bool operator==(const Lined&) const { return true; }
    bool operator!=(const Lined&) const { return false; }
};
template <class T> using Lines = std::vector<T, Lined<T>>;

struct Parts {
    static const int line = 16;                             // parts begin at multiples of this: no line of f32 or f64 has two owners
    int count = 1, n = 0;
    Ints from;                                              // part p: from[p] .. from[p + 1]; the top: from[count] .. n
    Ints piece;                                             // of the top's rows, part p's share: piece[p] .. piece[p + 1]

    int top() const { return from[count]; }
    int part_of(int row) const { return row >= top() ? count : int(std::upper_bound(from.begin(), from.begin() + count, row) - from.begin()) - 1; }
    int owner_of(int row) const { return row < top() ? part_of(row) : int(std::upper_bound(piece.begin(), piece.end() - 1, row) - piece.begin()) - 1; }
    template <class F> void each(int p, F&& f) const { if (from[p] < from[p + 1]) f(from[p], from[p + 1]); if (piece[p] < piece[p + 1]) f(piece[p], piece[p + 1]); }

    // `l` is a factor in the order `order` (step -> unknown), `extra` the work of a row outside the sweeps, in entries. Gives the
    // parts and rewrites `order`: part by part, then the top.
    void cut(const SparseFactor& l, const Vec& extra, int wanted, Ints& order) {
        n = l.n; count = wanted;
        Ints part(n, 0);
        if (wanted > 1) {
            Vec work(n), under(n, 0);
            double all = 0, least = 1e300;
            for (int j = 0; j < n; j++) { work[j] = extra[j] + 2 * (l.start[j + 1] - l.start[j]); all += work[j]; }
            for (int j = 0; j < n; j++) { under[j] += work[j]; if (l.start[j] < l.start[j + 1]) under[l.row[l.start[j]]] += under[j]; }
            for (double limit : {-.002, -.005, -.01, -.02, -.03, -.05, -.08, -.12, -.18, -.25, 1.0, .7, .5, .35, .25, .17, .12, .08, .05, .03, .02}) {
                // The top: the last rows, or every column with too much under it; with a column all that it leads to.
                std::vector<char> top(n, 0);
                for (int j = 0; j < n; j++) {
                    if (limit < 0 ? j >= n * (1 + limit) : under[j] > limit * all / wanted) top[j] = 1;
                    if (top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) top[l.row[p]] = 1;
                }
                Ints piece_(n);
                std::iota(piece_.begin(), piece_.end(), 0);
                auto find = [&](int v) { while (piece_[v] != v) v = piece_[v] = piece_[piece_[v]]; return v; };
                for (int j = 0; j < n; j++) if (!top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) if (!top[l.row[p]]) piece_[find(j)] = find(l.row[p]);
                Vec weight(n, 0), load(wanted, 0);
                double above = 0;
                for (int j = 0; j < n; j++) (top[j] ? above : weight[find(j)]) += work[j];
                Ints roots, owner(n, -1);
                for (int j = 0; j < n; j++) if (!top[j] && find(j) == j) roots.push_back(j);
                std::stable_sort(roots.begin(), roots.end(), [&](int a, int b) { return weight[a] > weight[b]; });
                for (int r : roots) { const int t = std::min_element(load.begin(), load.end()) - load.begin(); owner[r] = t; load[t] += weight[r]; }
                const double chain = above + *std::max_element(load.begin(), load.end());
                if (chain >= least) continue;
                least = chain;
                for (int j = 0; j < n; j++) part[j] = top[j] ? wanted : owner[find(j)];
            }
            // Whole lines: the last few rows of a part lead only to the top, so they may join it.
            Ints size(wanted + 1, 0);
            for (int v : part) size[v]++;
            for (int p = 0; p < wanted; p++) for (int j = n - 1, over = size[p] % line; over > 0; j--) if (part[j] == p) { part[j] = wanted; over--; }
        }
        Ints step(n);
        std::iota(step.begin(), step.end(), 0);
        std::stable_sort(step.begin(), step.end(), [&](int a, int b) { return part[a] < part[b]; });
        from.assign(wanted + 2, 0);
        for (int v : part) from[v + 1]++;
        for (int p = 0; p <= wanted; p++) from[p + 1] += from[p];
        piece.clear();
        for (int p = 0; p <= wanted; p++) piece.push_back(p == wanted ? n : top() + (n - top()) * p / wanted / line * line);
        Ints now(n);
        for (int k = 0; k < n; k++) now[k] = order[step[k]];
        order = now;
    }
};
} // namespace one
