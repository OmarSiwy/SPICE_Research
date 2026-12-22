// idea: cA08-ms
// name: Multiple shooting: every step of a period iterated together, closed on itself (and D-P2f, a frozen grid)
// changes: the periodic steady state of a driven circuit on a fixed grid. mode=shoot: a period's steps in a row, each by
//          Newton, then Newton on the period's start with the exact monodromy. mode=once: all steps of the period are
//          linearised at once and joined by one exact sweep that closes the period
// class: approximate (another analysis)
// bench: tran
// hooks: transient
// term: rounds
// options: mode=once|shoot (1, 0), steps=200, period=0 (from the sources), warm=1 (periods of ngspice's transient first),
//          frozen=0 (1: the grid of the last warm-up period, `thin` of its steps merged into one), thin=1
// kill: under 4x fewer rounds than shooting on the driven amplifier, both converged to ngspice's test from the same start
// kill-if: note("opamp_loop", "converged") < 1 or 4 * note("opamp_loop", "rounds_in_a_row") > note("opamp_loop", "rounds_of_shooting")
// record: none
#include "stepper.hpp"
#include <memory>

namespace {

struct Period { Vec time; Ints order; int steps() const { return order.size(); } };

// Solves (I - S) d = s, dense.
bool close(std::vector<Vec> S, Vec& s) {                // S[row][column]
    const int n = s.size();
    for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) S[i][j] = (i == j) - S[i][j];
    for (int k = 0; k < n; k++) {
        int p = k;
        for (int i = k + 1; i < n; i++) if (std::fabs(S[i][k]) > std::fabs(S[p][k])) p = i;
        if (S[p][k] == 0) return false;
        std::swap(S[p], S[k]);
        std::swap(s[p], s[k]);
        for (int i = k + 1; i < n; i++) {
            const double f = S[i][k] / S[k][k];
            if (f == 0) continue;
            for (int j = k; j < n; j++) S[i][j] -= f * S[k][j];
            s[i] -= f * s[k];
        }
    }
    for (int k = n - 1; k >= 0; k--) { for (int j = k + 1; j < n; j++) s[k] -= S[k][j] * s[j]; s[k] /= S[k][k]; }
    return true;
}

// y = entries x over the unknowns, for x given at the unknowns.
void multiply_unknowns(const Run& run, const Vec& entries, const Vec& x, double scale, Vec& y) {
    const Circuit& c = run.circuit;
    for (int u = 0; u < c.unknowns; u++) {
        const int n = c.node_of[u];
        double t = 0;
        for (int p = c.pattern.row_start[n]; p < c.pattern.row_start[n + 1]; p++) { const int v = c.unknown_of[c.pattern.column[p]]; if (v >= 0) t += entries[p] * x[v]; }
        y[u] += scale * t;
    }
}

struct Periodic {
    Run& run;
    const Period& grid;
    double origin;                                      // time of the period's start
    std::vector<Lane> lanes;                            // lane k stands at grid.time[k]; lane 0 is the start
    int n;

    Periodic(Run& r, const Period& g, double t0) : run(r), grid(g), origin(t0), n(r.circuit.unknowns) {
        for (int k = 0; k <= grid.steps(); k++) lanes.push_back(run.make_lane());
    }

    void factor(Lane& lane, double a) {
        for (size_t s = 0; s < lane.G.size(); s++) if (run.entry_of_slot[s] >= 0) lane.A[run.entry_of_slot[s]] = lane.G[s] + a * lane.C[s];
        if (!run.solver->factor(lane.A, lane.factor, run.count)) refuse("singular matrix");
    }

    // One pass over the period with every lane linearised: x0's update, then every lane's. True when all pass the test.
    double sweep() {
        const Circuit& c = run.circuit;
        const int steps = grid.steps();
        std::vector<Vec> S(n, Vec(n, 0));               // by column: S[j] is what the j-th unknown of the start does
        for (int j = 0; j < n; j++) S[j][j] = 1;
        Vec s(n, 0);
        std::vector<std::vector<Vec>> all(steps + 1);
        std::vector<Vec> shifts(steps + 1);
        all[0] = S; shifts[0] = s;
        for (int k = 1; k <= steps; k++) {
            Lane &lane = lanes[k], &before = lanes[k - 1];
            const double h = grid.time[k] - grid.time[k - 1], a = (grid.order[k - 1] == 1 ? 1 : 2) / h, theta = grid.order[k - 1] == 1 ? 0 : 1;
            auto carry = [&](const Vec& x) {
                Vec y(n, 0);
                multiply_unknowns(run, before.C, x, a, y);
                if (theta) multiply_unknowns(run, before.G, x, -theta, y);
                return y;
            };
            Vec y = carry(shifts[k - 1]);
            for (int u = 0; u < n; u++) {
                const int m = c.node_of[u];
                y[u] -= a * (lane.Q[m] + lane.shift[m] - before.Q[m] - before.shift[m]) + lane.static_current[m] + theta * before.static_current[m];
            }
            run.solve(lane, y);
            shifts[k] = y;
            all[k].resize(n);
            for (int j = 0; j < n; j++) { Vec z = carry(all[k - 1][j]); run.solve(lane, z); all[k][j] = std::move(z); }
        }
        std::vector<Vec> rows(n, Vec(n));
        for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) rows[i][j] = all[steps][j][i];
        // x_steps + d_steps = x_0 + d_0.
        Vec d = shifts[steps];
        for (int u = 0; u < n; u++) d[u] += lanes[steps].x[c.node_of[u]] - lanes[0].x[c.node_of[u]];
        if (!close(rows, d)) refuse("the period map has a multiplier at one");
        double worst = 0;
        for (int k = 0; k <= steps; k++) {
            Lane& lane = lanes[k];
            std::fill(lane.dx.begin(), lane.dx.end(), 0);
            for (int u = 0; u < n; u++) { double v = shifts[k][u]; for (int j = 0; j < n; j++) v += all[k][j][u] * d[j]; lane.dx[c.node_of[u]] = v; }
            const double over = Stepper::over(run, lane);
            if (lane.limited) worst = std::max(worst, 1.01);
            if (!(over <= worst)) worst = over;
            for (int m : c.node_of) lane.x[m] += lane.dx[m];
        }
        return worst;
    }

    void set_sources() {
        const Circuit& c = run.circuit;
        for (int k = 0; k <= grid.steps(); k++) for (size_t s = 0; s < c.sources.size(); s++) lanes[k].x[c.sources[s].node] = run.source_at(s, origin + grid.time[k]);
    }

    // Rounds in a row, or 0. Every lane starts from `path`.
    int once(const std::vector<Vec>& path, int most) {
        for (int k = 0; k <= grid.steps(); k++) { lanes[k].x = path[k]; }
        set_sources();
        for (Lane& lane : lanes) Stepper::evaluate_at(run, lane);
        for (int round = 1; round <= most; round++) {
            for (int k = 0; k <= grid.steps(); k++) {
                Lane& lane = lanes[k];
                lane.limited = false;
                if (round > 1) { run.hooks.evaluate(run, lane); run.hooks.assemble(run, lane); }
                if (k) factor(lane, (grid.order[k - 1] == 1 ? 1 : 2) / (grid.time[k] - grid.time[k - 1]));
                run.count.iterations++;
            }
            const double worst = sweep();
            run.count.notes["last_update"] = worst;
            if (worst <= 1) return round;
            if (!std::isfinite(worst)) return 0;
        }
        return 0;
    }

    // Shooting: the same period, step after step. Returns rounds in a row; `outer` counts the periods.
    long shoot(Vec x0, int most, int& outer) {
        const Circuit& c = run.circuit;
        Stepper stepper(run);
        long rounds = 0;
        for (outer = 1; outer <= most; outer++) {
            Vec x = x0;
            for (size_t s = 0; s < c.sources.size(); s++) x[c.sources[s].node] = run.source_at(s, origin);
            lanes[0].x = x;
            Stepper::evaluate_at(run, lanes[0]);
            for (int k = 1; k <= grid.steps(); k++) {
                const double h = grid.time[k] - grid.time[k - 1];
                const int r = stepper.step(x, origin + grid.time[k - 1], h, grid.order[k - 1]);
                if (!r) return 0;
                rounds += r;
                lanes[k].x = x;
                Stepper::evaluate_at(run, lanes[k]);
                lanes[k].limited = false;
                factor(lanes[k], (grid.order[k - 1] == 1 ? 1 : 2) / h);
            }
            // The sweep at a converged period leaves only the closing: its update of the start is shooting's.
            const Vec old = lanes[0].x;
            const double worst = sweep();
            run.count.notes["last_update"] = worst;
            x0 = lanes[0].x;
            if (worst <= 1) return rounds;
            if (!std::isfinite(worst)) return 0;
        }
        return 0;
    }
};

} // namespace

IDEA(multiple_shooting, "cA08-ms") {
    run.hooks.transient.replace(idea, [](Run& run) {
        auto own = run.hooks.transient.call;
        double period = run.option("period", 0);
        for (const Source& s : run.circuit.sources) if (!s.is_dc && !run.options.count("period")) period = std::max(period, s.period);
        const int warm = run.option("warm", 1);
        const Vec start = run.history.front().x;
        run.hooks.transient.call = nullptr;
        run.circuit.analysis.end = warm * period;
        run_transient(run, start);
        run.hooks.transient.call = own;
        const long warm_rounds = run.count.rounds;
        const std::vector<Point> known = run.published;

        // The grid: uniform, or the last warm period's own.
        Period grid;
        const int steps = run.option("steps", 200), thin = run.option("thin", 1);
        grid.time = {0};
        auto corner = [&](double t) { for (double b : run.breakpoints) if (std::fabs(b - t) <= run.breakpoint_gap) return true; return false; };
        if (run.option("frozen", 0)) {
            const double from = (warm - 1) * period;
            int held = 0;
            for (const Point& p : known) {
                if (p.time <= from + 1e-6 * period) continue;
                held++;
                if (held < thin && !corner(p.time) && p.time < warm * period * (1 - 1e-9)) continue;
                grid.time.push_back(p.time - from);
                held = 0;
            }
            grid.time.back() = period;
            for (size_t k = 1; k < grid.time.size(); k++) grid.order.push_back(corner(from + grid.time[k - 1]) || k == 1 ? 1 : 2);
        } else for (int k = 1; k <= steps; k++) { grid.time.push_back(period * k / steps); grid.order.push_back(k == 1 ? 1 : 2); }

        // Every lane starts on the last warm period, read along its lines.
        std::vector<Vec> path;
        size_t at = 0;
        const double from = (warm - 1) * period;
        for (double t : grid.time) {
            const double want = from + t;
            while (at + 1 < known.size() && known[at + 1].time < want) at++;
            const Point &a = known[std::min(at, known.size() - 2)], &b = known[std::min(at, known.size() - 2) + 1];
            const double u = std::min(1., std::max(0., (want - a.time) / (b.time - a.time)));
            Vec x = a.x;
            for (size_t i = 0; i < x.size(); i++) x[i] += u * (b.x[i] - a.x[i]);
            path.push_back(x);
        }
        auto& notes = run.count.notes;
        run.count = {};
        run.published.clear();
        Periodic both(run, grid, warm * period);
        run.end = 1e9;                                  // the sources go on
        int outer = 0;
        const long shooting = both.shoot(known.back().x, 30, outer);
        const std::vector<Lane> shot = both.lanes;
        const Counts of_shooting = run.count;
        run.count = {};
        const int rounds = both.once(path, 100);
        notes["steps"] = grid.steps();
        notes["warm_rounds"] = warm_rounds;
        notes["rounds_of_shooting"] = shooting;
        notes["periods_of_shooting"] = outer;
        notes["evaluations_of_shooting"] = of_shooting.evaluations;
        notes["rounds_in_a_row"] = rounds;
        notes["converged"] = rounds > 0 && shooting > 0;
        double apart = 0;
        for (size_t k = 0; k < shot.size(); k++) for (int n : run.circuit.node_of) apart = std::max(apart, std::fabs(shot[k].x[n] - both.lanes[k].x[n]));
        notes["apart"] = apart;
        run.count.rounds = rounds;
        run.count.steps = grid.steps();
        for (int k = 1; k <= grid.steps(); k++) { Point p; p.time = grid.time[k]; p.h = grid.time[k] - grid.time[k - 1]; p.x = both.lanes[k].x; run.published.push_back(std::move(p)); }
    });
}
