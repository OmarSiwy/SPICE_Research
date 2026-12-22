// Newton on a factor kept from an earlier iterate or step: the linear solver behind r5t-C8, R1-A4r and what follows them.
//
// The engine asks for a factor every iterate and gets none here until one is wanted. The solve then uses the kept factor
// in one of four ways: as it is (chord), corrected by the secants of this step (Broyden, Anderson), or as the
// preconditioner of GMRES on the exact matrix of this iterate, which the evaluation gives for nothing (Krylov: inexact
// Newton). Products and vector work are counted in their own fields and, so that the priced time holds them, as half and
// a quarter of a solve entry (prices.json: 0.5 and 1.0 ns an entry).
#pragma once
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

struct Held : StaticLU {
    enum Method { chord, broyden, anderson, krylov } method = chord;
    Run* run = nullptr;
    Vec kept;                       // the factor in use; empty: none yet
    bool wanted = true;             // factor at the next chance
    double inexact = .1;            // GMRES stops where what is left would move no node by more than this many tolerances ...
    double relative = 1e-3;         // ... or by this share of the update
    int longest = 12;               // GMRES steps before a new factor at once
    int tired = 3;                  // GMRES steps that ask for one at the next iterate
    Vec weight;                     // one over ngspice's tolerance, an unknown
    std::vector<Vec> moves, steps;  // this step's updates, and the chord steps they were made from
    bool new_step = true;
    Vec image;

    const char* name() const override { return "static LU, kept"; }
    bool factor(const Vec& values, Vec& f, Counts& count) override {
        if (!wanted) return true;
        renew(values, count);
        f.assign(1, 0);
        return true;
    }
    void renew(const Vec& values, Counts& count) { StaticLU::factor(values, kept, count); wanted = false; }

    void solve(const Vec& values, const Vec&, Vec& y, Counts& count) override {
        if (method == krylov) { gmres(values, y, count); return; }
        StaticLU::solve(values, kept, y, count);
        if (method == chord) return;
        if (new_step) { moves.clear(); steps.clear(); new_step = false; }
        Vec chord_step = y;
        if (method == anderson) anderson_mix(chord_step, y, count);
        else broyden_mix(chord_step, y, count);
        steps.push_back(chord_step);
        moves.push_back(y);
    }

    double dot(const Vec& a, const Vec& b, Counts& count) const {
        double t = 0;
        for (int i = 0; i < n; i++) t += a[i] * b[i] * weight[i] * weight[i];
        count.vector_entries += n; count.solve_entries += n / 4;
        return t;
    }
    void add(Vec& y, double u, const Vec& x, Counts& count) const {
        for (int i = 0; i < n; i++) y[i] += u * x[i];
        count.vector_entries += n; count.solve_entries += n / 4;
    }

    // Good Broyden from the kept factor, by its product form: s_k = step_k, corrected by every earlier move.
    void broyden_mix(const Vec& chord_step, Vec& y, Counts& count) {
        // H_{j+1} = (1 + (m_{j+1}) m_j' / |m_j|^2) H_j with unit moves: z starts as H_0 r and takes each correction in turn.
        for (size_t j = 0; j + 1 < moves.size() + 0; j++) add(y, dot(moves[j], y, count) / dot(moves[j], moves[j], count), moves[j + 1], count);
        if (!moves.empty()) {
            const Vec& last = moves.back();
            const double u = dot(last, y, count) / dot(last, last, count);
            if (1 - u > .1) for (double& v : y) v /= 1 - u;
        }
        (void)chord_step;
    }

    // Anderson: the combination of the earlier chord steps that leaves least of this one.
    void anderson_mix(const Vec& s, Vec& y, Counts& count) {
        const int m = std::min<int>(moves.size(), 5), from = moves.size() - m;
        if (!m) return;
        std::vector<Vec> change(m);                             // of the chord step, over each move
        for (int j = 0; j < m; j++) { const Vec& next = j + 1 < m ? steps[from + j + 1] : s; change[j] = next; add(change[j], -1, steps[from + j], count); }
        std::vector<Vec> q = change;                            // least squares by Gram and Schmidt
        std::vector<Vec> r(m, Vec(m, 0));
        Vec g(m, 0), left = s;
        for (int j = 0; j < m; j++) {
            const double whole = std::sqrt(dot(q[j], q[j], count));
            for (int i = 0; i < j; i++) if (r[i][i] > 0) { r[i][j] = dot(q[i], q[j], count); add(q[j], -r[i][j], q[i], count); }
            const double size = std::sqrt(dot(q[j], q[j], count));
            if (size <= 1e-8 * whole || size == 0) { r[j][j] = 0; continue; }
            r[j][j] = size;
            for (double& v : q[j]) v /= size;
            g[j] = dot(q[j], left, count);
            add(left, -g[j], q[j], count);
        }
        for (int j = m - 1; j >= 0; j--) {
            if (r[j][j] == 0) { g[j] = 0; continue; }
            for (int i = j + 1; i < m; i++) g[j] -= r[j][i] * g[i];
            g[j] /= r[j][j];
        }
        for (int j = 0; j < m; j++) { add(y, -g[j], moves[from + j], count); add(y, -g[j], change[j], count); }
    }

    void product(const Vec& values, const Vec& x, Vec& out, Counts& count) const {
        const Rows& p = run->unknown_rows;
        out.assign(n, 0);
        for (int r = 0; r < n; r++) for (int e = p.start[r]; e < p.start[r + 1]; e++) out[r] += values[e] * x[p.column[e]];
        count.products++;
        count.product_entries += p.column.size();
        count.solve_entries += p.column.size() / 2;
        count.bytes += 20. * p.column.size();
    }

    // GMRES on M^-1 A, whose residual is what a further chord step would move: measured in tolerances.
    void gmres(const Vec& values, Vec& y, Counts& count) {
        const Vec right = y;
        StaticLU::solve(values, kept, y, count);
        const double whole = std::sqrt(dot(y, y, count));
        if (whole == 0) return;
        const double enough = std::max(inexact, relative * whole);
        std::vector<Vec> basis{y};
        for (double& v : basis[0]) v /= whole;
        std::vector<Vec> h;                                     // columns, rotated
        Vec c, s, g{whole};
        int k = 0;
        while (std::fabs(g[k]) > enough) {
            if (k == longest) {                                 // the kept factor is too old for this matrix
                renew(values, count);
                y = right;
                StaticLU::solve(values, kept, y, count);
                count.notes["given_up"]++;
                return;
            }
            product(values, basis[k], image, count);
            StaticLU::solve(values, kept, image, count);
            Vec column(k + 2, 0);
            for (int i = 0; i <= k; i++) { column[i] = dot(basis[i], image, count); add(image, -column[i], basis[i], count); }
            const double size = column[k + 1] = std::sqrt(dot(image, image, count));
            for (int i = 0; i < k; i++) { const double t = c[i] * column[i] + s[i] * column[i + 1]; column[i + 1] = c[i] * column[i + 1] - s[i] * column[i]; column[i] = t; }
            const double length = std::hypot(column[k], column[k + 1]);
            c.push_back(column[k] / length); s.push_back(column[k + 1] / length);
            column[k] = length;
            g.push_back(-s[k] * g[k]);
            g[k] *= c[k];
            h.push_back(column);
            basis.push_back(image);
            if (size > 0) for (double& v : basis.back()) v /= size;
            k++;
        }
        count.notes["krylov_steps"] += k;
        if (k > tired) wanted = true;                           // an old factor also understates what is left: renew it in time
        Vec z(k);
        for (int i = k - 1; i >= 0; i--) { z[i] = g[i]; for (int j = i + 1; j < k; j++) z[i] -= h[j][i] * z[j]; z[i] /= h[i][i]; }
        std::fill(y.begin(), y.end(), 0);
        for (int i = 0; i < k; i++) add(y, z[i], basis[i], count);
        if (k == 0) y = basis[0], std::for_each(y.begin(), y.end(), [&](double& v) { v *= whole; });
    }
};

struct Ratio { double last = 0, before = 0; };                  // the updates of this step in tolerances

// Puts the kept factor into a run. `rate`: a chord iterate that leaves more than this share of the update asks for a new
// factor. `aware`: accept only where rate / (1 - rate) x the last update is within the tolerance too (R1-A4r).
inline std::shared_ptr<Held> install_held(Run& run, const std::string& idea, Held::Method method, double rate, bool aware) {
    auto held = std::make_shared<Held>();
    auto ratio = std::make_shared<Ratio>();
    held->method = method;
    held->run = &run;
    held->inexact = run.option("inexact", held->inexact);
    held->relative = run.option("relative", held->relative);
    held->longest = run.option("longest", held->longest);
    held->tired = run.option("tired", held->tired);
    if (run.hooks.window(run) > 1) refuse(idea + " keeps one factor for one lane");
    run.install_solver(idea, held);
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            if (lane.iterations == 0) { *ratio = {}; held->new_step = true; }
            const Circuit& c = run.circuit;
            const Tolerances& t = run.tolerance;
            held->weight.resize(c.unknowns);
            for (int u = 0; u < c.unknowns; u++) held->weight[u] = 1 / (t.rel * std::fabs(lane.x[c.node_of[u]]) + t.volt);
            inner(run, lane);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            // A factor made inside the solve is the lane's work too.
            const long pairs = run.count.factor_pairs, factors = run.count.factors;
            static thread_local long seen = 0;
            if (factors != seen) { seen = factors; lane.pairs = held->targets.size(); lane.factored = held->entries(); }
            (void)pairs;
            ratio->before = ratio->last;
            ratio->last = lane.worst;
            const double left = ratio->before > 0 ? ratio->last / ratio->before : 0;
            const Answer answer = inner(run, lane);
            if (method == Held::krylov) return answer;
            if (answer != Answer::accept) {
                if (left > rate || lane.iterations % 8 == 0) { held->wanted = true; held->new_step = true; ratio->last = 0; }
                return answer;
            }
            if (aware && !(left < 1 && left / (1 - left) * lane.worst <= 1)) {
                run.count.notes["held_back"]++;
                if (left > rate) { held->wanted = true; held->new_step = true; ratio->last = 0; }
                return Answer::iterate;
            }
            return answer;
        };
    });
    return held;
}
