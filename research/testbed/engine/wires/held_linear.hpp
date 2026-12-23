// The linear part of the timed programs: GCR on the exact matrix behind a held, thinned L D L' in f32 of the device-free one
// (mx-incomplete, with the stop `share` of Newton's test times how far the update reaches). What stale.cpp does, on
// arrays in the factor's own order, for a team of threads that all call `solve` together.
#pragma once
#include "sliced.hpp"
#include "sparse_factor.hpp"
#include "team.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>
#include <numeric>
#include <x86intrin.h>

namespace wires {     // a-wires.cpp's own, beside engine/held_linear.hpp

// L cut by the elimination tree: each thread owns whole subtrees, one does the top (campaign/matrix/split.cpp).
struct SplitFactor {
    int n = 0, threads = 1;
    Ints from, start, row, back;            // thread t's steps are [from[t], from[t + 1]), the top from[threads] .. n
    std::vector<float> value, inverse;

    double limit_used = 0;                  // how the top was chosen: the next factor of the same matrix family takes the same way

    void cut(const SparseFactor& l, int team, double as_before = 0) {
        n = l.n; threads = team;
        if (team == 1) { start = l.start; row = l.row; value = l.value; inverse = l.inverse; from = {0, n, n}; back.resize(n); for (int j = 0; j < n; j++) back[j] = j; return; }
        Ints parent(n, -1);
        std::vector<double> work(n), under(n, 0);
        double all = 0;
        for (int j = 0; j < n; j++) { if (l.start[j] < l.start[j + 1]) parent[j] = l.row[l.start[j]]; work[j] = 2 + l.start[j + 1] - l.start[j]; all += work[j]; }
        for (int j = 0; j < n; j++) { under[j] += work[j]; if (parent[j] >= 0) under[parent[j]] += under[j]; }
        double least = 1e300;
        for (double limit : {-.005, -.01, -.02, -.03, -.05, -.08, -.12, -.18, -.25, 1.0, .7, .5, .35, .25, .17, .12, .08, .05, .03}) {
            if (as_before != 0 && limit != as_before) continue;
            std::vector<char> top(n, 0);
            const double most = limit < 0 ? 1e300 : limit * all / team;
            for (int j = 0; j < n; j++) {
                if (under[j] > most || (limit < 0 && j >= n * (1 + limit))) top[j] = 1;
                if (top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) top[l.row[p]] = 1;
            }
            Ints piece(n);
            for (int j = 0; j < n; j++) piece[j] = j;
            std::function<int(int)> find = [&](int v) { while (piece[v] != v) v = piece[v] = piece[piece[v]]; return v; };
            for (int j = 0; j < n; j++) if (!top[j]) for (int p = l.start[j]; p < l.start[j + 1]; p++) if (!top[l.row[p]]) piece[find(j)] = find(l.row[p]);
            std::vector<double> weight(n, 0), load(team, 0);
            double above = 0;
            for (int j = 0; j < n; j++) (top[j] ? above : weight[find(j)]) += work[j];
            Ints roots, owner(n, -1);
            for (int j = 0; j < n; j++) if (!top[j] && find(j) == j) roots.push_back(j);
            std::stable_sort(roots.begin(), roots.end(), [&](int a, int b) { return weight[a] > weight[b]; });
            for (int r : roots) { const int t = std::min_element(load.begin(), load.end()) - load.begin(); owner[r] = t; load[t] += weight[r]; }
            const double chain = above + *std::max_element(load.begin(), load.end());
            if (chain >= least) continue;
            least = chain;
            limit_used = limit;
            Ints place(n);
            int at = 0;
            from.clear(); back.resize(n);
            for (int t = 0; t <= team; t++) { from.push_back(at); for (int j = 0; j < n; j++) if ((top[j] ? team : owner[find(j)]) == t) place[j] = at++; }
            from.push_back(n);
            for (int j = 0; j < n; j++) back[place[j]] = j;
            start.assign(1, 0); row.clear(); value.clear(); inverse.clear();
            for (int k = 0; k < n; k++) { const int j = back[k]; for (int p = l.start[j]; p < l.start[j + 1]; p++) { row.push_back(place[l.row[p]]); value.push_back(l.value[p]); } start.push_back(row.size()); inverse.push_back(l.inverse[j]); }
        }
    }

    void forward(int first, int last, float* w, float* mine, int top) const {       // mine: what goes to the top, or null
        for (int j = first; j < last; j++) {
            const float x = w[j];
            for (int p = start[j]; p < start[j + 1]; p++) (mine && row[p] >= top ? mine[row[p] - top] : w[row[p]]) -= value[p] * x;
            w[j] = x * inverse[j];
        }
    }
    void forward(int first, int last, float* w) const {
        for (int j = first; j < last; j++) { const float x = w[j]; for (int p = start[j]; p < start[j + 1]; p++) w[row[p]] -= value[p] * x; w[j] = x * inverse[j]; }
    }
    void backward(int first, int last, float* w) const {
        for (int j = last - 1; j >= first; j--) { float x = w[j]; for (int p = start[j]; p < start[j + 1]; p++) x -= value[p] * w[row[p]]; w[j] = x; }
    }
};

struct HeldLinear {
    Team& team;
    Rows rows;                              // the exact matrix, in the order the held factor eliminates in
    int n = 0;
    double cut = 1e-3, share = 1e-5, same_a = 1.1;
    int most = 100;
    double loose = 0;                       // the stop, in Newton's tests, of a solve whose update shows it cannot be the step's last; 0: `share` alone
    bool reach_each = false;                // the reach of the update read at every direction, as stale.cpp does; else once
    std::function<void(double a, Vec& held)> device_free;   // fills the held matrix, in the pattern of `rows`
    // The whole loop in f32 on sliced rows (`plain=1`: in f64, column by column, which is also what a solve falls back on). The stop asks for five digits of the
    // update, which f32 has; the sums are taken in pieces, each piece's in f64.
    bool plain = false;
    SlicedMatrix matrix;
    std::vector<std::vector<float>> zf, cf;
    std::vector<float> rf, scale_f, inverse_scale, test_inverse;
    Ints diagonal;
    double limit = 0;
    Ints slices;                            // of the matrix, each thread's
    Ints windows;                           // rows of each thread in f32: whole windows
    struct Kept { double a; SplitFactor factor; Sliced sliced; double mean = 0; int solves = 0; };     // mean: directions a solve at its own length
    std::vector<Kept> shelf;
    // A new length of step first leans on the nearest factor, if that is within `near` of it, and gets its own once the
    // directions it took beyond that factor's own mean have cost what a factor does, `price` directions.
    double near = 1;                        // 1: a factor of its own at once
    int price = 40;
    struct Length { double a, spent; };
    std::vector<Length> lengths;
    int leaning = -1, on = -1;              // the length that leans, and the factor in use
    // Long steps (mx-whole, one thread): where 1% of the rows are further than `whole` of their own diagonal from the
    // device-free matrix, a thinned L U of the matrix itself, one for each factor of two of `a`, until it tires. A solve that
    // has taken `renew` directions, a factor's price, makes one of its own matrix. The rows are compared, every eighth, only at
    // a length whose last solve took `many` directions.
    double whole = 0;                       // 0: never
    int renew = 25, many = 12;
    struct Whole { double a, spent; int solves; bool tired; Sliced sliced; };
    std::vector<Whole> wholes;
    struct Seen { double a; int last; Vec free; };
    std::vector<Seen> seen;
    int whole_on = -1, at_length = -1;
    long whole_factors = 0, whole_solves = 0, renewed = 0;
    std::vector<Vec> z, c;
    Vec triangle, part, scale, r, x, held;
    std::vector<float> w;
    std::vector<std::vector<float>> owed;
    long sweeps = 0, factors = 0, solutions = 0, again = 0;
    unsigned long long ticks[5] = {};       // single thread: before the loop, sweeps, products, orthogonalisation, tests and sums
    unsigned long long making[4] = {};      // of a factor: the held matrix, L, its cut into threads, its slices
    int used = 0;
    bool converged = false;
    Ints cuts;                              // rows of each thread, by entries

    explicit HeldLinear(Team& t) : team(t), owed(t.size) {}
    void analyse(const Rows& pattern) {
        rows = pattern; n = rows.n;
        scale.resize(n); r.resize(n); x.resize(n); w.resize(n);
        diagonal.resize(n); test_inverse.resize(n + 1);
        for (int i = 0; i < n; i++) diagonal[i] = std::lower_bound(rows.column.begin() + rows.start[i], rows.column.begin() + rows.start[i + 1], i) - rows.column.begin();
        cuts.assign(1, 0);
        for (int t = 1; t < team.size; t++) cuts.push_back(std::lower_bound(rows.start.begin(), rows.start.end(), (long)rows.column.size() * t / team.size) - rows.start.begin());
        cuts.push_back(n);
        triangle.resize(most * most); part.resize(most);
if (!plain) {
            matrix.build(rows);
            rf.assign(n + 1, 0); scale_f.assign(n + 1, 0); inverse_scale.assign(n + 1, 0); w.assign(n + 1, 0);
            // Shares of about the same number of places in the slices, cut between windows.
            const int by = SlicedMatrix::window, count = (n + by - 1) / by;
            windows = slices = {0};
            for (int t = 1, k = 0; t < team.size; t++) {
                const long wanted = (long)matrix.other.size() * t / team.size;
                while (k < count && matrix.start[std::min<size_t>(k * by / SlicedMatrix::S, matrix.start.size() - 1)] < wanted) k++;
                windows.push_back(std::min(n, k * by)); slices.push_back(std::min<int>(matrix.start.size(), k * by / SlicedMatrix::S));
            }
            windows.push_back(n); slices.push_back(matrix.start.size());
        }
    }
    // Called by one thread before the team solves: a factor for steps of coefficient `a`.
    double now_a = 0;
    const Kept* factor_for(double a, const double* values = nullptr) {
        now_a = a;
        whole_on = at_length = -1;
        if (whole > 0 && values && !plain && team.size == 1) {
            for (size_t k = 0; k < seen.size(); k++) if (std::fabs(std::log(a / seen[k].a)) <= std::log(same_a)) at_length = k;
            if (at_length < 0) { at_length = seen.size(); seen.push_back({a, 0, {}}); }
            if (seen[at_length].last >= many && far_from_free(seen[at_length], values)) whole_on = whole_for(a, values, false);
            if (whole_on >= 0 && !shelf.empty()) { on = 0; leaning = -1; return &shelf[0]; }
        }
        const Kept* best = nullptr;
        double off = std::log(std::max(same_a, near));
        for (const Kept& k : shelf) if (std::fabs(std::log(a / k.a)) <= off) { off = std::fabs(std::log(a / k.a)); best = &k; }
        leaning = -1;
        on = best ? best - shelf.data() : -1;
        if (best && off <= std::log(same_a)) return best;
        if (best && best->solves) {
            for (size_t k = 0; k < lengths.size(); k++) if (std::fabs(std::log(a / lengths[k].a)) <= std::log(same_a)) leaning = k;
            if (leaning < 0) { leaning = lengths.size(); lengths.push_back({a, 0}); }
            if (lengths[leaning].spent < price) return best;
            leaning = -1;
        }
        unsigned long long at_ = __rdtsc();
        const auto lap = [&](int k_) { const unsigned long long now = __rdtsc(); making[k_] += now - at_; at_ = now; };
        device_free(a, held);
        lap(0);
        Ints order(n);
        for (int i = 0; i < n; i++) order[i] = i;
        SparseFactor l;
        if (!l.factor(rows, held.data(), order, cut)) return nullptr;
        lap(1);
        if (shelf.size() == 40) shelf.erase(shelf.begin());
        shelf.push_back({a, {}, {}});
        on = shelf.size() - 1;
        SplitFactor& f = shelf.back().factor;
        f.cut(l, team.size, limit);
        limit = f.limit_used;
        lap(2);
        if (!plain) shelf.back().sliced.build(f.from, f.start, f.row, f.value, f.inverse);
        lap(3);
        factors++;
        return &shelf.back();
    }

    void learn() {
        if (at_length >= 0) seen[at_length].last = used + (whole_on >= 0 ? many : 0);       // on a whole one: look again every time
        if (whole_on >= 0) {
            Whole& w = wholes[whole_on];
            w.solves++; w.spent += used;
            if (used * (double)w.solves > w.spent) w.tired = true;
            whole_solves++;
            return;
        }
        Kept& k = shelf[on];
        if (leaning >= 0) lengths[leaning].spent += std::max(0., used - k.mean);
        else { k.solves++; k.mean += (used - k.mean) / k.solves; }
    }

    Vec off;
    bool far_from_free(Seen& s, const double* values) {
        if (s.free.empty()) device_free(s.a, s.free);
        off.clear();
        for (int i = 0; i < n; i += 8) {
            double t = 0;
            for (int p = rows.start[i]; p < rows.start[i + 1]; p++) t += std::fabs(values[p] - s.free[p]);
            off.push_back(t / std::fabs(s.free[diagonal[i]]));
        }
        std::nth_element(off.begin(), off.begin() + (size_t)(.99 * off.size()), off.end());
        return off[(size_t)(.99 * off.size())] > whole;
    }
    // The place of a thinned L U for steps of `a`: the one there, or a new one of `values` if it is tired or `now`. -1: none.
    int whole_for(double a, const double* values, bool now) {
        int place = -1;
        for (size_t k = 0; k < wholes.size(); k++) if (std::fabs(std::log2(a / wholes[k].a)) <= .5) place = k;
        if (place >= 0 && !wholes[place].tired && !now) return place;
        const unsigned long long from = __rdtsc();
        Ints order(n);
        std::iota(order.begin(), order.end(), 0);
        SparseLU lu;
        if (!lu.factor(rows, values, order, cut)) return -1;
        for (int i = 0; i < n; i++) for (int p = lu.upper_start[i]; p < lu.upper_start[i + 1]; p++) lu.upper_value[p] *= lu.inverse[i];
        if (place < 0) { place = wholes.size(); wholes.emplace_back(); }
        Whole& w = wholes[place];
        w.a = a; w.spent = renew; w.solves = 0; w.tired = false;
        w.sliced.n = n; w.sliced.inverse = lu.inverse;
        w.sliced.down.resize(1); w.sliced.up.resize(1);
        w.sliced.down[0].build(n, 0, n, lu.lower_start, lu.lower, lu.lower_value, false);
        w.sliced.up[0].build(n, 0, n, lu.upper_start, lu.upper, lu.upper_value, true);
        whole_factors++;
        whole_ticks += __rdtsc() - from;
        return place;
    }
    unsigned long long whole_ticks = 0;

    static double dot(const double* a, const double* b, int m) {
        double t[16] = {};
        int i = 0;
        for (; i + 16 <= m; i += 16) for (int k = 0; k < 16; k++) t[k] += a[i + k] * b[i + k];
        for (; i < m; i++) t[0] += a[i] * b[i];
        double all = 0;
        for (double v : t) all += v;
        return all;
    }
    static void add(double* y, double f, const double* v, int m) { for (int i = 0; i < m; i++) y[i] += f * v[i]; }

    void sweep(const SplitFactor& f, const double* in, double* out, int t, int lo, int hi) {
        float* v = w.data();
        if (team.size == 1) {
            for (int i = 0; i < n; i++) v[i] = float(in[i] / scale[i]);
            f.forward(0, n, v);
            f.backward(0, n, v);
            for (int i = 0; i < n; i++) out[i] = v[i];
            return;
        }
        const int top = f.from[team.size];
        for (int k = f.from[t]; k < f.from[t + 1]; k++) v[k] = float(in[f.back[k]] / scale[f.back[k]]);
        if (t == 0) for (int k = top; k < n; k++) v[k] = float(in[f.back[k]] / scale[f.back[k]]);
        owed[t].assign(n - top, 0);
        f.forward(f.from[t], f.from[t + 1], v, owed[t].data(), top);
        team.wait(t);
        if (t == 0) {
            for (const auto& o : owed) for (int k = top; k < n; k++) v[k] += o[k - top];
            f.forward(top, n, v);
            f.backward(top, n, v);
        }
        team.wait(t);
        f.backward(f.from[t], f.from[t + 1], v);
        for (int k = f.from[t]; k < f.from[t + 1]; k++) out[f.back[k]] = v[k];
        if (t == 0) for (int k = top; k < n; k++) out[f.back[k]] = v[k];
        team.wait(t);
        (void)lo; (void)hi;
    }

    // Every thread. A x = b with `values`; `test` is Newton's tolerance of each unknown. x is in `x` afterwards.
    void solve(const Kept& kept, const double* values, const double* b, const double* test, int t) {
        if (!plain) {
            solve_single(kept, values, b, test, t);
            if (converged || whole_on >= 0) return;         // a factor of the matrix itself did not do: the caller's exact one
            if (t == 0) again++;            // f32 did not do: once more in f64
            team.wait(t);
        }
        const SplitFactor& f = kept.factor;
        const int lo = cuts[t], hi = cuts[t + 1], m = hi - lo;
        if (t == 0) { converged = false; if (z.empty()) { z.resize(most); c.resize(most); } }
        for (int i = lo; i < hi; i++) {
            double d = 0;
            for (int p = rows.start[i]; p < rows.start[i + 1]; p++) if (rows.column[p] == i) { d = std::fabs(values[p]); break; }
            scale[i] = 1 / (d * test[i]);
            r[i] = b[i] * scale[i];
            x[i] = 0;
        }
        double size = dot(&r[lo], &r[lo], m);
        team.sum(t, &size, 1);
        double reach = 1, column[128], own[128];
        int k = 0;
        if (size > 0) for (; k < most; k++) {
            if (t == 0 && (int)z[k].size() != n) { z[k].resize(n); c[k].resize(n); }
            team.wait(t);
            double *zk = z[k].data(), *ck = c[k].data();
            sweep(f, r.data(), zk, t, lo, hi);
            if (k > 0 && (reach_each || k <= 2)) {           // how far the update reaches, in units of Newton's test
                double y[128];
                std::copy(part.begin(), part.begin() + k, y);
                for (int i = k - 1; i >= 0; i--) { for (int j = i + 1; j < k; j++) y[i] -= triangle[i * most + j] * y[j]; y[i] /= triangle[i * most + i]; }
                double far = 1;
                for (int i = lo; i < hi; i++) { double u = 0; for (int j = 0; j < k; j++) u += y[j] * z[j][i]; far = std::max(far, std::fabs(u) / test[i]); }
                team.most(t, far);
                reach = far;
            }
            double worst = 0;
            for (int i = lo; i < hi; i++) worst = std::max(worst, std::fabs(zk[i]) / test[i]);
            team.most(t, worst);
            if (worst <= share * reach) { if (t == 0) converged = true; for (int i = lo; i < hi; i++) x[i] += zk[i]; break; }
            for (int i = lo; i < hi; i++) { double v = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) v += values[p] * zk[rows.column[p]]; ck[i] = v * scale[i]; }
            std::fill(own, own + k + 1, 0);
            const int piece = 2048;
            for (int at = lo; at < hi; at += piece) { const int here = std::min(piece, hi - at); for (int j = 0; j < k; j++) own[j] += dot(&ck[at], &c[j][at], here); }
            if (k) team.sum(t, own, k);
            for (int at = lo; at < hi; at += piece) { const int here = std::min(piece, hi - at); for (int j = 0; j < k; j++) add(&ck[at], -own[j], &c[j][at], here); }
            for (int j = 0; j < k; j++) column[j] = own[j];
            double both[2] = {dot(&ck[lo], &ck[lo], m), dot(&ck[lo], &r[lo], m)};
            team.sum(t, both, 2);
            const double length = std::sqrt(both[0]), along = both[1] / length;
            if (t == 0) { for (int j = 0; j < k; j++) triangle[j * most + k] = column[j]; triangle[k * most + k] = length; part[k] = along; }
            const double turn = 1 / length;
            for (int i = lo; i < hi; i++) { ck[i] *= turn; r[i] -= along * ck[i]; }
            team.wait(t);
        }
        if (k > 0) {
            double y[128];
            std::copy(part.begin(), part.begin() + k, y);
            for (int i = k - 1; i >= 0; i--) { for (int j = i + 1; j < k; j++) y[i] -= triangle[i * most + j] * y[j]; y[i] /= triangle[i * most + i]; }
            for (int j = 0; j < k; j++) add(&x[lo], y[j], &z[j][lo], m);
        }
        if (t == 0) { if (size == 0) converged = true; used = k + (converged && size > 0); sweeps += used; solutions++; learn(); }
        team.wait(t);
    }

    static double dot(const float* a, const float* b, int m) {
        double all = 0;
        for (int at = 0; at < m; at += 1024) {
            const int to = std::min(m, at + 1024);
            float t[32] = {};
            int i = at;
            for (; i + 32 <= to; i += 32) for (int k = 0; k < 32; k++) t[k] += a[i + k] * b[i + k];
            for (; i < to; i++) t[0] += a[i] * b[i];
            for (float v : t) all += v;
        }
        return all;
    }
    static void add(float* y, float f, const float* v, int m) { for (int i = 0; i < m; i++) y[i] += f * v[i]; }

    void sweep_single(const Kept& kept, float* z_, int t, int lo, int hi) {
        const Sliced& f = whole_on >= 0 ? wholes[whole_on].sliced : kept.sliced;
        const Ints &from = kept.factor.from, &back = kept.factor.back;
        const int top = team.size;
        if (team.size == 1) {
            for (int i = 0; i < n; i++) z_[i] = rf[i] * inverse_scale[i];
            f.down[0].run(z_);
            for (int i = 0; i < n; i++) z_[i] *= f.inverse[i];
            f.up[0].run(z_);
            return;
        }
        float* v = w.data();
        for (int k = from[t]; k < from[t + 1]; k++) v[k] = rf[back[k]] * inverse_scale[back[k]];
        f.down[t].run(v);
        team.wait(t);
        if (t == 0) {
            for (int k = from[top]; k < n; k++) v[k] = rf[back[k]] * inverse_scale[back[k]];
            f.down[top].run(v);
            for (int k = from[top]; k < n; k++) v[k] *= f.inverse[k];
            f.up[top].run(v);
        }
        for (int k = from[t]; k < from[t + 1]; k++) later[k] = v[k] * f.inverse[k];     // the top still reads v
        team.wait(t);
        for (int k = from[t]; k < from[t + 1]; k++) v[k] = later[k];
        f.up[t].run(v);
        for (int k = from[t]; k < from[t + 1]; k++) z_[back[k]] = v[k];
        if (t == 0) for (int k = from[top]; k < n; k++) z_[back[k]] = v[k];
        team.wait(t);
        (void)lo; (void)hi;
    }
    std::vector<float> later;

    void solve_single(const Kept& kept, const double* values, const double* b, const double* test, int t) {
        const int lo = windows[t], hi = windows[t + 1], first = slices[t], last = slices[t + 1];
        unsigned long long at_ = __rdtsc();
        const auto lap = [&](int k_) { if (t) return; const unsigned long long now = __rdtsc(); ticks[k_] += now - at_; at_ = now; };
        if (t == 0) { converged = false; if (zf.empty()) { zf.resize(most); cf.resize(most); } if (team.size > 1) later.resize(n + 1); }
        matrix.fill(values, first, last);
        double largest = 0;
        {
            float *scale_ = scale_f.data(), *back_ = inverse_scale.data(), *r_ = rf.data(), *of = test_inverse.data(), most_ = 0;
            double* x_ = x.data();
            const int* d_ = diagonal.data();
            int wild = 0;
#pragma omp simd reduction(max : most_) reduction(+ : wild)
            for (int i = lo; i < hi; i++) {
                const double units = std::fabs(values[d_[i]]) * test[i], s = 1 / units;
                scale_[i] = float(s); back_[i] = float(units);
                r_[i] = float(b[i] * s);
                of[i] = float(1 / test[i]);
                most_ = std::max(most_, std::fabs(r_[i]));
                wild += !(std::fabs(r_[i]) < 1e38f);
                x_[i] = 0;
            }
            largest = wild ? 1e300 * 1e300 : most_;
        }
        team.most(t, largest);
        int k = 0;
        double reach = 1, y[128];
        const auto combine = [&] {
            std::copy(part.begin(), part.begin() + k, y);
            for (int i = k - 1; i >= 0; i--) { for (int j = i + 1; j < k; j++) y[i] -= triangle[i * most + j] * y[j]; y[i] /= triangle[i * most + i]; }
        };
        float shrunk[128];
        int gave_up = 0;
        bool slow = false;
        double at_once = 1;                                     // how far the update had come when a factor was given up
        bool good = largest == 0;
        lap(0);
        if (largest > 0 && std::isfinite(largest)) for (; k < most; k++) {
            if (t == 0 && (int)zf[k].size() != n + 1) { zf[k].assign(n + 1, 0); cf[k].assign(n + 1, 0); }
            team.wait(t);
            if ((k == renew || slow) && !gave_up && whole > 0 && team.size == 1) {
                slow = false;
                gave_up = k;                                    // what is found stays, the rest is solved on the matrix's own factor
                const int own = whole_for(now_a, values, true);
                if (own >= 0) {
                    combine();
                    for (int j = 0; j < k; j++) { const double f = y[j]; const float* v = zf[j].data(); for (int i = lo; i < hi; i++) x[i] += f * v[i]; }
                    whole_on = own;
                    renewed++;
                    k = 0;
                    at_once = reach;
                }
            }
            float *z_ = zf[k].data(), *c_ = cf[k].data();
            sweep_single(kept, z_, t, lo, hi);
            lap(1);
            double far[2] = {1, 0};                             // the update's reach and the next correction, in Newton's tests
            const bool look = k > 0 && (reach_each || k <= 2);
            if (look) {
                combine();
                float u_[64], most_ = 1;
                for (int at = lo; at < hi; at += 64) {
                    const int here = std::min(64, hi - at);
                    for (int i = 0; i < here; i++) u_[i] = 0;
                    for (int j = 0; j < k; j++) { const float f = float(y[j]), *v = &zf[j][at]; for (int i = 0; i < here; i++) u_[i] += f * v[i]; }
                    const float* of = &test_inverse[at];
#pragma omp simd reduction(max : most_)
                    for (int i = 0; i < here; i++) most_ = std::max(most_, std::fabs(u_[i]) * of[i]);
                }
                far[0] = most_;
            }
            float worst_ = 0;
            int wild = 0;
            const float* of = test_inverse.data();
#pragma omp simd reduction(max : worst_) reduction(+ : wild)
            for (int i = lo; i < hi; i++) { const float d = std::fabs(z_[i]) * of[i]; worst_ = std::max(worst_, d); wild += !(d < 1e30f); }
            far[1] = wild ? 1e300 : worst_;
            team.most_of(t, far, 2);
            if (look) reach = std::max(at_once, far[0]);
            lap(4);
            if (far[1] <= std::max(share * reach, reach > 3 ? loose : 0.)) { good = true; break; }
            shrunk[k] = float(std::min(far[1], 1e38));
            if (far[1] > 1e30) break;
            if (k >= 12 && shrunk[k] > .5f * shrunk[k - 6]) {   // rounding is what is left, or the factor no longer fits
                if (whole <= 0 || gave_up || team.size > 1) break;
                slow = true;
            }
            matrix.multiply(z_, scale_f.data(), c_, first, last);
            lap(2);
            double own[128] = {};
            const int piece = 4096;
            for (int at = lo; at < hi; at += piece) { const int here = std::min(piece, hi - at); for (int j = 0; j < k; j++) own[j] += dot(&c_[at], &cf[j][at], here); }
            if (k) team.sum(t, own, k);
            for (int at = lo; at < hi; at += piece) { const int here = std::min(piece, hi - at); for (int j = 0; j < k; j++) add(&c_[at], -float(own[j]), &cf[j][at], here); }
            double both[2] = {dot(&c_[lo], &c_[lo], hi - lo), dot(&c_[lo], &rf[lo], hi - lo)};
            team.sum(t, both, 2);
            const double length = std::sqrt(both[0]), along = both[1] / length;
            if (t == 0) { for (int j = 0; j < k; j++) triangle[j * most + k] = own[j]; triangle[k * most + k] = length; part[k] = along; }
            const float turn = float(1 / length), step = float(along);
            for (int i = lo; i < hi; i++) { c_[i] *= turn; rf[i] -= step * c_[i]; }
            team.wait(t);
            lap(3);
        }
        combine();
        for (int j = 0; j < k; j++) { const double f = y[j]; const float* v = zf[j].data(); for (int i = lo; i < hi; i++) x[i] += f * v[i]; }
        if (good && largest > 0) for (int i = lo; i < hi; i++) x[i] += zf[k][i];
        if (t == 0) { converged = good; used = k + (good && largest > 0); sweeps += used; solutions++; learn(); if (gave_up && whole_on >= 0) { sweeps += gave_up; used += gave_up; } }
        team.wait(t);
        lap(4);
    }
};

} // namespace wires
