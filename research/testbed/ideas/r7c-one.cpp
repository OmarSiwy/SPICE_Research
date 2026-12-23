// idea: r7c-one
// name: One loop a step: refresh the true residual between directions, keep the step's directions
// changes: mx-incomplete's solve. Newton's rounds of a step are no longer three systems solved in turn from nothing, but one flexible GCR
//          whose residual is made anew now and then. A round that cannot be the step's last stops when what is left is `eta` of the
//          update found; the devices are then tested and the awake ones evaluated, as in any round, and the true residual at the new point
//          goes on in the same space: every direction z of the step stays, its image A z is brought to the new matrix by the awake
//          transistors' cells alone, the images are made orthogonal again, and the residual's part along them leaves before
//          any new sweep. The round that may be the last is solved to candidate A's stop. Newton's test, the published point and the
//          budget of each replayed transistor are what they were
// class: no worse (to be shown)
// bench: tran
// hooks: the linear solver
// term: solves
//
// The method: flexible GCR with residual replacement and exact images, over the steps of an inexact Newton iteration. Not the chord nor
// Anderson: those take one full evaluation for each application and learn the matrix from differences of residuals; here most applications see no
// evaluation, a refresh evaluates the awake transistors alone, and every image is that of the present exact Jacobian.
//
// Outside: training of networks, where nobody solves the inner problem before looking at the data again.
//
// options: eta=0.03; keep=1 (0: each round starts from an empty space: what the looser stop does alone); first=1: the first round
//          of a step, which ngspice never accepts, may stop early however small its update; certain=0: 1 stops early wherever ngspice's own test
//          (voltages, source currents, limiting, two rounds at least) refuses the round as it stands, not only where an update is over 3 tests; far, grow, twice, largest: patches (r7c-rate), far=1e9: none; loose, share, incomplete: candidate A's
// notes: directions, directions_1 .. _7 and solves_1 .. _7 by round; early (rounds stopped by eta); kept (images brought over); kept_entries (cells of awake
//        transistors read for them); kept_vectors (places read and written to make them orthogonal and to project); plain_vectors (the same for new directions); awake (evaluated
//        transistors seen by the solves); patch_* as in r7c-rate
// kill: written before the first run, in research/round7/c-lines.md
#include "../engine/patched.hpp"

namespace {
struct OneLoop : Patched {
    double eta;
    bool keep, first, certain;
    long of = -1;                       // the lane whose directions these are
    std::vector<Vec> Z;                 // combined as their images are
    Vec scale;                          // of the norm; one a step, so that the images change in the awake rows alone

    OneLoop(Run& r) : Patched(r, std::make_shared<Rounds>()), eta(r.option("eta", .03)), keep(r.option("keep", 1)), first(r.option("first", 1)), certain(r.option("certain", 0)) {}
    const char* name() const override { return "one loop a step"; }

    // Would ngspice's test refuse this round with the update x + z? Then what a stricter solve added would only be met again.
    bool refused(const Lane& lane, const Vec& x, const Vec& z) const {
        if (lane.iterations < 2 || lane.limited) return true;
        const Circuit& c = run.circuit;
        const Tolerances& t = run.tolerance;
        for (int i = 0; i < rows.n; i++) { const double at = lane.x[c.node_of[i]], d = x[i] + z[i]; if (!(std::fabs(d) <= t.rel * std::max(std::fabs(at + d), std::fabs(at)) + t.volt)) return true; }
        for (size_t s = 0; s < c.sources.size(); s++) {
            const int n = c.sources[s].node;
            double current = lane.static_current[n] + lane.I[n] + lane.formula.a * lane.shift[n];
            for (int p = c.pattern.row_start[n]; p < c.pattern.row_start[n + 1]; p++) { const int m = c.pattern.column[p], u = c.unknown_of[m]; current += (lane.G[p] + lane.formula.a * lane.C[p]) * (u >= 0 ? x[u] + z[u] : lane.dx[m]); }
            const double before = lane.source_current[s];
            if (!(std::fabs(-current - before) <= t.rel * std::max(std::fabs(current), std::fabs(before)) + t.current)) return true;
        }
        return false;
    }

    void solve(const Vec& values, const Vec&, Vec& y, Counts& count) override {
        const Lane* lane = lane_of(values);
        const Kept& k = shelf[find(lane->formula.a)];
        const int n = rows.n, most = 100, round = std::min(std::max(lane->iterations, 1), 7);
        auto& note = count.notes;
        Patches patch;
        if (far < 1e8) choose(values, k, patch);
        long columns = 0;
        for (int i : patch.row) columns += rows.start[i + 1] - rows.start[i];
        Vec test(n), r(y), x(n, 0), left(n);
        for (int i = 0; i < n; i++) test[i] = run.tolerance.rel * std::fabs(lane->x[run.circuit.node_of[i]]) + run.tolerance.volt;
        if (lane->id != of || !keep) {
            Z.clear();
            of = lane->id;
            scale.resize(n);
            for (int i = 0; i < n; i++) scale[i] = 1 / (std::fabs(values[diagonal[i]]) * test[i]);
        }
        std::vector<Vec> old = std::move(Z), C;
        Z.clear();
        const auto image = [&](const Vec& z, Vec& c) { c.resize(n); for (int i = 0; i < n; i++) { double t = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) t += values[p] * z[rows.column[p]]; c[i] = t * scale[i]; } };
        // Takes a direction into the space and its part of the residual out. False: nothing new in it.
        const auto join = [&](Vec&& z, Vec&& c) {
            double whole = 0, length = 0, along = 0;
            for (int i = 0; i < n; i++) whole += c[i] * c[i];
            for (int pass = 0; pass < 2; pass++) {
                for (size_t j = 0; j < C.size(); j++) { double h = 0; for (int i = 0; i < n; i++) h += c[i] * C[j][i]; for (int i = 0; i < n; i++) { c[i] -= h * C[j][i]; z[i] -= h * Z[j][i]; } }
                length = 0;
                for (int i = 0; i < n; i++) length += c[i] * c[i];
                if (length > 1e-3 * whole) break;
            }
            if (!std::isfinite(length)) refuse("the one loop's solve is not finite");
            if (!(length > 1e-24 * whole) || !(length > 0)) return false;
            length = std::sqrt(length);
            for (int i = 0; i < n; i++) { c[i] /= length; z[i] /= length; along += c[i] * r[i] * scale[i]; }
            for (int i = 0; i < n; i++) { r[i] -= along * c[i] / scale[i]; x[i] += along * z[i]; }
            Z.push_back(std::move(z)); C.push_back(std::move(c));
            return true;
        };
        for (Vec& z : old) { Vec c; image(z, c); join(std::move(z), std::move(c)); }
        note["kept"] += old.size();
        note["kept_entries"] += 16. * lane->evaluated_devices * old.size();
        note["kept_vectors"] += (2. * old.size() * old.size() + 4. * old.size()) * n;
        note["awake"] += lane->evaluated_devices;

        int used = 0;
        bool done = false;
        for (; used < most && !done; used++) {
            double reach = 0, worst = 0;
            for (int i = 0; i < n; i++) reach = std::max(reach, std::fabs(x[i]) / test[i]);
            const double strict = std::max(share * std::max(reach, 1.), reach > 3 ? loose : 0.);
            const bool free_to_stop = reach > 3 || (first && lane->iterations < 2);
            double stop = free_to_stop ? std::max(strict, eta * reach) : strict;
            Vec z(r), c;
            k.factor.solve(z.data());
            if (!patch.row.empty()) {
                left = r;
                for (int i : patch.row) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) left[i] -= values[p] * z[rows.column[p]];
                patch.solve(left, z);
                note["patch_products"] += columns; note["patch_sweep"] += patch.entries;
            }
            for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(z[i]) / test[i]);
            if (certain && worst > strict && worst <= eta * reach && refused(*lane, x, z)) stop = eta * reach;
            else if (certain) stop = strict;
            if (worst <= stop) { note["early"] += stop > strict; for (int i = 0; i < n; i++) x[i] += z[i]; done = true; if (stop > strict && keep) Z.push_back(std::move(z)); continue; }
            image(z, c);
            note["plain_vectors"] += (4. * C.size() + 5) * n;
            count.vector_entries += (4 * C.size() + 5) * n;
            if (!join(std::move(z), std::move(c))) refuse("the one loop's solve stands still");
        }
        if (!done) refuse("the one loop's solve did not end");
        y = x;
        count.solves += used;
        count.solve_entries += used * 2 * (long)k.factor.value.size();
        count.products += used - 1;
        count.product_entries += (used - 1) * (long)rows.column.size();
        count.reductions += 2 * used;
        const std::string at = std::to_string(round);
        note["directions"] += used; note["directions_" + at] += used; note["solves_" + at]++;
        note["solutions"]++;
        note["most_directions"] = std::max(note["most_directions"], double(used));
        note["patch_rows"] += double(patch.row.size()) / n; note["patch_clusters"] += double(patch.lower.size()); note["patch_factor"] += patch.products;
        note["patch_largest"] = std::max(note["patch_largest"], double(patch.largest));
    }
};
}

IDEA(one, "r7c-one") { run.install_solver(idea, std::make_shared<OneLoop>(run)); }
