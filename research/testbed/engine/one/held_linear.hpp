// engine/held_linear.hpp for the program a-one, with two additions, both off at 0 and both for one thread: a stop (`eta`) for a solve whose
// round ngspice's test refuses as it stands, and exact patches after each sweep (patches.hpp).
//
// The linear part of the timed programs: GCR on the exact matrix behind a held, thinned L D L' of the device-free one
// (mx-incomplete, with the stop `share` of Newton's test times how far the update reaches), in f32 on sliced rows, cut into parts
// (parts.hpp). Every thread calls `make` and `solve` together. The threads meet three times a direction: around the
// top of the sweeps, over the correction's size, and over the sums of the orthogonalisation. The sums are made part by part,
// each part's in f64, so that the bits do not depend on the number of threads.
#pragma once
#include "../parts.hpp"
#include "../sliced.hpp"
#include "../team.hpp"
#include "patches.hpp"
#include <cmath>
#include <cstring>
#include <x86intrin.h>

// The thinned L D L' by parts: a part's columns take updates from its own alone, and what they owe the top is added up part by part.
// Left-looking, as SparseFactor. `values` holds the entries of `rows`.
namespace one {                         // the linker would take one of two structs of the same name for both
struct PartFactor {
    struct Piece { Ints start, row; std::vector<float> value; Ints owed_start, owed_row; Vec owed, owed_diagonal; };   // columns from[p] ..; to the top, column by column
    std::vector<Piece> piece;               // the top's columns last
    std::vector<float> inverse;
    bool good[65];
    void begin(const Parts& parts) { piece.resize(parts.count + 1); inverse.resize(parts.n); }
    void part(const Parts& parts, const Rows& rows, const double* values, double cut, int p) {
        const bool last = p == parts.count;
        const int lo = parts.from[p], hi = parts.from[p + 1], top = parts.top(), n = parts.n;
        Piece& me = piece[p];
        me.start.assign(1, 0); me.row.clear(); me.value.clear();
        me.owed_start.assign(1, 0); me.owed_row.clear(); me.owed.clear(); me.owed_diagonal.assign(last ? 0 : n - top, 0);
        good[p] = true;
        static thread_local Ints first, next, at, touched, mark;
        static thread_local Vec dense, pivot;
        first.assign(n, -1); next.assign(n, -1); at.assign(n, 0); mark.assign(n, -1); dense.assign(n, 0); pivot.assign(n, 0);
        auto add = [&](int j, int i, double v) { if (mark[i] != j) { mark[i] = j; dense[i] = 0; touched.push_back(i); } dense[i] += v; };
        auto pulled = [&](int j) {                              // the updates from this part's own columns to column j
            double diagonal = 0;
            for (int k = first[j]; k >= 0;) {
                const int after = next[k], from = at[k], end = me.start[k - lo + 1];
                const double scaled = me.value[from] * pivot[k];
                diagonal -= scaled * me.value[from];
                for (int q = from + 1; q < end; q++) add(j, me.row[q], -scaled * me.value[q]);
                if (from + 1 < end) { const int to = me.row[from + 1]; at[k] = from + 1; next[k] = first[to]; first[to] = k; }
                k = after;
            }
            return diagonal;
        };
        for (int j = lo; j < hi; j++) {
            touched.clear();
            double diagonal = 0;
            for (int q = rows.start[j]; q < rows.start[j + 1]; q++) {
                const int i = rows.column[q];
                if (i == j) diagonal += values[q];
                else if (i > j && (i < hi || i >= top)) add(j, i, values[q]);
            }
            if (last) for (int o = 0; o < p; o++) {
                const Piece& from = piece[o];
                diagonal += from.owed_diagonal[j - top];
                for (int q = from.owed_start[j - top]; q < from.owed_start[j - top + 1]; q++) add(j, from.owed_row[q], from.owed[q]);
            }
            diagonal += pulled(j);
            if (!(diagonal > 0) || !std::isfinite(diagonal)) { good[p] = false; return; }
            pivot[j] = diagonal;
            inverse[j] = float(1 / diagonal);
            std::sort(touched.begin(), touched.end());
            const size_t begun = me.row.size();
            for (int i : touched) { const double l = dense[i] / diagonal; if (std::fabs(l) >= cut && l != 0) { me.row.push_back(i); me.value.push_back(float(l)); } }
            me.start.push_back(me.row.size());
            if (begun < me.row.size()) { at[j] = begun; next[j] = first[me.row[begun]]; first[me.row[begun]] = j; }
        }
        if (last) return;
        for (int j = top; j < n; j++) {
            touched.clear();
            me.owed_diagonal[j - top] = pulled(j);
            for (int i : touched) { me.owed_row.push_back(i); me.owed.push_back(dense[i]); }
            me.owed_start.push_back(me.owed_row.size());
        }
    }
    // The part's two sweeps in slices; the top's rows read every part's columns, so it comes after them.
    void slices(const Parts& parts, int p, Sliced& to) const {
        const int lo = parts.from[p], hi = parts.from[p + 1], m = hi - lo;
        static thread_local Ints by_row, index, next;
        static thread_local std::vector<float> values;
        by_row.assign(m + 1, 0);
        const int first = p == parts.count ? 0 : p;
        for (int o = first; o <= p; o++) for (int r : piece[o].row) if (r >= lo && r < hi) by_row[r - lo + 1]++;
        for (int r = 0; r < m; r++) by_row[r + 1] += by_row[r];
        index.resize(by_row[m]); values.resize(by_row[m]);
        next.assign(by_row.begin(), by_row.end() - 1);
        for (int o = first; o <= p; o++) {
            const Piece& of = piece[o];
            for (int j = 0; j + 1 < (int)of.start.size(); j++) for (int q = of.start[j]; q < of.start[j + 1]; q++) if (of.row[q] >= lo && of.row[q] < hi) { const int to_ = next[of.row[q] - lo]++; index[to_] = parts.from[o] + j; values[to_] = of.value[q]; }
        }
        const Piece& me = piece[p];
        to.down[p].build(parts.n, lo, hi, by_row.data() - lo, index.data(), values.data(), false);
        to.up[p].build(parts.n, lo, hi, me.start.data() - lo, me.row.data(), me.value.data(), true);
        std::copy(inverse.begin() + lo, inverse.begin() + hi, to.inverse.begin() + lo);
    }
};

struct HeldLinear {
    Team& team;
    const Parts& parts;
    Rows rows;                              // the exact matrix, in the order the held factor eliminates in
    int n = 0;
    double cut = 1e-3, share = 1e-5, same_a = 1.1;
    static const int most = 100;
    double loose = 0;                       // the stop, in Newton's tests, of a solve whose update shows it cannot be the step's last; 0: `share` alone
    double eta = 0;                         // a solve may stop when what is left is this share of the update, if `refused` says so of the update in hand
    bool first_round = false, certain = false;      // set by the caller before a step's rounds; certain: ask `refused`; else a round is not the last while an update is over 3 tests, or when it is the step's first
    std::function<bool(const Lines<double>& update)> refused;
    PatchBlocks patches;
    Lines<double> trial;
    bool patched = false;
    long early = 0;
    bool reach_each = false;                // the reach of the update read at every direction, as stale.cpp does; else once
    std::function<void(double a, Vec& held, int t)> device_free;    // every thread: fills its own rows of the held matrix
    std::vector<SlicedMatrix> matrix;       // by part, its rows
    std::vector<Lines<float>> zf, cf;
    Lines<float> rf, scale_f, inverse_scale, test_inverse;
    Ints diagonal;
    struct Kept { double a; Sliced sliced; double mean = 0; int solves = 0; std::vector<float> held; };     // mean: directions a solve at its own length
    std::vector<Kept> shelf;
    PartFactor factor;
    // A new length of step first leans on the nearest factor, if that is within `near` of it, and gets its own once the
    // directions it took beyond that factor's own mean have cost what a factor does, `price` directions.
    double near = 1;                        // 1: a factor of its own at once
    int price = 40;
    struct Length { double a, spent; };
    std::vector<Length> lengths;
    int leaning = -1, on = -1;              // the length that leans, and the factor in use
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
    enum { go_on, good_end, bad_end } state = go_on;
    bool precise = false;
    alignas(64) long sweeps = 0, factors = 0, solutions = 0, again = 0;
    unsigned long long ticks[5] = {};       // the first thread's: before the loop, sweeps, products, orthogonalisation, tests and sums
    unsigned long long making[4] = {};      // of a factor: the held matrix, the parts with their slices, the top
    int used = 0;
    bool converged = false;

    HeldLinear(Team& t, const Parts& p) : team(t), parts(p) {}
    int first_part(int t) const { return Team::cut(parts.count, t, team.size); }
    template <class F> void mine(int t, F&& f) const { for (int p = first_part(t); p < first_part(t + 1); p++) if (team.trace.on) team.trace.part(p, [&] { f(p); }); else f(p); }
    template <class F> void my_rows(int t, F&& f) const { mine(t, [&](int p) { parts.each(p, f); }); }
    int top_owner() const { return team.size - 1; }

    // `nothing`: where the caller's values hold a zero.
    void analyse(const Rows& pattern, int nothing) {
        rows = pattern; n = rows.n;
        x.assign(n, 0); held.assign(rows.column.size(), 0);
        diagonal.resize(n);
        for (int i = 0; i < n; i++) diagonal[i] = std::lower_bound(rows.column.begin() + rows.start[i], rows.column.begin() + rows.start[i + 1], i) - rows.column.begin();
        triangle.resize(most * most); part.resize(most); y.resize(most);
        sums.resize(parts.count);
        for (auto* v : {&rf, &scale_f, &inverse_scale, &test_inverse}) v->assign(n + 1, 0);
        matrix.resize(parts.count);
        for (int p = 0; p < parts.count; p++) { Ints which; parts.each(p, [&](int lo, int hi) { for (int i = lo; i < hi; i++) which.push_back(i); }); matrix[p].build(rows, which, nothing); }
        zf.resize(most); cf.resize(most); told.resize(most);
        room(0);
        shelf.reserve(41);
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
            shelf.push_back({a, {}, 0, 0, {}});
            Sliced& s = shelf.back().sliced;
            s.n = n; s.down.assign(parts.count + 1, {}); s.up.assign(parts.count + 1, {}); s.inverse.assign(n, 0);
            factor.begin(parts);
        });
        lap(0);
        Sliced& s = shelf.back().sliced;
        mine(t, [&](int p) { factor.part(parts, rows, held.data(), cut, p); if (factor.good[p]) factor.slices(parts, p, s); });
        lap(1);
        team.alone(t, top_owner(), [&] {
            bool good = true;
            for (int p = 0; p < parts.count; p++) good = good && factor.good[p];
            if (good) { factor.part(parts, rows, held.data(), cut, parts.count); good = factor.good[parts.count]; }
            if (good) { factor.slices(parts, parts.count, s); factors++; on = shelf.size() - 1; }
            else { shelf.pop_back(); on = -1; }
            if (good && patches.far > 0) shelf.back().held.assign(held.begin(), held.end());
        });
        lap(2);
    }

    void learn() {
        Kept& k = shelf[on];
        if (leaning >= 0) lengths[leaning].spent += std::max(0., used - k.mean);
        else { k.solves++; k.mean += (used - k.mean) / k.solves; }
    }

    static double dot(const float* a, const float* b, int m) { double all = 0, other = 0; dots(a, b, b, m, all, other, false); return all; }
    // all += v a, other += v b, in f32 over 1,024 places and in f64 beyond.
    static void dots(const float* v, const float* a, const float* b, int m, double& all, double& other, bool both = true) {
        for (int at = 0; at < m; at += 1024) {
            const int to = std::min(m, at + 1024);
            float t[32] = {}, u[32] = {};
            int i = at;
            if (both) for (; i + 32 <= to; i += 32) for (int k = 0; k < 32; k++) { t[k] += v[i + k] * a[i + k]; u[k] += v[i + k] * b[i + k]; }
            else for (; i + 32 <= to; i += 32) for (int k = 0; k < 32; k++) t[k] += v[i + k] * a[i + k];
            for (; i < to; i++) { t[0] += v[i] * a[i]; if (both) u[0] += v[i] * b[i]; }
            for (float w : t) all += w;
            for (float w : u) other += w;
        }
    }

    void sweep(const Sliced& f, float* z, int t) {
        const float *r = rf.data(), *back = inverse_scale.data(), *turn = f.inverse.data();
        mine(t, [&](int p) { const int lo = parts.from[p], hi = parts.from[p + 1]; for (int i = lo; i < hi; i++) z[i] = r[i] * back[i]; f.down[p].run(z); });
        const int P = parts.count, top = parts.top();
        const auto the_top = [&] {
            for (int i = top; i < n; i++) z[i] = r[i] * back[i];
            f.down[P].run(z);
            for (int i = top; i < n; i++) z[i] *= turn[i];
            f.up[P].run(z);
        };
        if (P > 1) team.alone(t, top_owner(), the_top);
        mine(t, [&](int p) { const int lo = parts.from[p], hi = parts.from[p + 1]; for (int i = lo; i < hi; i++) z[i] *= turn[i]; f.up[p].run(z); });
    }

    void combine(int k) {
        std::copy(part.begin(), part.begin() + k, y.begin());
        for (int i = k - 1; i >= 0; i--) { for (int j = i + 1; j < k; j++) y[i] -= triangle[i * most + j] * y[j]; y[i] /= triangle[i * most + i]; }
    }

    double reached_at_least(int k) const { return k ? reach : 0; }      // before the first direction there is no update to compare with
    // One thread: the update as it stands, directions 0 .. k - 1 and the sweep just made.
    const Lines<double>& tried(int k) {
        trial.assign(n, 0);
        combine(k);
        for (int j = 0; j < k; j++) { const double f = y[j]; const float* v = zf[j].data(); for (int i = 0; i < n; i++) trial[i] += f * v[i]; }
        const float* v = zf[k].data();
        for (int i = 0; i < n; i++) trial[i] += v[i];
        return trial;
    }

    // One thread: direction k is made. Its combination is read by the next look at the update's reach.
    void known(int k, double length_, double product) {
        length = length_; along = product / length;
        triangle[k * most + k] = length; part[k] = along;
        if (reach_each || k < 2) combine(k + 1);
    }

    // Every thread. A x = b with `values`; `test` is Newton's tolerance of each unknown. x is in `x` afterwards.
    void solve(const double* values, const double* b, const double* test, int t) {
        const Kept& kept = shelf[on];
        unsigned long long at_ = __rdtsc();
        const auto lap = [&](int k_) { if (t) return; const unsigned long long now = __rdtsc(); ticks[k_] += now - at_; at_ = now; };
        mine(t, [&](int p) {
            matrix[p].fill(values);
            float most_ = 0;
            int wild = 0;
            parts.each(p, [&](int lo, int hi) {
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
            sums[p].v[0] = wild ? 1e300 : most_;
        });
        // The first sweep reads this thread's own residual, and the top's owner waits for all: nothing to wait for here.
        // On a factor of another length every row is far from it: no patches then.
        patched = patches.far > 0 && leaning < 0;
        if (patched) { patches.choose(rows, diagonal, values, kept.held.data()); patched = patches.any(); }
        bool ask = eta > 0, stopped = false;
        int k = 0;
        for (;; k++) {
            float *z_ = zf[k].data(), *c_ = cf[k].data();
            lap(k ? 3 : 0);
            sweep(kept.sliced, z_, t);
            if (patched) patches.apply(rf.data(), inverse_scale.data(), z_);
            lap(1);
            const bool look = k > 0 && (reach_each || k <= 2);
            mine(t, [&](int p) {
                float most_ = 1, worst_ = 0;
                int wild = 0;
                parts.each(p, [&](int lo, int hi) {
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
                sums[p].v[1] = most_; sums[p].v[2] = wild ? 1e300 : worst_;
            });
            team.alone(t, 0, [&] {
                if (k == 0) { reach = 1; converged = false; largest = 0; for (const Sums& s : sums) largest = std::max(largest, s.v[0]); }
                double far = 1, worst = 0;
                for (const Sums& s : sums) { far = std::max(far, s.v[1]); worst = std::max(worst, s.v[2]); }
                if (look) reach = far;
                state = go_on;
                if (largest == 0 || worst <= std::max(share * reach, reach > 3 ? loose : 0.)) state = good_end;
                else if (ask && worst <= eta * reached_at_least(k) && (certain ? (ask = refused(tried(k))) : first_round || reach > 3)) { state = good_end; stopped = true; }
                else {
                    shrunk[k] = float(std::min(worst, 1e38));
                    if (largest >= 1e300 || worst > 1e30 || k + 1 == most || (k >= 12 && shrunk[k] > .5f * shrunk[k - 6])) state = bad_end;      // rounding is what is left
                }
                room(k + 1);
            });
            lap(4);
            if (state != go_on) break;
            mine(t, [&](int p) {
                matrix[p].multiply(z_, scale_f.data(), c_);
                double own[2 * most + 2] = {};
                parts.each(p, [&](int lo, int hi) {
                    for (int at = lo; at < hi; at += 4096) {
                        const int here = std::min(4096, hi - at);
                        for (int j = 0; j < k; j++) dots(&cf[j][at], &c_[at], &rf[at], here, own[j], own[k + 2 + j]);
                        dots(&c_[at], &c_[at], &rf[at], here, own[k], own[k + 1]);
                    }
                });
                std::copy(own, own + 2 * k + 2, sums[p].v);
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
                mine(t, [&](int p) { double two[2] = {}; parts.each(p, [&](int lo, int hi) { two[0] += dot(&c_[lo], &c_[lo], hi - lo); two[1] += dot(&c_[lo], &rf[lo], hi - lo); }); sums[p].v[0] = two[0]; sums[p].v[1] = two[1]; });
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
            if (!good) { again++; once_more(kept.sliced, values, b, test); }
            sweeps += used; solutions++; early += stopped;
            if (!stopped) learn();                  // a short solve says nothing of the factor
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
            for (const Sliced::Side& s : f.down) s.run_one(z.data());
            for (int i = 0; i < n; i++) z[i] *= f.inverse[i];
            f.up.back().run_one(z.data());
            for (int p = 0; p < parts.count; p++) f.up[p].run_one(z.data());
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
}
