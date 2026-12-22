// idea: cA12-exp
// name: Exponential integrator (Rosenbrock form, charge conserving, third order)
// changes: a step linearises the circuit once, at its start, and solves that linear circuit exactly, by phi functions; one
//          evaluation at the end of the step corrects for what the linearisation missed. No Newton, no iteration
// class: approximate (another integrator)
// bench: tran
// hooks: transient
// term: steps
// options: loose=7 (the estimate against the tolerances), growth=4, solves=10 (what a Krylov method would need for the phi
//          functions; here they are formed densely and exactly, so the step counts are the best any Krylov method reaches)
// kill: under 2x fewer steps at equal error on the busy group. A step costs one evaluation with partials, one without, one
//       factor and 10 to 30 solves in a row, against ngspice's 2.4 to 2.8 evaluations, factors and solves
// kill-if: at_equal_error("busy", "steps") < 2
// record: 5 to 17x less error than the trapezoid at equal steps on two states (collection A12)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

namespace {

struct Dense {
    int n;
    Vec v;
    explicit Dense(int size) : n(size), v((size_t)size * size, 0) {}
    double* row(int r) { return &v[(size_t)r * n]; }
    const double* row(int r) const { return &v[(size_t)r * n]; }
};

Dense times(const Dense& a, const Dense& b) {
    Dense c(a.n);
    for (int i = 0; i < a.n; i++)
        for (int k = 0; k < a.n; k++) {
            const double f = a.row(i)[k];
            if (f == 0) continue;
            double* to = c.row(i);
            const double* from = b.row(k);
            for (int j = 0; j < a.n; j++) to[j] += f * from[j];
        }
    return c;
}

// Scaling and squaring over a Taylor series of degree 12.
Dense exponential(Dense a) {
    double norm = 0;
    for (int i = 0; i < a.n; i++) { double s = 0; for (int j = 0; j < a.n; j++) s += std::fabs(a.row(i)[j]); norm = std::max(norm, s); }
    const int halvings = std::max(0, (int)std::ceil(std::log2(std::max(norm, 1e-300) / .5)));
    for (double& v : a.v) v = std::ldexp(v, -halvings);
    Dense sum(a.n);
    for (int i = 0; i < a.n; i++) sum.row(i)[i] = 1;
    for (int k = 12; k >= 1; k--) {                 // Horner
        sum = times(a, sum);
        for (double& v : sum.v) v /= k;
        for (int i = 0; i < a.n; i++) sum.row(i)[i] += 1;
    }
    for (int k = 0; k < halvings; k++) sum = times(sum, sum);
    return sum;
}

// Solves C X = B in place, B row major with `columns` columns.
void solve_dense(Dense c, Vec& b, int columns) {
    const int n = c.n;
    for (int k = 0; k < n; k++) {
        int p = k;
        for (int i = k + 1; i < n; i++) if (std::fabs(c.row(i)[k]) > std::fabs(c.row(p)[k])) p = i;
        if (c.row(p)[k] == 0) refuse("a node without a capacitor");
        if (p != k) { std::swap_ranges(c.row(p), c.row(p) + n, c.row(k)); std::swap_ranges(&b[(size_t)p * columns], &b[(size_t)p * columns] + columns, &b[(size_t)k * columns]); }
        for (int i = 0; i < n; i++) {
            if (i == k) continue;
            const double f = c.row(i)[k] / c.row(k)[k];
            if (f == 0) continue;
            for (int j = k; j < n; j++) c.row(i)[j] -= f * c.row(k)[j];
            for (int j = 0; j < columns; j++) b[(size_t)i * columns + j] -= f * b[(size_t)k * columns + j];
        }
    }
    for (int i = 0; i < n; i++) for (int j = 0; j < columns; j++) b[(size_t)i * columns + j] /= c.row(i)[i];
}

void evaluate_at(Run& run, Lane& lane, bool values_only) {
    const auto& devices = run.circuit.devices;
    Ints all(devices.size());
    std::vector<std::array<double, 4>> points(devices.size());
    for (size_t i = 0; i < devices.size(); i++) { all[i] = i; for (int k = 0; k < 4; k++) points[i][k] = lane.x[devices[i].node[k]]; }
    lane.values_only = values_only;
    run.evaluate_devices(lane, all, points);
    run.hooks.assemble(run, lane);
}

} // namespace

IDEA(exponential_steps, "cA12-exp") {
    const double loose = run.option("loose", 7), growth = run.option("growth", 4);
    const int solves = run.option("solves", 10);
    run.hooks.transient.replace(idea, [=](Run& run) {
        const Circuit& c = run.circuit;
        const Tolerances& t = run.tolerance;
        const int n = c.unknowns;
        if (n > 160) refuse("dense phi functions: 160 unknowns at most");
        Lane lane = run.make_lane();
        lane.x = run.history.front().x;
        lane.device = run.history.front().device;
        double now = 0, h = run.clock.next_step;
        size_t corner = 1;
        lane.clear_work();
        evaluate_at(run, lane, false);
        const Counts none = run.count;
        for (long guard = 0; now < run.end * (1 - 1e-12); guard++) {
            if (guard > 60000) refuse("over 60,000 steps");
            while (corner + 1 < run.breakpoints.size() && run.breakpoints[corner] <= now + run.breakpoint_gap) corner++;
            const double left = run.breakpoints[corner] - now;
            bool lands = false;
            double step = h;
            if (step >= left * .999999) { step = left; lands = true; }
            else if (1.6 * step > left) step = .5 * left;

            // C y' + G y = -f - (G y + C y')_sources - R(t), y from zero; the unknown rows.
            Vec slope(c.nodes, 0);
            for (size_t s = 0; s < c.sources.size(); s++) slope[c.sources[s].node] = (run.source_at(s, now + step) - lane.x[c.sources[s].node]) / step;
            Dense C(n);
            Vec right((size_t)n * (n + 2), 0);          // G, then the constant and the linear forcing
            const int wide = n + 2;
            for (int u = 0; u < n; u++) {
                const int row = c.node_of[u];
                double* r = &right[(size_t)u * wide];
                r[n] = -lane.static_current[row];
                for (int p = c.pattern.row_start[row]; p < c.pattern.row_start[row + 1]; p++) {
                    const int column = c.pattern.column[p], v = c.unknown_of[column];
                    if (v >= 0) { C.row(u)[v] += lane.C[p]; r[v] -= lane.G[p]; }
                    else { r[n] -= lane.C[p] * slope[column]; r[n + 1] -= lane.G[p] * slope[column]; }
                }
                C.row(u)[u] += 1e-20;                   // ngspice's decks may leave a node without a capacitor
            }
            const Dense mass = C;
            solve_dense(C, right, wide);
            auto advance = [&](const Vec& constant, const Vec& linear, const Vec& square) {
                Dense a(n + 3);                         // y' = A y + constant + linear t + square t^2, in units of the step
                for (int i = 0; i < n; i++) {
                    for (int j = 0; j < n; j++) a.row(i)[j] = step * right[(size_t)i * wide + j];
                    a.row(i)[n] = step * constant[i];
                    a.row(i)[n + 1] = step * step * linear[i];
                    a.row(i)[n + 2] = 2 * step * step * step * square[i];
                }
                a.row(n + 1)[n] = 1;                    // (1, t, t^2/2)
                a.row(n + 2)[n + 1] = 1;
                const Dense e = exponential(a);
                Vec y(n);
                for (int i = 0; i < n; i++) y[i] = e.row(i)[n];
                return y;
            };
            Vec constant(n), linear(n), square(n, 0);
            for (int i = 0; i < n; i++) { constant[i] = right[(size_t)i * wide + n]; linear[i] = right[(size_t)i * wide + n + 1]; }
            const Vec first = advance(constant, linear, square);

            Lane end = lane;
            end.clear_work();
            Vec y(c.nodes, 0);
            for (int i = 0; i < n; i++) y[c.node_of[i]] = first[i];
            for (size_t s = 0; s < c.sources.size(); s++) y[c.sources[s].node] = slope[c.sources[s].node] * step;
            for (int k = 0; k < c.nodes; k++) end.x[k] = lane.x[k] + y[k];
            evaluate_at(run, end, true);
            // What the line missed at the end, taken to grow as the square of time.
            Vec missed_current = end.static_current, missed_charge = end.Q;
            for (int k = 0; k < c.nodes; k++) { missed_current[k] -= lane.static_current[k]; missed_charge[k] -= lane.Q[k]; }
            for (int row = 0; row < c.nodes; row++)
                for (int p = c.pattern.row_start[row]; p < c.pattern.row_start[row + 1]; p++) {
                    missed_current[row] -= lane.G[p] * y[c.pattern.column[p]];
                    missed_charge[row] -= lane.C[p] * y[c.pattern.column[p]];
                }
            Vec force(2 * n);
            for (int i = 0; i < n; i++) { force[2 * i] = -2 * missed_charge[c.node_of[i]] / (step * step); force[2 * i + 1] = -missed_current[c.node_of[i]] / (step * step); }
            solve_dense(mass, force, 2);
            for (int i = 0; i < n; i++) { linear[i] += force[2 * i]; square[i] = force[2 * i + 1]; }
            const Vec second = advance(constant, linear, square);

            // The work a sparse program would do: one factor of a shifted matrix, `solves` solves twice over.
            for (size_t s = 0; s < lane.G.size(); s++) if (run.entry_of_slot[s] >= 0) end.A[run.entry_of_slot[s]] = lane.G[s] + 10 / step * lane.C[s];
            const Counts before = run.count;
            run.solver->factor(end.A, end.factor, run.count);
            end.pairs += run.count.factor_pairs - before.factor_pairs;
            end.factored += run.count.factor_entries - before.factor_entries;
            Vec dummy(n, 0);
            for (int k = 0; k < 2 * solves; k++) run.solve(end, dummy);
            run.count.iterations++;

            double worst = 0;
            for (int i = 0; i < n; i++) {
                const double at = lane.x[c.node_of[i]] + second[i];
                const double over = std::fabs(second[i] - first[i]) / (loose * (t.rel * std::max(std::fabs(at), std::fabs(lane.x[c.node_of[i]])) + t.volt));
                if (!(over <= worst)) worst = over;
            }
            const double grow = std::isfinite(worst) ? std::min(growth, .9 * std::cbrt(1 / std::max(worst, 1e-9))) : .1;
            if (!(worst <= 1.2) && step > 1e3 * run.least_step) {
                run.count.rejected++;
                h = step * std::min(.8, std::max(.1, grow));
                run.end_round_of(end);
                continue;
            }
            for (int i = 0; i < n; i++) end.x[c.node_of[i]] = lane.x[c.node_of[i]] + second[i];
            evaluate_at(run, end, false);
            run.end_round_of(end);
            lane = std::move(end);
            now += step;
            if (!lands) h = step * grow; else h = std::max(step, std::min(h, step * grow));
            run.count.steps++;
            if (lands) run.count.at_breakpoint++;
            Point point;
            point.time = now;
            point.h = step;
            point.x = lane.x;
            run.published.push_back(std::move(point));
        }
        (void)none;
    });
}
