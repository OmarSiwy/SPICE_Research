// The unknowns of a timed program as a tree: parts that never meet in the held factor (whole subtrees of a thinned L's elimination
// tree), and above each two of them the rows that both lead to, up to one top. The tree is fixed for the run and does not depend on the
// number of threads, so that every sum is made in one order: the same bits on one thread and on more. An entry by which a
// later factor would join two branches is left out of it, as small ones are.
//
// A thread owns whole parts, and of every node above them a share of the rows, in everything but the sweeps and the factor. There a
// node is one thread's, and waits only for its two branches.
#pragma once
#include "sparse_factor.hpp"
#include <algorithm>
#include <cmath>
#include <functional>
#include <new>
#include <numeric>
#include <vector>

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

struct Span { int from, to; };

struct Parts {
    static const int line = 16;                             // nodes begin at multiples of this: no line of f32 or f64 has two owners
    // The parts are nodes 0 .. count - 1; then those above, a level at a time, the top last. Rows from .. to; the parts under it
    // lo .. hi; its branches, or -1.
    struct Node { int from = 0, to = 0, lo = 0, hi = 0, parent = -1, child[2] = {-1, -1}; };
    int count = 1, n = 0;
    std::vector<Node> node;
    std::vector<std::vector<Span>> spans;                   // by part: its rows, then its share of every node above it
    Ints node_of, owner;                                    // by row: its node; the part that has it in its spans

    bool above(int a, int b) const { return node[a].lo <= node[b].lo && node[a].hi >= node[b].hi; }     // a is b or over it
    int depth() const { int d = 1; while ((1 << (d - 1)) < count) d++; return d; }

    // How long the sweeps' longest path is on a core a part, and all of their work, in entries, for a factor `l` cut like this.
    struct Path { double longest = 0, all = 0; size_t entries = 0; };

    // `l` is a factor in the order `order` (step -> unknown), `extra` the work of a row outside the sweeps, in entries. `wanted`:
    // a power of two. Gives the tree and rewrites `order`: part by part, then the nodes above, each after its branches.
    Path cut(const SparseFactor& l, const Vec& extra, int wanted, Ints& order) {
        n = l.n; count = wanted;
        node.assign(2 * count - 1, {});
        for (int p = 0; p < count; p++) { node[p].lo = p; node[p].hi = p + 1; }
        for (int below = 0, width = count, at = count; width > 1; below += width, width /= 2) for (int k = 0; k < width; k += 2, at++) {
            Node& v = node[at];
            v.child[0] = below + k; v.child[1] = below + k + 1;
            v.lo = node[below + k].lo; v.hi = node[below + k + 1].hi;
            node[below + k].parent = node[below + k + 1].parent = at;
        }
        Vec work(n);
        for (int j = 0; j < n; j++) work[j] = extra[j] + 2 * (l.start[j + 1] - l.start[j]);
        std::vector<Ints> rows(node.size());
        Ints all(n);
        std::iota(all.begin(), all.end(), 0);
        split(l, work, all, node.size() - 1, rows);
        // Whole lines: the last few rows of a node lead only to the nodes above it, so they may join the next.
        for (size_t v = 0; v + 1 < node.size(); v++) for (int over = rows[v].size() % line; over > 0; over--) { Ints& up = rows[node[v].parent]; up.insert(std::lower_bound(up.begin(), up.end(), rows[v].back()), rows[v].back()); rows[v].pop_back(); }
        Ints now;
        node_of.clear();
        Vec path(node.size(), 0);
        Path found;
        for (size_t v = 0; v < node.size(); v++) {
            node[v].from = now.size();
            for (int j : rows[v]) { now.push_back(order[j]); node_of.push_back(v); path[v] += work[j]; found.all += work[j]; }
            node[v].to = now.size();
            if (node[v].child[0] >= 0) path[v] += std::max(path[node[v].child[0]], path[node[v].child[1]]);
        }
        found.longest = path.back(); found.entries = l.row.size();
        order = now;
        spans.assign(count, {});
        owner.assign(n, 0);
        for (int p = 0; p < count; p++) for (int v = p; v >= 0; v = node[v].parent) {
            const Node& of = node[v];
            const auto share = [&](int k) { return k == of.hi - of.lo ? of.to : of.from + int((long)(of.to - of.from) * k / (of.hi - of.lo)) / line * line; };
            const Span s{share(p - of.lo), share(p - of.lo + 1)};
            if (s.from < s.to) spans[p].push_back(s);
            for (int i = s.from; i < s.to; i++) owner[i] = p;
        }
        return found;
    }

private:
    // The rows of `set` (ascending) under node v: what the two branches both lead to stays at v. Tried are tops made of the last rows and
    // of the columns with too much under them, with a column always all that it leads to; the shortest path is taken.
    void split(const SparseFactor& l, const Vec& work, const Ints& set, int v, std::vector<Ints>& rows) const {
        if (node[v].child[0] < 0) { rows[v] = set; return; }
        std::vector<char> here(n, 0), top(n, 0), met(n, 0), side(n, 0);
        for (int j : set) here[j] = 1;
        double all = 0, least = 1e300;
        Vec under(n, 0), weight(n, 0);
        for (int j : set) { under[j] += work[j]; all += work[j]; for (int p = l.start[j]; p < l.start[j + 1]; p++) if (here[l.row[p]]) { under[l.row[p]] += under[j]; break; } }
        Ints piece(n), owner_(n, 0), best;
        const auto find = [&](int a) { while (piece[a] != a) a = piece[a] = piece[piece[a]]; return a; };
        const double halves = (node[v].hi - node[v].lo) / 2;
        const size_t m = set.size();
        for (int step = 0; step < 62; step++) {
            const double share = step < 32 ? (step ? .0015 * std::pow(1.2, step) : 0) : 0, most = step >= 32 ? all * std::pow(.87, step - 31) : 1e300;
            if (share > .5) continue;
            double above_ = 0, load[2] = {};
            for (size_t k = 0; k < m; k++) { top[set[k]] = (share > 0 && k >= m * (1 - share)) || under[set[k]] > most; piece[set[k]] = set[k]; weight[set[k]] = 0; }
            for (int j : set) if (top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) top[l.row[p]] = 1;
            for (int j : set) if (!top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) if (here[l.row[p]] && !top[l.row[p]]) piece[find(j)] = find(l.row[p]);
            for (int j : set) (top[j] ? above_ : weight[find(j)]) += work[j];
            Ints roots;
            for (int j : set) if (!top[j] && find(j) == j) roots.push_back(j);
            std::stable_sort(roots.begin(), roots.end(), [&](int a, int b) { return weight[a] > weight[b]; });
            for (int r : roots) { const int t = load[1] < load[0]; owner_[r] = t; load[t] += weight[r]; }
            // A row of the top that only one branch leads to goes down to that branch, the first rows first.
            for (int j : set) met[j] = 0;
            for (int j : set) {
                side[j] = !top[j] ? owner_[find(j)] : met[j] == 0 ? load[1] < load[0] : met[j] == 1 ? 0 : met[j] == 2 ? 1 : 2;
                if (top[j] && side[j] < 2) { above_ -= work[j]; load[int(side[j])] += work[j]; }
                for (int p = l.start[j]; p < l.start[j + 1]; p++) if (here[l.row[p]]) met[l.row[p]] |= 1 << side[j];
            }
            // The path on two cores and on as many as there are parts here, each over the even share of its cores: a tree that
            // serves many must not halve the work badly for two. Below, each half is cut on; a third more than an even
            // share is what that has come to.
            const double more = std::max(load[0], load[1]), chain = (above_ + more) * 2 + (halves > 1 ? (above_ + more / halves * 1.3) * 2 * halves : 0);
            if (chain >= least) continue;
            least = chain;
            best.resize(m);
            for (size_t k = 0; k < m; k++) best[k] = side[set[k]];
        }
        Ints half[2];
        for (size_t k = 0; k < m; k++) (best[k] == 2 ? rows[v] : half[best[k]]).push_back(set[k]);
        for (int side : {0, 1}) split(l, work, half[side], node[v].child[side], rows);
    }
};

// The tree shared out to `size` threads, or to one core a part when a trace is wanted: a unit is a run of parts, with every
// node that lies wholly over them; the nodes over more than one unit are shared, each done by the unit of its last part.
// A set is a unit (0 .. units - 1) or a shared node (units ..).
struct Shares {
    struct Set { Ints nodes; std::vector<Span> rows; int lo = 0, hi = 0, owner = 0; Ints branches, over; };   // nodes ascending; the sets it waits for, going up and coming down
    int units = 1;
    std::vector<Set> set;
    std::vector<std::vector<Span>> spans;                   // by unit: the rows its parts keep, runs joined
    int unit_of(int part) const { int u = 0; while (set[u].hi <= part) u++; return u; }
    void build(const Parts& parts, int units_) {
        units = units_;
        set.assign(units, {}); spans.assign(units, {});
        Ints set_of(parts.node.size(), -1);
        for (int u = 0; u < units; u++) { set[u].lo = (long)parts.count * u / units; set[u].hi = (long)parts.count * (u + 1) / units; set[u].owner = u; }
        for (size_t v = 0; v < parts.node.size(); v++) {
            const auto& of = parts.node[v];
            for (int u = 0; u < units; u++) if (of.lo >= set[u].lo && of.hi <= set[u].hi) set_of[v] = u;
            if (set_of[v] < 0) { set_of[v] = set.size(); set.push_back({{}, {}, of.lo, of.hi, 0, {}, {}}); for (int u = 0; u < units; u++) if (of.hi > set[u].lo && of.hi <= set[u].hi) set.back().owner = u; }
            Set& mine = set[set_of[v]];
            mine.nodes.push_back(v);
            join(mine.rows, {of.from, of.to});
        }
        const auto once = [](Ints& to, int v) { if (std::find(to.begin(), to.end(), v) == to.end()) to.push_back(v); };
        for (size_t v = 0; v < parts.node.size(); v++) if (const int up = parts.node[v].parent; up >= 0 && set_of[up] != set_of[v]) { once(set[set_of[up]].branches, set_of[v]); once(set[set_of[v]].over, set_of[up]); }
        for (int u = 0; u < units; u++) {
            std::vector<Span> all;
            for (int p = set[u].lo; p < set[u].hi; p++) for (Span s : parts.spans[p]) all.push_back(s);
            std::sort(all.begin(), all.end(), [](Span a, Span b) { return a.from < b.from; });
            for (Span s : all) join(spans[u], s);
        }
    }
private:
    static void join(std::vector<Span>& to, Span s) { if (s.from == s.to) return; if (!to.empty() && to.back().to == s.from) to.back().to = s.to; else to.push_back(s); }
};
