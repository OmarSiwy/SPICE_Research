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
#include <x86intrin.h>

// L cut by the elimination tree: each thread owns whole subtrees, one does the top (campaign/matrix/split.cpp).
struct SplitFactor {
    int n = 0, threads = 1;
    Ints from, start, row, back;            // thread t's steps are [from[t], from[t + 1]), the top from[threads] .. n
    std::vector<float> value, inverse;

    void cut(const SparseFactor& l, int team) {
        n = l.n; threads = team;
        if (team == 1) { start = l.start; row = l.row; value = l.value; inverse = l.inverse; from = {0, n}; back.resize(n); for (int j = 0; j < n; j++) back[j] = j; return; }
        Ints parent(n, -1);
        std::vector<double> work(n), under(n, 0);
        double all = 0;
        for (int j = 0; j < n; j++) { if (l.start[j] < l.start[j + 1]) parent[j] = l.row[l.start[j]]; work[j] = 2 + l.start[j + 1] - l.start[j]; all += work[j]; }
        for (int j = 0; j < n; j++) { under[j] += work[j]; if (parent[j] >= 0) under[parent[j]] += under[j]; }
        double least = 1e300;
        for (double limit : {-.005, -.01, -.02, -.03, -.05, -.08, -.12, -.18, -.25, 1.0, .7, .5, .35, .25, .17, .12, .08, .05, .03}) {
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
            Ints place(n);
            int at = 0;
            from.clear(); back.resize(n);
            for (int t = 0; t <= team; t++) { from.push_back(at); for (int j = 0; j < n; j++) if ((top[j] ? team : owner[find(j)]) == t) place[j] = at++; }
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
    bool reach_each = false;                // the reach of the update read at every direction, as stale.cpp does; else once
    std::function<void(double a, Vec& held)> device_free;   // fills the held matrix, in the pattern of `rows`
    // One thread: the whole loop in f32 on sliced rows (`plain=1`: as with several threads). The stop asks for five digits of the
    // update, which f32 has; the sums are taken in pieces, each piece's in f64.
    bool plain = false;
    SlicedMatrix matrix;
    std::vector<std::vector<float>> zf, cf;
    std::vector<float> rf, scale_f, inverse_scale;
    struct Kept { double a; SplitFactor factor; Sliced sliced; };
    std::vector<Kept> shelf;
    std::vector<Vec> z, c;
    Vec triangle, part, scale, r, x, held;
    std::vector<float> w;
    std::vector<std::vector<float>> owed;
    long sweeps = 0, factors = 0, solutions = 0, again = 0;
    unsigned long long ticks[5] = {};       // single thread: before the loop, sweeps, products, orthogonalisation, tests and sums
    int used = 0;
    bool converged = false;
    Ints cuts;                              // rows of each thread, by entries

    explicit HeldLinear(Team& t) : team(t), owed(t.size) {}
    void analyse(const Rows& pattern) {
        rows = pattern; n = rows.n;
        scale.resize(n); r.resize(n); x.resize(n); w.resize(n);
        cuts.assign(1, 0);
        for (int t = 1; t < team.size; t++) cuts.push_back(std::lower_bound(rows.start.begin(), rows.start.end(), (long)rows.column.size() * t / team.size) - rows.start.begin());
        cuts.push_back(n);
        triangle.resize(most * most); part.resize(most);
        if (team.size == 1 && !plain) { matrix.build(rows); rf.resize(n + 1); scale_f.resize(n + 1); inverse_scale.resize(n + 1); w.resize(n + 1); }
    }
    // Called by one thread before the team solves: a factor for steps of coefficient `a`.
    const Kept* factor_for(double a) {
        const Kept* best = nullptr;
        double off = std::log(same_a);
        for (const Kept& k : shelf) if (std::fabs(std::log(a / k.a)) <= off) { off = std::fabs(std::log(a / k.a)); best = &k; }
        if (best) return best;
        device_free(a, held);
        Ints order(n);
        for (int i = 0; i < n; i++) order[i] = i;
        SparseFactor l;
        if (!l.factor(rows, held.data(), order, cut)) return nullptr;
        if (shelf.size() == 40) shelf.erase(shelf.begin());
        shelf.push_back({a, {}, {}});
        shelf.back().factor.cut(l, team.size);
        if (team.size == 1 && !plain) shelf.back().sliced.build(l.start, l.row, l.value, l.inverse);
        factors++;
        return &shelf.back();
    }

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
        if (team.size == 1 && !plain) { solve_single(kept.sliced, values, b, test); if (converged) return; again++; }     // f32 did not do: once more in f64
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
        if (t == 0) { if (size == 0) converged = true; used = k + (converged && size > 0); sweeps += used; solutions++; }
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

    void solve_single(const Sliced& f, const double* values, const double* b, const double* test) {
        converged = false;
        unsigned long long at_ = __rdtsc();
        const auto lap = [&](int k_) { const unsigned long long now = __rdtsc(); ticks[k_] += now - at_; at_ = now; };
        if (zf.empty()) { zf.resize(most); cf.resize(most); }
        matrix.fill(values);
        double size = 0;
        float largest = 0;
        for (int i = 0; i < n; i++) {
            int p = rows.start[i];
            while (rows.column[p] != i) p++;
            const double s = 1 / (std::fabs(values[p]) * test[i]);
            scale_f[i] = float(s); inverse_scale[i] = float(1 / s);
            rf[i] = float(b[i] * s);
            largest = std::max(largest, std::fabs(rf[i]));
        }
        size = largest;
        std::fill(x.begin(), x.end(), 0);
        int k = 0;
        double reach = 1;
        auto combine = [&](double* y) {
            std::copy(part.begin(), part.begin() + k, y);
            for (int i = k - 1; i >= 0; i--) { for (int j = i + 1; j < k; j++) y[i] -= triangle[i * most + j] * y[j]; y[i] /= triangle[i * most + i]; }
        };
        double y[128];
        float shrunk[128];
        lap(0);
        if (size > 0 && std::isfinite(size)) for (; k < most; k++) {
            if ((int)zf[k].size() != n + 1) { zf[k].assign(n + 1, 0); cf[k].assign(n + 1, 0); }
            float *z_ = zf[k].data(), *c_ = cf[k].data();
            for (int i = 0; i < n; i++) z_[i] = rf[i] * inverse_scale[i];
            f.solve(z_);
            lap(1);
            if (k > 0 && (reach_each || k <= 2)) {
                combine(y);
                float far = 1;
                for (int i = 0; i < n; i++) { float u = 0; for (int j = 0; j < k; j++) u += float(y[j]) * zf[j][i]; far = std::max(far, std::fabs(u) / float(test[i])); }
                reach = far;
            }
            float worst = 0;
            for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(z_[i]) / float(test[i]));
            if (worst <= share * reach) { converged = true; break; }
            shrunk[k] = worst;
            if (!std::isfinite(worst) || (k >= 12 && worst > .5f * shrunk[k - 6])) break;       // rounding is what is left
            lap(4);
            matrix.multiply(z_, scale_f.data(), c_);
            lap(2);
            double* column = &triangle[0];
            double own[128] = {};
            const int piece = 4096;
            for (int at = 0; at < n; at += piece) { const int here = std::min(piece, n - at); for (int j = 0; j < k; j++) own[j] += dot(&c_[at], &cf[j][at], here); }
            for (int at = 0; at < n; at += piece) { const int here = std::min(piece, n - at); for (int j = 0; j < k; j++) add(&c_[at], -float(own[j]), &cf[j][at], here); }
            for (int j = 0; j < k; j++) column[j * most + k] = own[j];
            const double length = std::sqrt(dot(c_, c_, n));
            triangle[k * most + k] = length;
            const float turn = float(1 / length);
            const double along = dot(c_, rf.data(), n) / length;
            part[k] = along;
            for (int i = 0; i < n; i++) { c_[i] *= turn; rf[i] -= float(along) * c_[i]; }
            lap(3);
        }
        combine(y);
        for (int j = 0; j < k; j++) for (int i = 0; i < n; i++) x[i] += y[j] * zf[j][i];
        if (converged) for (int i = 0; i < n; i++) x[i] += zf[k][i];
        if (size == 0) converged = true;
        used = k + (converged && size > 0); sweeps += used; solutions++;
        lap(4);
    }
};
