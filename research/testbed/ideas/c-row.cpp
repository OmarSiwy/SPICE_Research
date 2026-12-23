// idea: c-row
// name: One factor a step, no Newton: a third-order Rosenbrock method on charges (new; the open question of r1-A14)
// changes: a step linearises the circuit once, at its start, and solves four systems with that one factor (RODAS3: four
//          stages, order 3, stiffly accurate, L-stable). The method runs on the charges and the voltages together, so charge
//          is conserved: q' = -f(x, t), 0 = q - q(x). Corners are landed on and nothing restarts
// class: approximate (another integrator)
// bench: tran
// hooks: transient
// term: factors
// options: loose=30 (the error estimate against the tolerances: 30 mV at 1 V), growth=2, fixed=0 (a step in seconds, no
//          control: for the order test), cap=1 (no step longer than this many times ngspice's longest; 0: none),
//          cut=0.1 (the first step behind a corner is at most this share of ngspice's longest: a wire answers at once there,
//          and the points must be close enough to draw it)
// setting: the defaults above, one for every case, fixed 2026-12-22 before `gain`, `attack`, tran_chain_10k and the new references
// kill: no value of `loose` that is no worse than ngspice on every fast case at its defaults (classes.py: worst and rms, at
//       the points and along the lines) while it takes 1.5x fewer factors and 1.3x less evaluation work on logic_1k
// record: cA12-exp at loose=30 is better than ngspice on five of five small cases for 1.3 to 2x fewer linearisations (this
//         campaign), with 20 solves a step. One solve a step at first order had 2.2x the error on logic (round 3)
#include "stepper.hpp"

namespace {

// A method in Hairer and Wanner's transformed form. `wrong` weighs the stages into the error estimate; `reuse` names the
// earlier stage that stands at the same point and time, whose evaluation serves again (-1: evaluate).
struct Method { int stages; double gamma, A[4][3], K[4][3], M[4], wrong[4], at[4], slip[4]; int reuse[4]; };

// RODAS3: Sandu et al., Atmospheric Environment 31, 1997. L-stable, stiffly accurate; three evaluations a step.
const Method rodas3{4, .5, {{0, 0, 0}, {0, 0, 0}, {2, 0, 0}, {2, 0, 1}}, {{0, 0, 0}, {4, 0, 0}, {1, -1, 0}, {1, -1, -8. / 3}},
                    {2, 0, 1, 1}, {0, 0, 0, 1}, {0, 0, 1, 1}, {.5, 1.5, 0, 0}, {0, 0, -1, -1}};
// ROS3P: Lang and Verwer, BIT 41, 2001. A-stable, 0.73 of a stiff error is left a step; two evaluations a step.
const Method ros3p{3, .7886751345948129, {{0, 0, 0}, {1.267949192431123, 0, 0}, {1.267949192431123, 0, 0}, {0, 0, 0}},
                   {{0, 0, 0}, {-1.607695154586736, 0, 0}, {-3.464101615137755, -1.732050807568877, 0}, {0, 0, 0}},
                   {2, .5773502691896258, .4226497308103742, 0}, {2 - 2.113248654051871, .5773502691896258 - 1, 0, 0}, {0, 1, 1, 0},
                   {.7886751345948129, -.2113248654051871, -1.077350269189626, 0}, {0, -1, 1, 0}};

void values_at(Run& run, Lane& lane, bool partials) {
    const auto& devices = run.circuit.devices;
    Ints all(devices.size());
    std::vector<std::array<double, 4>> points(devices.size());
    for (size_t i = 0; i < devices.size(); i++) { all[i] = i; for (int k = 0; k < 4; k++) points[i][k] = lane.x[devices[i].node[k]]; }
    lane.values_only = !partials;
    run.evaluate_devices(lane, all, points);
    run.hooks.assemble(run, lane);
}


// One more point in the middle of every step, by the cubic through four accepted points that no corner parts: what a program
// with dense output writes. It asks for no evaluation and no solve; a step waits for the one behind it to be written.
void draw_between(Run& run) {
    const std::vector<Point> known = std::move(run.published);
    run.published.clear();
    auto corner = [&](double t) { for (double b : run.breakpoints) if (std::fabs(b - t) <= run.breakpoint_gap) return true; return false; };
    std::vector<size_t> edges{0};                               // indices of points on corners; the first is behind time 0
    for (size_t k = 1; k + 1 < known.size(); k++) if (corner(known[k].time)) edges.push_back(k);
    edges.push_back(known.size() - 1);
    run.published.push_back(known[0]);
    for (size_t e = 0; e + 1 < edges.size(); e++) {
        const size_t low = edges[e], high = edges[e + 1], count = std::min<size_t>(high - low + 1, 4);
        for (size_t k = low; k < high; k++) {
            if (count == 4) {
                const size_t first = std::max(low, std::min(k ? k - 1 : 0, high - 3));
                Point between;
                between.time = .5 * (known[k].time + known[k + 1].time);
                between.h = .5 * known[k + 1].h;
                between.x.assign(known[k].x.size(), 0);
                for (size_t j = first; j < first + 4; j++) {
                    double w = 1;
                    for (size_t m = first; m < first + 4; m++) if (m != j) w *= (between.time - known[m].time) / (known[j].time - known[m].time);
                    for (size_t n = 0; n < between.x.size(); n++) between.x[n] += w * known[j].x[n];
                }
                run.published.push_back(std::move(between));
            }
            run.published.push_back(known[k + 1]);
        }
    }
}

void install(Run& run, const std::string& idea, const Method& m, bool two) {
    const double loose = run.option("loose", two ? 25 : 30), growth = run.option("growth", 2), fixed = run.option("fixed", 0), cap = run.option("cap", 1), cut = run.option("cut", .1), gap = run.option("gap", two ? .25 : 1);
    const bool draw = run.option("draw", two);
    const double safe = run.option("safe", two ? .75 : .9), refuse_at = run.option("refuse", two ? 2.5 : 1.2);
    run.hooks.transient.replace(idea, [=](Run& run) {
        const Circuit& c = run.circuit;
        const Tolerances& t = run.tolerance;
        const int n = c.unknowns;
        run.window.clear();
        run.window.push_back(run.make_lane());                  // a linear solver looks its lane up there
        Lane& lane = run.window.front();
        Lane stage = run.make_lane();
        lane.x = run.history.front().x;
        lane.device = run.history.front().device;
        lane.clear_work();
        values_at(run, lane, true);
        run.end_round_of(lane);
        Vec charge = lane.Q;                                    // the integrated charge of each node; q(x) follows it
        double now = 0, h = fixed > 0 ? fixed : run.clock.next_step;
        size_t corner = 1;
        for (long guard = 0; now < run.end * (1 - 1e-12); guard++) {
            if (guard > 200000) refuse("over 200,000 steps");
            while (corner + 1 < run.breakpoints.size() && run.breakpoints[corner] <= now + run.breakpoint_gap) corner++;
            const double left = run.breakpoints[corner] - now;
            if (cap > 0) h = std::min(h, cap * run.longest_step);
            double step = h;
            bool lands = false;
            if (step >= left * .999999) { step = left; lands = true; }
            else if (1.6 * step > left && fixed <= 0) step = .5 * left;

            const double shift = 1 / (step * m.gamma);
            lane.formula.a = shift;
            for (size_t s = 0; s < lane.G.size(); s++) if (run.entry_of_slot[s] >= 0) lane.A[run.entry_of_slot[s]] = lane.G[s] + shift * lane.C[s];
            const Counts before = run.count;
            if (!run.solver->factor(lane.A, lane.factor, run.count)) refuse("singular matrix");
            lane.pairs += run.count.factor_pairs - before.factor_pairs;
            lane.factored += run.count.factor_entries - before.factor_entries;
            run.count.iterations++;

            // What the sources do to charges and currents, a second.
            Vec moving(c.nodes, 0), charge_rate(c.nodes, 0), current_rate(c.nodes, 0);
            for (size_t s = 0; s < c.sources.size(); s++) moving[c.sources[s].node] = (run.source_at(s, now + step) - run.source_at(s, now)) / step;
            run.multiply(lane.C, moving, charge_rate);
            run.multiply(lane.G, moving, current_rate);

            const int stages = m.stages;
            std::vector<Vec> Ux(stages, Vec(c.nodes, 0)), Uz(stages, Vec(c.nodes, 0));
            const Lane* here = &lane;
            for (int i = 0; i < stages; i++) {
                if (m.reuse[i] < 0) {
                    stage.x = lane.x;
                    for (int j = 0; j < i; j++) if (m.A[i][j] != 0) for (int k = 0; k < c.nodes; k++) stage.x[k] += m.A[i][j] * Ux[j][k];
                    for (size_t s = 0; s < c.sources.size(); s++) stage.x[c.sources[s].node] = run.source_at(s, now + m.at[i] * step);
                    stage.device = lane.device;
                    values_at(run, stage, false);
                    run.end_round_of(stage);
                    here = &stage;
                }
                Vec y(n), off(c.nodes);                         // off: how far q(x) of this stage is from its charge
                for (int k = 0; k < c.nodes; k++) {
                    double z = charge[k];
                    for (int j = 0; j < i; j++) z += m.A[i][j] * Uz[j][k];
                    off[k] = z - here->Q[k];
                }
                for (int u = 0; u < n; u++) {
                    const int k = c.node_of[u];
                    double r = -here->static_current[k] - m.slip[i] * step * current_rate[k] + shift * (off[k] - m.slip[i] * step * charge_rate[k]);
                    for (int j = 0; j < i; j++) r += m.K[i][j] / step * Uz[j][k];
                    y[u] = r;
                }
                run.solve(lane, y);
                for (int u = 0; u < n; u++) Ux[i][c.node_of[u]] = y[u];
                run.multiply(lane.C, Ux[i], Uz[i]);
                for (int u = 0; u < n; u++) { const int k = c.node_of[u]; Uz[i][k] += m.slip[i] * step * charge_rate[k] - off[k]; }
            }
            double worst = 0;
            Vec next = lane.x;
            for (int i = 0; i < stages; i++) if (m.M[i] != 0) for (int k = 0; k < c.nodes; k++) next[k] += m.M[i] * Ux[i][k];
            for (int k : c.node_of) {
                double wrong = 0;
                for (int i = 0; i < stages; i++) wrong += m.wrong[i] * Ux[i][k];
                const double over = std::fabs(wrong) / (loose * (t.rel * std::max(std::fabs(next[k]), std::fabs(lane.x[k])) + t.volt));
                if (!(over <= worst)) worst = over;
            }
            const double grow = std::isfinite(worst) ? std::min(growth, safe * std::cbrt(1 / std::max(worst, 1e-9))) : .1;
            if (fixed <= 0 && !(worst <= refuse_at) && step > 1e3 * run.least_step) {
                run.count.rejected++;
                h = step * std::min(.8, std::max(.1, grow));
                run.end_round_of(lane);
                continue;
            }
            for (int i = 0; i < stages; i++) if (m.M[i] != 0) for (int k = 0; k < c.nodes; k++) charge[k] += m.M[i] * Uz[i][k];
            for (size_t s = 0; s < c.sources.size(); s++) next[c.sources[s].node] = run.source_at(s, now + step);
            lane.x = next;
            values_at(run, lane, true);
            run.end_round_of(lane);
            now += step;
            if (fixed > 0) h = fixed;
            else if (!lands) h = step * grow;
            else h = std::max(step, std::min(h, step * grow));
            if (lands && cut < 1 && fixed <= 0) {
                const size_t next = std::min(corner + 1, run.breakpoints.size() - 1);
                h = std::min(h, cut * run.longest_step);
                if (run.breakpoints[next] > now) h = std::min(h, gap * (run.breakpoints[next] - now));
            }
            run.count.steps++;
            if (lands) run.count.at_breakpoint++;
            Point point;
            point.time = now;
            point.h = step;
            point.x = lane.x;
            run.published.push_back(std::move(point));
        }
        if (draw) draw_between(run);
    });
}

} // namespace

IDEA(rosenbrock, "c-row") { install(run, idea, rodas3, false); }

void install_ros3p(Run& run, const std::string& idea) { install(run, idea, ros3p, true); }
