// idea: cp-apply
// name: What one application of the window's solve may leave out
// changes: cg-couple's solve (GMRES over all steps, blocks coupled in time) with its parts taken away, one option each.
//          narrow: what is stored in f32, a sum of 1 the Krylov basis (R2-CBG), 2 the preconditioner's inverses and what it
//             returns (ES-LUF32, lin-f32-host, R2-ABJ), 4 the matrices of the product (ES-f32jac, ES-G4). The right side, the
//             residuals of Newton and the published point stay f64. Every stored number is rounded; a row's sum is not
//          cap=0: k is the most vectors one run of GMRES may take. A round that reaches it goes on, from its true residual,
//             in runs of GMRES of at most k with an f64 basis and two passes to its stop, three at most; a learning round
//             that has met its stop when it reaches the cap is simply done. A round then costs at most the polynomial's
//             degree (itself at most k) plus 4 k products, and the notes hold the worst: `worst_round`
//          passes=1: one pass of Gram-Schmidt in place of two
//          poly=1 (r3-product, F3, lin-tri-jacobi): GMRES runs only every `learn` rounds, to a stop `margin` times tighter;
//             its polynomial is kept and applied to the right side of the other rounds, products without a dot product, one
//             test at the end. Where the test fails GMRES finishes from there. poly=2: Neumann, `sweeps` block Jacobi sweeps
//          renew=1 (with poly=1): a round whose test failed makes the next one learn again, whatever `learn` says
//          mix=m (ES-chord, lin-anderson, r5t-C8, ES-jfnk, cF09-SIM): no linear solve. One application of the preconditioner
//             to Newton's residual an evaluation: m=0 chord and waveform relaxation, m>0 Anderson over the last m rounds
// class: no worse
// bench: tran
// hooks: couple
// term: rounds
// options: narrow=0, passes=2, poly=0, learn=4, renew=0, cap=0, margin=0.1, sweeps=8, mix=-1, stop=1e-3, most=400, by=block, mean=1, rail=128
// kill: width 32, strict=1, ce-publish, against cg-couple by=block stop=1e-3 on logic_10k, tran_chain_10k, sram_10k; the
//       price is research/campaign/paths/price.py, whose rows and bytes are fixed in the same commit.
//       narrow=7: dead if rounds or applications rise by over 5% on any of the three, or an added error passes its limit
//       on any case of gain and attack. If it is, 1, 2 and 4 are judged apart by the same line.
//       passes=1: the same line.
//       poly: dead if on logic_10k the best of learn 2, 4, 8 and sweeps 4, 8 is priced over 0.9 of cg-couple's loop on an H100.
//       renew (written after the first run on logic_100 and before any run of renew or of a 10,000-transistor case): the kept
//       polynomial is taken for a card only if with renew=1 at one setting of learn (4, 8 or 1000) and margin (0.1 or 0.3) the
//       price is at most 0.9 of cg-couple's on logic_10k, products plus waits' worth no worse on tran_chain_10k and sram_10k
//       (waits down, products up by under 1.5x), and every round ends under the stop, which the test of the residual sees to
//       together (written after the counts of each part, before its run): poly=1 renew=1 learn=8 margin=0.1 narrow=7 passes=1.
//       The test may be loose where the aim is not: the stop is the loosest of 1e-1, 1e-2 and 1e-3 whose class is `no worse`
//       on every fast case of run.py at width 32, gain and attack included; 1e-1 alone is over the limit under GMRES, whose
//       aim is its stop. The chosen one is then run once on the twelve unseen decks of campaign/evaluations/own.py and once at
//       widths 16, 24, 32 on the three large circuits. If one unseen deck is over its limit the next tighter stop is taken
//       and said so. Dead as a whole if the price on logic_10k is over 0.85 of cg-couple's at 1e-3 and width 32
//       cap (22 Dec, written after one learning round of tran_chain_10k at width 24 took over 200 vectors, before any run with a
//       cap): cap=24, the least that is over twice what any round of the 10,000-transistor cases needed at 1e-3 (10). It is part
//       of the method only if at stop=1e-2 no round of logic_10k, tran_chain_10k, sram_10k, ring_10k, tran_post_2k at widths 16,
//       24, 32 costs over 48 products, none is given up, and waits are nowhere over those of cg-couple at 1e-3
//       Cause of the long round (counted, logs/poly-3.txt): the basis in f32 and one pass of Gram-Schmidt at once. Aimed at 1e-4
//       on tran_chain_10k at width 24 GMRES takes 784 vectors with both, 349 with neither; the polynomial 523 waits with both
//       and 128 with either alone. So the method is narrow=6 (the basis stays f64: only rounds that learn have one), passes=1,
//       cap=24, stop=1e-2, by the lines of `together` and `cap`; the unseen decks are judged again for it
//       mix: dead if on logic_10k the best of m = 0, 1, 2, 5, 10 is priced over cg-couple's loop on an H100, or if its added
//       error is over its limit there. (At a mean window of 28 steps that is about 45 rounds.)
// kill-if: False
// record: 10 to 98 outer iterations against 4 when one block's triangular solves became products (round 3, synthetic);
//         logic_10k at width 32: stop 1e-3 23 rounds and 175 applications, 1e-2 27 and 131, 1e-1 33 and 83 (cg-couple)
//
// The pieces of cg-couple are used as they stand; only its registration is left out here.
#include "../engine/run.hpp"
#pragma push_macro("IDEA")
#undef IDEA
#define IDEA(tag, id) [[maybe_unused]] static void not_registered_##tag([[maybe_unused]] Run& run, [[maybe_unused]] const std::string& idea)
#include "cg-couple.cpp"
#pragma pop_macro("IDEA")
#include <map>

namespace {

void round_to_single(Vec& v) { for (double& x : v) x = (float)x; }

// Newton's updates of the last rounds, by step: for Anderson mixing.
struct Trail { double time = 0; Vec x, f; };
struct Mixing { std::map<long, Trail> last; std::deque<std::map<long, std::pair<Vec, Vec>>> moves; };   // lane id -> (change of x, change of f)

struct Learned { Vec c; int since = 1 << 30; };      // the polynomial in B - 1, lowest power first

} // namespace

IDEA(apply_less, "cp-apply") {
    const std::string by = run.options.count("by") ? run.options.at("by") : "block";
    const double mean = run.option("mean", 1), stop = run.option("stop", 1e-3), margin = run.option("margin", .1);
    const int cap = run.option("cap", 0);
    const bool renew = run.option("renew", 0);
    const int most = run.option("most", 400), narrow = run.option("narrow", 0), passes = run.option("passes", 2), poly = run.option("poly", 0),
              learn = run.option("learn", 4), sweeps = run.option("sweeps", 8), mix = run.option("mix", -1);
    auto pencil = std::make_shared<Pencil>();
    auto mixing = std::make_shared<Mixing>();
    auto learned = std::make_shared<Learned>();
    run.hooks.couple.replace(idea, [=](Run& run, std::vector<Vec>& dx) {
        Coupled s(run);
        const int n = s.n, width = s.width;
        for (const Lane& lane : run.window) { s.G.push_back(s.unknown(lane.G)); s.C.push_back(s.unknown(lane.C)); }
        hold(s, by, mean, *pencil);
        const Vec b = s.right_side();
        if (narrow & 4) for (int k = 0; k < width; k++) { round_to_single(s.G[k]); round_to_single(s.C[k]); }
        std::vector<Vec> single;
        if (narrow & 2) {
            single.reserve(width);
            for (int k = 0; k < width; k++) { round_to_single(s.G0[k]); round_to_single(s.C0[k]); single.push_back(s.small ? *s.held[k] : s.factor[k]); round_to_single(single.back()); }
            for (int k = 0; k < width; k++) { if (s.small) s.held[k] = &single[k]; else s.factor[k] = single[k]; }
        }
        Vec scale(b.size());
        for (int k = 0; k < width; k++) for (int u = 0; u < n; u++) {
            const Lane& lane = run.window[k];
            double diagonal = 0;
            for (int p = s.rows.start[u]; p < s.rows.start[u + 1]; p++) if (s.rows.column[p] == u) diagonal = std::fabs(lane.A[p]);
            scale[(size_t)k * n + u] = 1 / (diagonal * (run.tolerance.rel * std::fabs(lane.x[run.circuit.node_of[u]]) + run.tolerance.volt));
        }
        auto& notes = run.count.notes;
        Vec x(b.size());
        const double at_start = notes["applications"];

        if (mix >= 0) {
            // f = P^-1 of Newton's residual; the step that Anderson takes from the last m rounds. A step that was given
            // another time has no history.
            Vec f;
            s.precondition(b, f);
            std::map<long, std::pair<Vec, Vec>> move;
            for (int k = 0; k < width; k++) {
                const Lane& lane = run.window[k];
                Vec here(n), fk(f.begin() + (size_t)k * n, f.begin() + (size_t)(k + 1) * n);
                for (int u = 0; u < n; u++) here[u] = lane.x[run.circuit.node_of[u]];
                auto old = mixing->last.find(lane.id);
                if (old != mixing->last.end() && nearly_equal(old->second.time, lane.time)) {
                    Vec a(n), c(n);
                    for (int u = 0; u < n; u++) { a[u] = here[u] - old->second.x[u]; c[u] = fk[u] - old->second.f[u]; }
                    move[lane.id] = {a, c};
                } else for (auto& m : mixing->moves) m.erase(lane.id);
                mixing->last[lane.id] = {lane.time, here, fk};
            }
            if (mix > 0 && !move.empty()) mixing->moves.push_front(move);
            while ((int)mixing->moves.size() > mix) mixing->moves.pop_back();
            x = f;
            std::vector<Vec> Q, step;
            auto weight = [&](size_t i) { const int k = i / n, u = i % n; return 1 / (run.tolerance.rel * std::fabs(run.window[k].x[run.circuit.node_of[u]]) + run.tolerance.volt); };
            Vec left = f;
            for (size_t i = 0; i < left.size(); i++) left[i] *= weight(i);
            for (auto& m : mixing->moves) {
                Vec q(b.size()), d(b.size());
                for (int k = 0; k < width; k++) if (auto it = m.find(run.window[k].id); it != m.end()) for (int u = 0; u < n; u++) {
                    const size_t i = (size_t)k * n + u;
                    q[i] = it->second.second[u] * weight(i);
                    d[i] = it->second.first[u] + it->second.second[u];
                }
                const double size = std::sqrt(dot(q, q));
                for (int pass = 0; pass < 2; pass++) for (size_t j = 0; j < Q.size(); j++) { const double h = dot(q, Q[j]); for (size_t i = 0; i < q.size(); i++) { q[i] -= h * Q[j][i]; d[i] -= h * step[j][i]; } }
                const double rest = std::sqrt(dot(q, q));
                if (!(rest > 1e-8 * size)) continue;
                for (size_t i = 0; i < q.size(); i++) { q[i] /= rest; d[i] /= rest; }
                const double g = dot(left, q);
                for (size_t i = 0; i < q.size(); i++) { left[i] -= g * q[i]; x[i] -= g * d[i]; }
                Q.push_back(q); step.push_back(d);
            }
            for (auto it = mixing->last.begin(); it != mixing->last.end();) { bool in = false; for (const Lane& lane : run.window) in = in || lane.id == it->first; it = in ? std::next(it) : mixing->last.erase(it); }
            notes["applications"]++;
        } else {
            // B = S A P^-1 S^-1 on scaled residuals; z = P^-1 S^-1 v on the way.
            auto times = [&](const Vec& v, Vec& z, Vec& w) {
                Vec y = v;
                for (size_t i = 0; i < y.size(); i++) y[i] /= scale[i];
                s.precondition(y, z);
                if (narrow & 2) round_to_single(z);
                s.apply(z, w);
                if (narrow & 4) round_to_single(w);
                for (size_t i = 0; i < w.size(); i++) w[i] *= scale[i];
                notes["applications"]++;
            };
            Vec r = b;
            for (size_t i = 0; i < r.size(); i++) r[i] *= scale[i];
            const double first = std::sqrt(dot(r, r));
            bool done = first == 0;
            const bool lesson = poly == 1 && (learned->since >= learn || learned->c.empty());
            if (!done && ((poly == 1 && !lesson) || poly == 2)) {
                const Vec c = poly == 2 ? Vec() : learned->c;
                const int top = poly == 2 ? sweeps - 1 : (int)c.size() - 1;
                auto power = [&](int j) { return poly == 2 ? (j % 2 ? -1. : 1.) : c[j]; };      // 1 / (1 + N) = 1 - N + N^2 ..
                Vec t = r, z, w;
                for (double& v : t) v *= power(top);
                for (int j = top; j >= 0; j--) {
                    times(t, z, w);
                    if (j == 0) break;
                    for (size_t i = 0; i < t.size(); i++) t[i] = w[i] - t[i] + power(j - 1) * r[i];
                }
                x = z;
                for (size_t i = 0; i < r.size(); i++) r[i] -= w[i];
                const double left = std::sqrt(dot(r, r)) / first;
                notes["polynomials"]++;
                notes["worst_left"] = std::max(notes["worst_left"], left);
                learned->since++;
                done = left <= stop;
                notes["polynomial_failed"] += !done;
                if (!done && renew) learned->since = 1 << 30;
            }
            for (int attempt = 0; !done; attempt++) {
                const bool plain = attempt > 0;                 // after a capped run: f64 basis, two passes, no lesson
                const bool teach = lesson && !plain;
                const int most_here = cap > 0 ? std::min(cap, most) : most;
                std::vector<Vec> V, Z, H;
                Vec g{std::sqrt(dot(r, r))}, cosine, sine;
                const double aim = (teach ? margin : 1) * stop * first;
                V.push_back(r);
                for (double& v : V[0]) v /= g[0];
                if ((narrow & 1) && !plain) round_to_single(V[0]);
                int used = 0;
                double left = g[0];
                for (; left > aim && used < most_here; used++) {
                    Vec z, w;
                    times(V.back(), z, w);
                    notes["krylov"]++;
                    Vec h(used + 2);
                    for (int pass = 0; pass < (plain ? 2 : passes); pass++) {                              // classical: all products at once
                        Vec f(used + 1);
                        for (int j = 0; j <= used; j++) f[j] = dot(w, V[j]);
                        for (int j = 0; j <= used; j++) { h[j] += f[j]; for (size_t i = 0; i < w.size(); i++) w[i] -= f[j] * V[j][i]; }
                    }
                    h[used + 1] = std::sqrt(dot(w, w));
                    if (h[used + 1] > 0) for (double& v : w) v /= h[used + 1];
                    if ((narrow & 1) && !plain) round_to_single(w);
                    H.push_back(h);
                    for (int j = 0; j < used; j++) { const double t = cosine[j] * h[j] + sine[j] * h[j + 1]; h[j + 1] = cosine[j] * h[j + 1] - sine[j] * h[j]; h[j] = t; }
                    const double size = std::hypot(h[used], h[used + 1]);
                    cosine.push_back(h[used] / size); sine.push_back(h[used + 1] / size);
                    g.push_back(-sine[used] * g[used]); g[used] *= cosine[used];
                    left = std::fabs(g[used + 1]);
                    V.push_back(std::move(w)); Z.push_back(std::move(z));
                }
                // The triangle again from H, since H is kept whole for the polynomial.
                std::vector<Vec> T = H;
                for (int c = 0; c < used; c++) {
                    for (int j = 0; j < c; j++) { const double t = cosine[j] * T[c][j] + sine[j] * T[c][j + 1]; T[c][j + 1] = cosine[j] * T[c][j + 1] - sine[j] * T[c][j]; T[c][j] = t; }
                    T[c][c] = std::hypot(T[c][c], T[c][c + 1]);
                }
                for (int j = used - 1; j >= 0; j--) {
                    for (int i = j + 1; i < used; i++) g[j] -= T[i][j] * g[i];
                    g[j] /= T[j][j];
                    for (size_t i = 0; i < x.size(); i++) x[i] += g[j] * Z[j][i];
                }
                if (teach) {
                    std::vector<Vec> K{Vec{1 / first}};                                      // V_j as a polynomial in N = B - 1 on r
                    learned->c.assign(used, 0);
                    for (int j = 0; j < used; j++) {
                        for (size_t p = 0; p < K[j].size(); p++) learned->c[p] += g[j] * K[j][p];
                        Vec next(j + 2);
                        for (size_t p = 0; p < K[j].size(); p++) { next[p] += K[j][p]; next[p + 1] += K[j][p]; }
                        for (int i = 0; i <= j; i++) for (size_t p = 0; p < K[i].size(); p++) next[p] -= H[j][i] * K[i][p];
                        for (double& v : next) v /= H[j][j + 1];
                        K.push_back(next);
                    }
                    learned->since = 1;
                }
                notes["most"] = std::max(notes["most"], (double)used);
                done = cap == 0 || left <= stop * first || attempt == 3;
                if (cap == 0) notes["given_up"] += used == most;
                else if (!done || left > stop * first) {
                    notes[done ? "given_up" : "capped"]++;
                    if (done) break;
                    // The true residual: S (b - A P^-1 S^-1 ..), by one product of the solution so far.
                    Vec w;
                    s.apply(x, w);
                    notes["applications"]++;
                    for (size_t i = 0; i < r.size(); i++) r[i] = (b[i] - w[i]) * scale[i];
                    if (std::sqrt(dot(r, r)) <= stop * first) done = true;
                    if (renew) learned->since = 1 << 30;
                }
            }
        }
        notes["worst_round"] = std::max(notes["worst_round"], notes["applications"] - at_start);
        notes["rounds_in_all"]++;
        dx.assign(width, Vec(n));
        for (int k = 0; k < width; k++) std::copy(x.begin() + (size_t)k * n, x.begin() + (size_t)(k + 1) * n, dx[k].begin());
    });
}
