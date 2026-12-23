// The linear part of the timed programs: GCR on the exact matrix behind a held, thinned L D L' of the device-free one
// (mx-incomplete, with the stop `share` of Newton's test times how far the update reaches), in f32 on sliced rows, cut into parts
// (parts.hpp). Every thread calls `make` and `solve` together. All threads meet twice a direction, over the correction's size and over
// the sums of the orthogonalisation; in the sweeps one waits only for the branches of its own node, and coming down for the
// node above. The sums are made part by part, each part's in f64, so that the bits do not depend on the number of threads.
#pragma once
#include "parts.hpp"
#include "sliced.hpp"
#include "team.hpp"
#include <cmath>
#include <cstring>
#include <x86intrin.h>

// The two sweeps over a set's rows in slices, once all nodes of the set and under it are made. `lower` and `upper` give a node's
// entries under the diagonal by columns and those over it, over their pivots, by rows: of L D L' the same ones.
struct Triangle { const int *start, *row; const float* value; };
template <class Lower, class Upper>
void slice_set(const Parts& parts, const Shares::Set& set, int to_set, Sliced& to, Lower&& lower, Upper&& upper, const std::vector<float>& inverse) {
    static thread_local Ints rows, place, by_row, index, next, start, row;
    static thread_local std::vector<float> values, value;
    rows.clear(); start.assign(1, 0); row.clear(); value.clear();
    if ((int)place.size() < parts.n) place.resize(parts.n);
    for (int v : set.nodes) {
        const Triangle p = upper(v);
        const int base = row.size(), m = parts.node[v].to - parts.node[v].from;
        for (int j = 0; j < m; j++) { place[parts.node[v].from + j] = rows.size(); rows.push_back(parts.node[v].from + j); start.push_back(base + p.start[j + 1]); }
        row.insert(row.end(), p.row, p.row + p.start[m]); value.insert(value.end(), p.value, p.value + p.start[m]);
    }
    const int m = rows.size();
    const auto ours = [&](int r) { for (const Span& s : set.rows) if (r >= s.from && r < s.to) return true; return false; };
    // By rows: every column of a node of the set or under it.
    by_row.assign(m + 1, 0);
    const auto each = [&](auto&& f) {
        for (size_t v = 0; v < parts.node.size(); v++) if (parts.node[v].lo >= set.lo && parts.node[v].hi <= set.hi && (int)v <= set.nodes.back()) {
            const Triangle p = lower(v);
            for (int j = 0; j < parts.node[v].to - parts.node[v].from; j++) for (int q = p.start[j]; q < p.start[j + 1]; q++) if (ours(p.row[q])) f(p.row[q], parts.node[v].from + j, p.value[q]);
        }
    };
    each([&](int r, int, float) { by_row[place[r] + 1]++; });
    for (int r = 0; r < m; r++) by_row[r + 1] += by_row[r];
    index.resize(by_row[m]); values.resize(by_row[m]);
    next.assign(by_row.begin(), by_row.end() - 1);
    each([&](int r, int j, float v) { const int q = next[place[r]]++; index[q] = j; values[q] = v; });
    to.down[to_set].build(parts.n, rows, by_row.data(), index.data(), values.data(), false);
    to.up[to_set].build(parts.n, rows, start.data(), row.data(), value.data(), true);
    for (int r : rows) to.inverse[r] = inverse[r];
}

// The thinned L D L' by nodes of the tree: a node's columns take updates from its branches and from its own, and it owes the
// nodes above the updates of all that is under them. Left-looking, as SparseFactor. `values` holds the entries of `rows`.
struct PartFactor {
    // Columns of the node, its rows ascending. What is owed: a column for every row of the nodes above, nearest node first.
    struct Piece { Ints start, row; std::vector<float> value; Ints owed_start, owed_row; Vec owed, owed_diagonal; bool good = true; };
    std::vector<Piece> piece;               // by node
    std::vector<float> inverse;
    void begin(const Parts& parts) { piece.resize(parts.node.size()); inverse.resize(parts.n); }
    void make(const Parts& parts, const Rows& rows, const double* values, double cut, int v) {
        const Parts::Node& of = parts.node[v];
        const int lo = of.from, hi = of.to, n = parts.n;
        Piece& me = piece[v];
        me.start.assign(1, 0); me.row.clear(); me.value.clear();
        me.owed_start.assign(1, 0); me.owed_row.clear(); me.owed.clear(); me.owed_diagonal.clear();
        me.good = true;
        for (int c : of.child) if (c >= 0 && !piece[c].good) { me.good = false; return; }
        static thread_local Ints first, next, at, touched, mark;
        static thread_local Vec dense, pivot;
        static thread_local int stamp = 0;
        if ((int)first.size() < n) { first.assign(n, -1); next.assign(n, -1); at.assign(n, 0); mark.assign(n, 0); dense.assign(n, 0); pivot.assign(n, 0); stamp = 0; }
        for (int up = v; up >= 0; up = parts.node[up].parent) std::fill(first.begin() + parts.node[up].from, first.begin() + parts.node[up].to, -1);
        const auto add = [&](int i, double w) { if (mark[i] != stamp) { mark[i] = stamp; dense[i] = 0; touched.push_back(i); } dense[i] += w; };
        const auto pulled = [&](int j) {                        // the updates from this node's own columns to column j
            double diagonal = 0;
            for (int k = first[j]; k >= 0;) {
                const int after = next[k], from = at[k], end = me.start[k - lo + 1];
                const double scaled = me.value[from] * pivot[k];
                diagonal -= scaled * me.value[from];
                for (int q = from + 1; q < end; q++) add(me.row[q], -scaled * me.value[q]);
                if (from + 1 < end) { const int to = me.row[from + 1]; at[k] = from + 1; next[k] = first[to]; first[to] = k; }
                k = after;
            }
            return diagonal;
        };
        const auto from_branches = [&](int place) {             // place: of the column among those that the branches owe
            double diagonal = 0;
            for (int c : of.child) if (c >= 0) {
                const Piece& p = piece[c];
                diagonal += p.owed_diagonal[place];
                for (int q = p.owed_start[place]; q < p.owed_start[place + 1]; q++) add(p.owed_row[q], p.owed[q]);
            }
            return diagonal;
        };
        for (int j = lo; j < hi; j++) {
            touched.clear(); stamp++;
            double diagonal = 0;
            for (int q = rows.start[j]; q < rows.start[j + 1]; q++) {
                const int i = rows.column[q];
                if (i == j) diagonal += values[q];
                else if (i > j && (i < hi || parts.above(parts.node_of[i], v))) add(i, values[q]);
            }
            diagonal += from_branches(j - lo);
            diagonal += pulled(j);
            if (!(diagonal > 0) || !std::isfinite(diagonal)) { me.good = false; return; }
            pivot[j] = diagonal;
            inverse[j] = float(1 / diagonal);
            std::sort(touched.begin(), touched.end());
            const size_t begun = me.row.size();
            for (int i : touched) { const double l = dense[i] / diagonal; if (std::fabs(l) >= cut && l != 0) { me.row.push_back(i); me.value.push_back(float(l)); } }
            me.start.push_back(me.row.size());
            if (begun < me.row.size()) { at[j] = begun; next[j] = first[me.row[begun]]; first[me.row[begun]] = j; }
        }
        int place = hi - lo;
        for (int up = of.parent; up >= 0; up = parts.node[up].parent) for (int j = parts.node[up].from; j < parts.node[up].to; j++, place++) {
            touched.clear(); stamp++;
            double diagonal = from_branches(place);
            diagonal += pulled(j);
            me.owed_diagonal.push_back(diagonal);
            for (int i : touched) { me.owed_row.push_back(i); me.owed.push_back(dense[i]); }
            me.owed_start.push_back(me.owed_row.size());
        }
    }
    void slices(const Parts& parts, const Shares::Set& set, int to_set, Sliced& to) const {
        const auto of = [&](int v) { const Piece& p = piece[v]; return Triangle{p.start.data(), p.row.data(), p.value.data()}; };
        slice_set(parts, set, to_set, to, of, of, inverse);
    }
};

// The thinned L U of a matrix that is not symmetric, by the same nodes, its pivots on the diagonal: at step j the column under
// the pivot and the row beside it are made together (Crout), each from the two lists of what stands before them, and each
// loses what is small beside the pivot. `mirror`: the place of an entry's counterpart across the diagonal.
struct PartLU {
    struct Side { Ints start, row; std::vector<float> value; Ints owed_start, owed_row; Vec owed; };
    struct Piece { Side column, line; std::vector<float> scaled; Vec owed_diagonal; bool good = true; };    // L by columns; U by rows, and that over its pivot
    std::vector<Piece> piece;               // by node
    std::vector<float> inverse;
    void begin(const Parts& parts) { piece.resize(parts.node.size()); inverse.resize(parts.n); }
    void make(const Parts& parts, const Rows& rows, const Ints& mirror, const double* values, double cut, int v) {
        const Parts::Node& of = parts.node[v];
        const int lo = of.from, hi = of.to, n = parts.n;
        Piece& me = piece[v];
        for (Side* s : {&me.column, &me.line}) { s->start.assign(1, 0); s->row.clear(); s->value.clear(); s->owed_start.assign(1, 0); s->owed_row.clear(); s->owed.clear(); }
        me.scaled.clear(); me.owed_diagonal.clear();
        me.good = true;
        for (int c : of.child) if (c >= 0 && !piece[c].good) { me.good = false; return; }
        // For each side: the steps whose next entry stands at a row, their place in it, and the line being made. The order of a
        // list follows from the tree alone.
        struct Work {
            Ints first, next, at, mark, touched; Vec dense;
            int count = 0, stamp = 0;
            void begin() { count = 0; stamp++; }
            void add(int i, double by) { if (mark[i] != stamp) { mark[i] = stamp; dense[i] = by; touched[count++] = i; } else dense[i] += by; }
            void link(const Side& s, int k, int from, int to) { at[k] = from; if (from < to) { int& head = first[s.row[from]]; next[k] = head; head = k; } }
        };
        static thread_local Work kept[2];
        Work &C = kept[0], &L = kept[1];
        for (Work* w : {&C, &L}) {
            if ((int)w->first.size() < n) { w->first.assign(n, -1); w->next.assign(n, -1); w->at.assign(n, 0); w->mark.assign(n, 0); w->touched.assign(n, 0); w->dense.assign(n, 0); w->stamp = 0; }
            for (int up = v; up >= 0; up = parts.node[up].parent) std::fill(w->first.begin() + parts.node[up].from, w->first.begin() + parts.node[up].to, -1);
        }
        // The updates from this node's own steps to column and row j; what they take from the pivot. A step that has both l(j, k)
        // and u(k, j) stands in both lists: its place in the other side is past j for what is added, and read before it moves.
        const auto pulled = [&](int j) {
            double diagonal = 0;
            const int *of_column = me.column.start.data() - lo, *of_line = me.line.start.data() - lo;
            for (int k = C.first[j]; k >= 0; k = C.next[k]) {   // l(j, k) times row k of U
                const double l = me.column.value[C.at[k]];
                const int to = of_line[k + 1];
                int q = L.at[k];
                if (q < to && me.line.row[q] == j) diagonal -= l * me.line.value[q++];
                for (; q < to; q++) L.add(me.line.row[q], -l * me.line.value[q]);
            }
            for (int k = L.first[j]; k >= 0;) {                 // u(k, j) times column k of L
                const int after = L.next[k], to = of_column[k + 1];
                const double u = me.line.value[L.at[k]];
                int q = C.at[k];
                if (q < to && me.column.row[q] == j) q++;
                for (; q < to; q++) C.add(me.column.row[q], -u * me.column.value[q]);
                L.link(me.line, k, L.at[k] + 1, of_line[k + 1]);
                k = after;
            }
            for (int k = C.first[j]; k >= 0;) { const int after = C.next[k]; C.link(me.column, k, C.at[k] + 1, of_column[k + 1]); k = after; }
            return diagonal;
        };
        const auto from_branches = [&](int place) {
            double diagonal = 0;
            for (int c : of.child) if (c >= 0) {
                const Piece& p = piece[c];
                diagonal += p.owed_diagonal[place];
                for (int q = p.column.owed_start[place]; q < p.column.owed_start[place + 1]; q++) C.add(p.column.owed_row[q], p.column.owed[q]);
                for (int q = p.line.owed_start[place]; q < p.line.owed_start[place + 1]; q++) L.add(p.line.owed_row[q], p.line.owed[q]);
            }
            return diagonal;
        };
        for (int j = lo; j < hi; j++) {
            C.begin(); L.begin();
            double pivot = 0;
            for (int q = rows.start[j]; q < rows.start[j + 1]; q++) {
                const int i = rows.column[q];
                if (i == j) pivot += values[q];
                else if (i > j && (i < hi || parts.above(parts.node_of[i], v))) { L.add(i, values[q]); C.add(i, values[mirror[q]]); }
            }
            pivot += from_branches(j - lo);
            pivot += pulled(j);
            const double size = std::fabs(pivot), least = cut * size;
            double largest = size;
            // What is small goes first: the rest is sorted.
            const auto thin = [&](Work& w) { int m = 0; for (int t = 0; t < w.count; t++) { const int i = w.touched[t]; const double a = std::fabs(w.dense[i]); w.touched[m] = i; m += a >= least && a > 0; } std::sort(w.touched.begin(), w.touched.begin() + m); return m; };
            for (int t = 0; t < L.count; t++) largest = std::max(largest, std::fabs(L.dense[L.touched[t]]));
            if (!std::isfinite(largest) || !(size > 1e-3 * largest)) { me.good = false; return; }     // ngspice's own bound
            const double over = 1 / pivot;
            inverse[j] = float(over);
            const int down = thin(C), beside = thin(L), from_c = me.column.row.size(), from_l = me.line.row.size();
            me.column.row.resize(from_c + down); me.column.value.resize(from_c + down);
            me.line.row.resize(from_l + beside); me.line.value.resize(from_l + beside); me.scaled.resize(from_l + beside);
            for (int t = 0; t < down; t++) { const int i = C.touched[t]; me.column.row[from_c + t] = i; me.column.value[from_c + t] = float(C.dense[i] * over); }
            for (int t = 0; t < beside; t++) { const int i = L.touched[t]; me.line.row[from_l + t] = i; me.line.value[from_l + t] = float(L.dense[i]); me.scaled[from_l + t] = float(L.dense[i] * over); }
            me.column.start.push_back(from_c + down); me.line.start.push_back(from_l + beside);
            C.link(me.column, j, from_c, from_c + down);
            L.link(me.line, j, from_l, from_l + beside);
        }
        int place = hi - lo;
        for (int up = of.parent; up >= 0; up = parts.node[up].parent) for (int j = parts.node[up].from; j < parts.node[up].to; j++, place++) {
            C.begin(); L.begin();
            double diagonal = from_branches(place);
            diagonal += pulled(j);
            me.owed_diagonal.push_back(diagonal);
            for (auto [s, w] : {std::pair<Side*, Work*>{&me.column, &C}, {&me.line, &L}}) {
                for (int t = 0; t < w->count; t++) { s->owed_row.push_back(w->touched[t]); s->owed.push_back(w->dense[w->touched[t]]); }
                s->owed_start.push_back(s->owed_row.size());
            }
        }
    }
    void slices(const Parts& parts, const Shares::Set& set, int to_set, Sliced& to) const {
        slice_set(parts, set, to_set, to, [&](int v) { const Side& c = piece[v].column; return Triangle{c.start.data(), c.row.data(), c.value.data()}; },
            [&](int v) { const Piece& p = piece[v]; return Triangle{p.line.start.data(), p.line.row.data(), p.scaled.data()}; }, inverse);
    }
};

struct HeldLinear {
    Team& team;
    const Parts& parts;
    const Shares& shares;                   // units and shared nodes
    Rows rows;                              // the exact matrix, in the order the held factor eliminates in
    int n = 0;
    double cut = 1e-3, share = 1e-5, same_a = 1.1;
    static const int most = 100;
    double loose = 0;                       // the stop, in Newton's tests, of a solve whose update shows it cannot be the step's last; 0: `share` alone
    bool reach_each = false;                // the reach of the update read at every direction, as stale.cpp does; else once
    std::function<void(double a, Vec& held, int t)> device_free;    // every thread: fills its own rows of the held matrix
    std::vector<SlicedMatrix> matrix;       // by unit, its rows
    std::vector<Lines<float>> zf, cf;
    Lines<float> rf, scale_f, inverse_scale, test_inverse;
    Ints diagonal;
    struct Kept { double a; Sliced sliced; double mean = 0; int solves = 0; };     // mean: directions a solve at its own length
    std::vector<Kept> shelf;
    PartFactor factor;
    // A new length of step first leans on the nearest factor, if that is within `near` of it, and gets its own once the
    // directions it took beyond that factor's own mean have cost what a factor does, `price` directions.
    double near = 1;                        // 1: a factor of its own at once
    int price = 40;
    struct Length { double a, spent; };
    std::vector<Length> lengths;
    int leaning = -1, on = -1;              // the length that leans, and the factor in use
    // Long steps: where 1% of the rows are further than `whole` of their own diagonal from the device-free matrix, a thinned L U of the
    // matrix itself, one for each factor of two of `a`, until it tires. A solve that has taken `renew` directions, what such a factor
    // costs, or that slows down, makes one of its own matrix and goes on from where it is. The rows are compared, every eighth, only
    // at a length whose last solve took `many` directions. A length where such a factor, its making included, cost no less a solve
    // than the device-free one keeps the latter. All of it is decided from counts, at a meeting.
    double whole = 0;                       // 0: never
    bool by_rows = true, by_pace = true, whole_alone = false;       // leave-outs: the comparison ahead; the slow solve; the team
    int renew = 25, many = 12;
    struct Whole { double a = 0, spent = 0; int solves = 0; bool tired = true; Sliced sliced; };
    std::vector<Whole> wholes;
    struct Seen { double a; int last; Vec free; double mean = 0; int solves = 0; bool never = false; };      // a length: directions of its last solve, its device-free matrix, the mean on that one's factor, and whether that is the cheaper
    std::vector<Seen> seen;
    PartLU full;
    Ints mirror;
    Vec off;
    double now_a = 0;
    int whole_on = -1, at_length = -1;      // the whole one in use, or -1
    bool ask = false, fill_free = false, build = false;
    long whole_factors = 0, whole_solves = 0, renewed = 0, dropped = 0, asked = 0;
    unsigned long long whole_ticks = 0, asked_ticks = 0;
    Vec triangle, part;
    Lines<double> x;
    Vec held;
    struct alignas(64) Sums { double v[2 * most + 2]; };
    std::vector<Sums> sums;                 // by part
    std::vector<double> y;                  // the combination of the directions so far
    float shrunk[most];
    // What the sums of a direction tell everybody, side by side: its part along each direction before, and the residual's.
    struct Told { double step, rest; };
    Lines<Told> told;
    alignas(64) double reach = 1, largest = 0, length = 0, along = 0;   // read by all after each meeting: a line of their own
    enum { go_on, good_end, bad_end, renewing } state = go_on;
    int gave_up = 0;                        // directions spent on a factor that this solve gave up
    double at_once = 1;                     // how far the update had come then
    bool precise = false;
    alignas(64) long sweeps = 0, factors = 0, solutions = 0, again = 0;
    unsigned long long ticks[5] = {};       // the first thread's: before the loop, sweeps, products, orthogonalisation, tests and sums
    unsigned long long making[4] = {};      // of a factor: the held matrix, the nodes with their slices, the rest
    int used = 0;
    bool converged = false;

    HeldLinear(Team& t, const Parts& p, const Shares& s) : team(t), parts(p), shares(s) {}
    // The units of thread t (one, but in a trace), the parts of each, and the rows they keep.
    int first_unit(int t) const { return Team::cut(shares.units, t, team.size); }
    template <class F> void mine(int t, F&& f) const { for (int u = first_unit(t); u < first_unit(t + 1); u++) if (team.trace.on) team.trace.part(u, [&] { f(u); }); else f(u); }
    template <class F> void rows_of(int u, F&& f) const { for (const Span& s : shares.spans[u]) f(s.from, s.to); }
    template <class F> void my_rows(int t, F&& f) const { mine(t, [&](int u) { rows_of(u, f); }); }
    template <class F> void parts_of(int u, F&& f) const { for (int p = shares.set[u].lo; p < shares.set[u].hi; p++) f(p); }

    // f(set) for every set of thread t, each after the sets under it (`rising`) or after those over it.
    struct alignas(64) Done { std::atomic<int> at{0}; };
    mutable std::vector<Done> done;
    struct alignas(64) Turn { int at = 0; };
    mutable std::vector<Turn> turn;
    template <class F> void walk(int t, bool rising, F&& f) const {
        const int now = ++turn[t].at, sets = shares.set.size(), from = first_unit(t), to = first_unit(t + 1);
        const auto one = [&](int s) {
            const Shares::Set& set = shares.set[s];
            if (team.size > 1) for (int o : rising ? set.branches : set.over) while (done[o].at.load(std::memory_order_acquire) < now) __builtin_ia32_pause();
            if (team.trace.on) team.trace.parts(shares.unit_of(set.lo), shares.unit_of(set.hi - 1) + 1, [&] { f(s); }); else f(s);
            done[s].at.store(now, std::memory_order_release);
        };
        const auto ours = [&](int s) { return shares.set[s].owner >= from && shares.set[s].owner < to; };
        if (rising) { for (int s = from; s < to; s++) one(s); for (int s = shares.units; s < sets; s++) if (ours(s)) one(s); }
        else { for (int s = sets; s-- > shares.units;) if (ours(s)) one(s); for (int s = from; s < to; s++) one(s); }
    }

    // `nothing`: where the caller's values hold a zero.
    void analyse(const Rows& pattern, int nothing) {
        rows = pattern; n = rows.n;
        x.assign(n, 0); held.assign(rows.column.size(), 0);
        diagonal.resize(n);
        for (int i = 0; i < n; i++) diagonal[i] = std::lower_bound(rows.column.begin() + rows.start[i], rows.column.begin() + rows.start[i + 1], i) - rows.column.begin();
        triangle.resize(most * most); part.resize(most); y.resize(most);
        sums.resize(parts.count);
        done = std::vector<Done>(shares.set.size()); turn.assign(team.size, {});
        for (auto* v : {&rf, &scale_f, &inverse_scale, &test_inverse}) v->assign(n + 1, 0);
        matrix.resize(shares.units);
        for (int u = 0; u < shares.units; u++) { Ints which; rows_of(u, [&](int lo, int hi) { for (int i = lo; i < hi; i++) which.push_back(i); }); matrix[u].build(rows, which, nothing); }
        zf.resize(most); cf.resize(most); told.resize(most);
        room(0);
        shelf.reserve(41);
        if (whole > 0) {
            mirror.resize(rows.column.size());
            for (int i = 0; i < n; i++) for (int q = rows.start[i]; q < rows.start[i + 1]; q++) mirror[q] = std::lower_bound(rows.column.begin() + rows.start[rows.column[q]], rows.column.begin() + rows.start[rows.column[q] + 1], i) - rows.column.begin();
            off.assign((n + 7) / 8, 0);
        }
    }
    void room(int k) { if (k < most && zf[k].empty()) { zf[k].assign(n + 1, 0); cf[k].assign(n + 1, 0); } }

    // One thread: which factor serves steps of coefficient `a`. False: one has to be made.
    bool pick(double a) {
        const Kept* best = nullptr;
        double off = std::log(std::max(same_a, near));
        for (const Kept& k : shelf) if (std::fabs(std::log(a / k.a)) <= off) { off = std::fabs(std::log(a / k.a)); best = &k; }
        leaning = -1;
        on = best ? best - shelf.data() : -1;
        if (best && off <= std::log(same_a)) return true;
        if (best && best->solves) {
            for (size_t k = 0; k < lengths.size(); k++) if (std::fabs(std::log(a / lengths[k].a)) <= std::log(same_a)) leaning = k;
            if (leaning < 0) { leaning = lengths.size(); lengths.push_back({a, 0}); }
            if (lengths[leaning].spent < price) return true;
            leaning = -1;
        }
        return false;
    }
    // Every thread: the factor for `a`; `on` is -1 afterwards if a pivot failed.
    void make(double a, int t) {
        unsigned long long at_ = __rdtsc();
        const auto lap = [&](int k_) { if (t) return; const unsigned long long now = __rdtsc(); making[k_] += now - at_; at_ = now; };
        device_free(a, held, t);
        team.alone(t, 0, [&] {
            if (shelf.size() == 40) shelf.erase(shelf.begin());
            shelf.push_back({a, {}, 0, 0});
            Sliced& s = shelf.back().sliced;
            s.n = n; s.down.assign(shares.set.size(), {}); s.up.assign(shares.set.size(), {}); s.inverse.assign(n, 0);
            factor.begin(parts);
        });
        lap(0);
        Sliced& s = shelf.back().sliced;
        walk(t, true, [&](int i) {
            for (int v : shares.set[i].nodes) factor.make(parts, rows, held.data(), cut, v);
            if (factor.piece[shares.set[i].nodes.back()].good) factor.slices(parts, shares.set[i], i, s);
        });
        lap(1);
        team.alone(t, 0, [&] {
            if (factor.piece.back().good) { factors++; on = shelf.size() - 1; }
            else { shelf.pop_back(); on = -1; }
        });
        lap(2);
    }

    // Every thread, before `pick`: does a factor of the matrix itself serve this solve? Afterwards `whole_on` is its place, or -1.
    void prepare(double a, const double* values, int t) {
        team.alone(t, 0, [&] {
            now_a = a; whole_on = at_length = -1; build = false;
            for (size_t k = 0; k < seen.size(); k++) if (std::fabs(std::log(a / seen[k].a)) <= std::log(same_a)) at_length = k;
            if (at_length < 0) { at_length = seen.size(); seen.push_back({a, 0, {}}); }
            if (!by_rows) {
                ask = false;
                if (shelf.empty() || seen[at_length].never) return;
                for (size_t k = 0; k < wholes.size(); k++) if (std::fabs(std::log2(a / wholes[k].a)) <= .5) whole_on = k;
                if (whole_on >= 0) { build = wholes[whole_on].tired; on = 0; leaning = -1; }
                return;
            }
            ask = !shelf.empty() && seen[at_length].last >= many && !seen[at_length].never;
            fill_free = ask && seen[at_length].free.empty();
            if (fill_free) seen[at_length].free.assign(rows.column.size(), 0);
        });
        if (!by_rows && build) make_whole(values, t);
        if (!ask) return;
        const unsigned long long from = __rdtsc();
        if (fill_free) { device_free(seen[at_length].a, seen[at_length].free, t); team.wait(t); }
        const Vec& free = seen[at_length].free;
        my_rows(t, [&](int lo, int hi) {
            for (int i = (lo + 7) / 8 * 8; i < hi; i += 8) {
                double apart = 0;
                for (int q = rows.start[i]; q < rows.start[i + 1]; q++) apart += std::fabs(values[q] - free[q]);
                off[i / 8] = apart / std::fabs(free[diagonal[i]]);
            }
        });
        team.alone(t, 0, [&] {
            const size_t at = (size_t)(.99 * off.size());
            std::nth_element(off.begin(), off.begin() + at, off.end());
            asked++; asked_ticks += __rdtsc() - from;
            if (!(off[at] > whole)) return;
            place_whole();
            build = wholes[whole_on].tired;
            on = 0; leaning = -1;                           // what a failure would fall back on
        });
        if (build) make_whole(values, t);
    }
    void place_whole() {
        whole_on = -1;
        for (size_t k = 0; k < wholes.size(); k++) if (std::fabs(std::log2(now_a / wholes[k].a)) <= .5) whole_on = k;
        if (whole_on < 0) { whole_on = wholes.size(); wholes.emplace_back(); wholes.back().a = now_a; }
    }
    // Every thread: a thinned L U of `values` at `whole_on`, which is -1 afterwards if a pivot was small.
    void make_whole(const double* values, int t) {
        const unsigned long long from = __rdtsc();
        team.alone(t, 0, [&] {
            Sliced& s = wholes[whole_on].sliced;
            s.n = n; s.down.assign(shares.set.size(), {}); s.up.assign(shares.set.size(), {}); s.inverse.assign(n, 0);
            full.begin(parts);
        });
        Sliced& s = wholes[whole_on].sliced;
        const auto one = [&](int i) {
            for (int v : shares.set[i].nodes) full.make(parts, rows, mirror, values, cut, v);
            if (full.piece[shares.set[i].nodes.back()].good) full.slices(parts, shares.set[i], i, s);
        };
        if (whole_alone) team.alone(t, 0, [&] { for (size_t i = 0; i < shares.set.size(); i++) one(i); }); else walk(t, true, one);
        team.alone(t, 0, [&] {
            if (full.piece.back().good) { Whole& w = wholes[whole_on]; w.a = now_a; w.spent = renew; w.solves = 0; w.tired = false; whole_factors++; }
            else { wholes.erase(wholes.begin() + whole_on); whole_on = -1; }
            whole_ticks += __rdtsc() - from;
        });
    }

    void learn() {
        if (at_length >= 0) seen[at_length].last = used + (whole_on >= 0 ? many : 0);       // on a whole one: compare every time
        if (whole_on >= 0) {
            Whole& w = wholes[whole_on];
            w.solves++; w.spent += used;
            if (used * (double)w.solves > w.spent) {
                w.tired = true;
                if (at_length >= 0 && seen[at_length].solves && w.spent >= w.solves * seen[at_length].mean) { seen[at_length].never = true; dropped++; }     // it did not pay
            }
            whole_solves++;
            return;
        }
        if (at_length >= 0) { Seen& l = seen[at_length]; l.solves++; l.mean += (used - l.mean) / l.solves; }
        Kept& k = shelf[on];
        if (leaning >= 0) lengths[leaning].spent += std::max(0., used - k.mean);
        else { k.solves++; k.mean += (used - k.mean) / k.solves; }
    }

    // v a and v b over the runs of rows from .. to, in f32 over at most 1,024 places at a time and in f64 beyond.
    static void dots(const float* v, const float* a, const float* b, const Span* from, const Span* to, double& all, double& other) {
        float t[32] = {}, u[32] = {};
        int held = 0;
        all = other = 0;
        const auto empty = [&] { for (float w : t) all += w; for (float w : u) other += w; std::fill(t, t + 32, 0.f); std::fill(u, u + 32, 0.f); held = 0; };
        for (; from < to; from++) for (int i = from->from; i < from->to;) {
            const int end = std::min(from->to, i + 1024 - held);
            held += end - i;
            for (; i + 32 <= end; i += 32) for (int k = 0; k < 32; k++) { t[k] += v[i + k] * a[i + k]; u[k] += v[i + k] * b[i + k]; }
            for (int k = 0; i < end; i++, k++) { t[k] += v[i] * a[i]; u[k] += v[i] * b[i]; }
            if (held == 1024) empty();
        }
        empty();
    }

    void sweep(const Sliced& f, float* z, int t) {
        const float *r = rf.data(), *back = inverse_scale.data(), *by = f.inverse.data();
        const auto down = [&](int s) { for (const Span& w : shares.set[s].rows) for (int i = w.from; i < w.to; i++) z[i] = r[i] * back[i]; f.down[s].run(z); };
        const auto up = [&](int s) { for (const Span& w : shares.set[s].rows) for (int i = w.from; i < w.to; i++) z[i] *= by[i]; f.up[s].run(z); };
        if (whole_alone && whole_on >= 0) { team.wait(t); team.alone(t, 0, [&] { const int m = shares.set.size(); for (int s = 0; s < m; s++) down(s); for (int s = m; s-- > 0;) up(s); }); }
        else { walk(t, true, down); walk(t, false, up); }
    }

    void combine(int k) {
        std::copy(part.begin(), part.begin() + k, y.begin());
        for (int i = k - 1; i >= 0; i--) { for (int j = i + 1; j < k; j++) y[i] -= triangle[i * most + j] * y[j]; y[i] /= triangle[i * most + i]; }
    }

    // One thread: direction k is made. Its combination is read by the next look at the update's reach.
    void known(int k, double length_, double product) {
        length = length_; along = product / length;
        triangle[k * most + k] = length; part[k] = along;
        if (reach_each || k < 2) combine(k + 1);
    }

    // Every thread. A x = b with `values`; `test` is Newton's tolerance of each unknown. x is in `x` afterwards.
    void solve(const double* values, const double* b, const double* test, int t) {
        const Sliced* by = whole_on >= 0 ? &wholes[whole_on].sliced : &shelf[on].sliced;
        unsigned long long at_ = __rdtsc();
        const auto lap = [&](int k_) { if (t) return; const unsigned long long now = __rdtsc(); ticks[k_] += now - at_; at_ = now; };
        mine(t, [&](int u) {
            matrix[u].fill(values);
            float most_ = 0;
            int wild = 0;
            rows_of(u, [&](int lo, int hi) {
                float *scale_ = scale_f.data(), *back_ = inverse_scale.data(), *r_ = rf.data(), *of = test_inverse.data();
                double* x_ = x.data();
                const int* d_ = diagonal.data();
                float high = most_;                             // the loop's own: a captured variable would stay in memory
                int odd = 0;
#pragma omp simd reduction(max : high) reduction(+ : odd)
                for (int i = lo; i < hi; i++) {
                    const double units = std::fabs(values[d_[i]]) * test[i], s = 1 / units;
                    scale_[i] = float(s); back_[i] = float(units);
                    r_[i] = float(b[i] * s);
                    of[i] = float(1 / test[i]);
                    high = std::max(high, std::fabs(r_[i]));
                    odd += !(std::fabs(r_[i]) < 1e38f);
                    x_[i] = 0;
                }
                most_ = high; wild += odd;
            });
            sums[u].v[0] = wild ? 1e300 : most_;
        });
        // The first sweep reads the residual of rows that this thread keeps, or of a shared node, for whose branches it waits: no
        // meeting here.
        int k = 0;
        for (;; k++) {
            float *z_ = zf[k].data(), *c_ = cf[k].data();
            lap(k ? 3 : 0);
            sweep(*by, z_, t);
            lap(1);
            const bool look = k > 0 && (reach_each || k <= 2);
            mine(t, [&](int unit) {
                float most_ = 1, worst_ = 0;
                int wild = 0;
                rows_of(unit, [&](int lo, int hi) {
                    float reached = most_, high = worst_;
                    int odd = 0;
                    if (look) for (int at = lo; at < hi; at += 64) {
                        const int here = std::min(64, hi - at);
                        float u_[64] = {};
                        for (int j = 0; j < k; j++) { const float f = float(y[j]), *v = &zf[j][at]; for (int i = 0; i < here; i++) u_[i] += f * v[i]; }
                        const float* of = &test_inverse[at];
#pragma omp simd reduction(max : reached)
                        for (int i = 0; i < here; i++) reached = std::max(reached, std::fabs(u_[i]) * of[i]);
                    }
                    const float* of = test_inverse.data();
                    const float* now = z_;
#pragma omp simd reduction(max : high) reduction(+ : odd)
                    for (int i = lo; i < hi; i++) { const float d = std::fabs(now[i]) * of[i]; high = std::max(high, d); odd += !(d < 1e30f); }
                    most_ = reached; worst_ = high; wild += odd;
                });
                sums[unit].v[1] = most_; sums[unit].v[2] = wild ? 1e300 : worst_;
            });
            team.alone(t, 0, [&] {
                if (k == 0 && !gave_up) { reach = 1; converged = false; largest = 0; for (int u = 0; u < shares.units; u++) largest = std::max(largest, sums[u].v[0]); }
                double far = 1, worst = 0;
                for (int u = 0; u < shares.units; u++) { far = std::max(far, sums[u].v[1]); worst = std::max(worst, sums[u].v[2]); }
                if (look) reach = std::max(at_once, far);
                state = go_on;
                if (largest == 0 || worst <= std::max(share * reach, reach > 3 ? loose : 0.)) state = good_end;
                else {
                    shrunk[k] = float(std::min(worst, 1e38));
                    const bool slow = k >= 12 && shrunk[k] > .5f * shrunk[k - 6];        // rounding is what is left, or the factor does not fit
                    if (largest >= 1e300 || worst > 1e30 || k + 1 == most) state = bad_end;
                    else if (whole > 0 && !gave_up && ((slow && by_pace) || k == renew)) state = renewing;
                    else if (slow && (by_pace || k > renew || gave_up || whole <= 0)) state = bad_end;
                }
                room(k + 1);
            });
            lap(4);
            if (state == renewing) {
                // What is found stays; the rest is solved on a factor of this very matrix.
                team.alone(t, 0, [&] { combine(k); });
                my_rows(t, [&](int lo, int hi) { double* x_ = x.data(); for (int j = 0; j < k; j++) { const double f = y[j]; const float* v = zf[j].data(); for (int i = lo; i < hi; i++) x_[i] += f * v[i]; } });
                team.alone(t, 0, [&] { gave_up = k + 1; at_once = reach; if (at_length >= 0) { Seen& l = seen[at_length]; l.solves++; l.mean += (std::max(gave_up, renew) - l.mean) / l.solves; } place_whole(); renewed++; });
                make_whole(values, t);
                if (whole_on < 0) { k = 0; team.alone(t, 0, [&] { state = bad_end; }); break; }
                by = &wholes[whole_on].sliced;
                lap(0);
                k = -1;
                continue;
            }
            if (state != go_on) break;
            mine(t, [&](int u) {
                matrix[u].multiply(z_, scale_f.data(), c_);
                parts_of(u, [&](int p) {
                    double own[2 * most + 2];
                    const Span *from = parts.spans[p].data(), *to = from + parts.spans[p].size();
                    for (int j = 0; j < k; j++) dots(cf[j].data(), c_, rf.data(), from, to, own[j], own[k + 2 + j]);
                    dots(c_, c_, rf.data(), from, to, own[k], own[k + 1]);
                    std::copy(own, own + 2 * k + 2, sums[p].v);
                });
            });
            lap(2);
            // What is left of the direction once the ones before are taken out, and its part of the residual, from the same
            // sums; measured again where most of it goes. What rounding left of the residual along the directions before
            // is taken out too: nothing would remove it later, and the last directions of a solve are about no more than that.
            team.alone(t, 0, [&] {
                double all[2 * most + 2] = {};
                for (int j = 0; j < 2 * k + 2; j++) { for (const Sums& s : sums) all[j] += s.v[j]; }
                const double whole = all[k];
                double rest = whole, product = all[k + 1];
                for (int j = 0; j < k; j++) { triangle[j * most + k] = all[j]; rest -= all[j] * all[j]; product -= all[j] * all[k + 2 + j]; told[j] = {all[j], all[k + 2 + j]}; part[j] += told[j].rest; }
                precise = !(rest > 1e-3 * whole);
                if (!precise) known(k, std::sqrt(rest), product);
            });
            const auto take = [&](int lo, int hi) {
                const float turn = float(1 / length), step = float(along);
                float *r_ = rf.data(), *c_ = cf[k].data();
                for (int at = lo; at < hi; at += 1024) {
                    const int to = std::min(hi, at + 1024);
                    for (int j = 0; j < k; j++) { const float f = float(told[j].step), g = float(told[j].rest), *v = cf[j].data(); for (int i = at; i < to; i++) { c_[i] -= f * v[i]; r_[i] -= g * v[i]; } }
                    if (!precise) for (int i = at; i < to; i++) { c_[i] *= turn; r_[i] -= step * c_[i]; }
                }
            };
            my_rows(t, take);
            if (precise) {
                mine(t, [&](int u) { parts_of(u, [&](int p) { const Span* from = parts.spans[p].data(); dots(c_, c_, rf.data(), from, from + parts.spans[p].size(), sums[p].v[0], sums[p].v[1]); }); });
                team.alone(t, 0, [&] { double two[2] = {}; for (const Sums& s : sums) { two[0] += s.v[0]; two[1] += s.v[1]; } known(k, std::sqrt(two[0]), two[1]); });
                my_rows(t, [&](int lo, int hi) { const float turn = float(1 / length), step = float(along); for (int i = lo; i < hi; i++) { c_[i] *= turn; rf[i] -= step * c_[i]; } });
            }
        }
        team.alone(t, 0, [&] { combine(k); });
        const bool good = state == good_end;
        my_rows(t, [&](int lo, int hi) {
            double* x_ = x.data();
            for (int j = 0; j < k; j++) { const double f = y[j]; const float* v = zf[j].data(); for (int i = lo; i < hi; i++) x_[i] += f * v[i]; }
            if (good && largest > 0) { const float* v = zf[k].data(); for (int i = lo; i < hi; i++) x_[i] += v[i]; }
        });
        team.alone(t, 0, [&] {
            converged = good; used = k + (good && largest > 0);
            if (!good && whole_on < 0 && !gave_up) { again++; once_more(*by, values, b, test); }       // else the caller's exact one
            sweeps += used; solutions++;
            if (converged || whole_on >= 0 || !gave_up) learn();
            used += gave_up; sweeps += gave_up;
            gave_up = 0; at_once = 1;
        });
        lap(4);
    }

    // f32 did not do: the same in f64, one thread, every sum twice as long.
    void once_more(const Sliced& f, const double* values, const double* b, const double* test) {
        Vec r(n), scale(n), z(n);
        std::vector<Vec> Z, C;
        Vec coefficient;
        for (int i = 0; i < n; i++) { scale[i] = 1 / (std::fabs(values[diagonal[i]]) * test[i]); r[i] = b[i] * scale[i]; x[i] = 0; }
        const auto times = [&](const Vec& p, const Vec& q) { double all = 0; for (int i = 0; i < n; i++) all += p[i] * q[i]; return all; };
        double size = std::sqrt(times(r, r));
        converged = size == 0;
        for (int k = 0; k < most && !converged && std::isfinite(size); k++) {
            for (int i = 0; i < n; i++) z[i] = r[i] / scale[i];
            for (const Sliced::Side& s : f.down) s.run_one(z.data());       // the units, then the shared nodes, each after its branches
            for (int i = 0; i < n; i++) z[i] *= f.inverse[i];
            for (size_t s = f.up.size(); s-- > 0;) f.up[s].run_one(z.data());
            double worst = 0, far = 1;
            for (int i = 0; i < n; i++) { worst = std::max(worst, std::fabs(z[i]) / test[i]); far = std::max(far, std::fabs(x[i]) / test[i]); }
            used++;
            if (worst <= share * far) { for (int i = 0; i < n; i++) x[i] += z[i]; converged = true; break; }
            Vec c(n);
            for (int i = 0; i < n; i++) { double v = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) v += values[p] * z[rows.column[p]]; c[i] = v * scale[i]; }
            // Both z and c follow the combination, so that x can be kept up as it goes.
            for (size_t j = 0; j < C.size(); j++) { const double h = times(c, C[j]); for (int i = 0; i < n; i++) { c[i] -= h * C[j][i]; z[i] -= h * Z[j][i]; } }
            const double turn = 1 / std::sqrt(times(c, c));
            for (int i = 0; i < n; i++) { c[i] *= turn; z[i] *= turn; }
            const double step = times(c, r);
            if (!std::isfinite(step)) return;
            for (int i = 0; i < n; i++) { r[i] -= step * c[i]; x[i] += step * z[i]; }
            Z.push_back(z); C.push_back(std::move(c));
        }
    }
};
