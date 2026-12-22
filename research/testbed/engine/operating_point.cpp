// The operating point and the warm sweep as ngspice finds them: niiter.c, cktop.c (Newton from the cold start, then
// diagonal gmin, then the sources), dctrcurv.c. An idea may write a start (`Hooks::start`).
#include "run.hpp"
#include <algorithm>
#include <cmath>

namespace {

enum class Mode { junction, fix, floating, predicted };  // MODEINITJCT, MODEINITFIX, MODEINITFLOAT, MODEINITPRED
const int most_iterations = 100, sweep_iterations = 50;

// The cold start: every device at its own seed, whatever the node voltages say.
void place_cold(Run& run, Lane& lane) {
    Ints all(run.circuit.devices.size());
    std::vector<std::array<double, 4>> points(all.size());
    for (size_t i = 0; i < all.size(); i++) {
        const Device& d = run.circuit.devices[i];
        const double source = lane.x[d.node[2]];
        all[i] = i;
        points[i] = {source + d.sign * .1, source + d.sign * cold_gate(run.circuit.cards[d.card]), source, source};
    }
    run.evaluate_devices(lane, all, points);
}

// One linear system, solved for the new voltages themselves as ngspice does, not for the update: the first iterates of
// a chain reach 1e56 V, where an update would leave nothing of a volt. Returns the new voltages; `lane.dx` is the move.
Vec one_iteration(Run& run, Lane& lane, Mode mode) {
    const Circuit& c = run.circuit;
    lane.formula = {};
    lane.evaluated_devices = lane.value_devices = lane.tested_devices = lane.pairs = lane.factored = lane.solved = lane.stamped = 0;
    lane.values_only = false;
    lane.limited = mode == Mode::junction;                 // b4ld.c: `Check` stays 1 at the cold start
    if (mode == Mode::junction) place_cold(run, lane);
    else run.hooks.evaluate(run, lane);
    lane.full_next = false;
    Vec next(c.nodes, 0);
    std::swap(lane.x, next);                               // assembled at zero: the currents of the devices' lines there
    run.hooks.assemble(run, lane);
    std::swap(lane.x, next);
    std::fill(next.begin(), next.end(), 0);

    // cktload.c: a nodeset replaces its row until the devices have settled once.
    std::vector<char> held(c.nodes, 0);
    if (mode == Mode::junction || mode == Mode::fix)
        for (const Nodeset& set : c.nodesets) held[set.node] = 1;
    lane.iterations++;                                     // ngspice counts an iteration whose matrix then fails
    run.count.iterations++;
    Vec current = lane.static_current;
    for (const Nodeset& set : c.nodesets) if (held[set.node]) current[set.node] = -1e10 * run.source_factor * set.volts;
    if (!lane.values_only) {
        for (int u = 0; u < c.unknowns; u++) {
            const int n = c.node_of[u];
            for (int s = c.pattern.row_start[n]; s < c.pattern.row_start[n + 1]; s++) {
                const int entry = run.entry_of_slot[s];
                if (entry < 0) continue;
                const bool diagonal = c.pattern.column[s] == n;
                lane.A[entry] = held[n] ? (diagonal ? 1e10 : 0) : lane.G[s] + (diagonal ? run.diagonal_gmin : 0);
            }
        }
        const Counts before = run.count;
        if (mode == Mode::junction || lane.iterations == 2) run.solver->choose_pivots();
        if (!run.solver->factor(lane.A, lane.factor, run.count)) return Vec(c.nodes, NAN);
        lane.pairs += run.count.factor_pairs - before.factor_pairs;
        lane.factored += run.count.factor_entries - before.factor_entries;
    }
    for (size_t s = 0; s < c.sources.size(); s++) next[c.sources[s].node] = run.source_at(s, 0);
    Vec y(c.unknowns);
    for (int u = 0; u < c.unknowns; u++) {
        const int n = c.node_of[u];
        double r = current[n];
        if (!held[n])
            for (int p = c.pattern.row_start[n]; p < c.pattern.row_start[n + 1]; p++)
                if (c.source_of[c.pattern.column[p]] >= 0) r += lane.G[p] * next[c.pattern.column[p]];
        y[u] = -r;
    }
    run.solve(lane, y);
    for (int u = 0; u < c.unknowns; u++) next[c.node_of[u]] = y[u];
    for (int n = 0; n < c.nodes; n++) lane.dx[n] = next[n] - lane.x[n];

    const Tolerances& t = run.tolerance;
    lane.worst = 0;
    for (int n = 1; n < c.nodes; n++) {
        const double over = std::fabs(lane.dx[n]) / (t.rel * std::max(std::fabs(next[n]), std::fabs(lane.x[n])) + t.volt);
        if (!(over <= lane.worst)) lane.worst = over;
    }
    lane.sources_settled = true;
    for (size_t s = 0; s < c.sources.size(); s++) {
        const int n = c.sources[s].node;
        double sum = current[n] + run.diagonal_gmin * next[n];
        for (int p = c.pattern.row_start[n]; p < c.pattern.row_start[n + 1]; p++) sum += lane.G[p] * next[c.pattern.column[p]];
        const double before = lane.source_current[s];
        lane.source_current[s] = -sum;
        if (!(std::fabs(-sum - before) <= t.rel * std::max(std::fabs(sum), std::fabs(before)) + t.current)) lane.sources_settled = false;
    }
    run.window.clear();
    if (run.round_log) run.window.push_back(lane);         // the round log reads the window
    run.end_round(0);
    run.window.clear();
    return next;
}

// NIiter. On success the lane holds the point last linearised at, which is what ngspice publishes.
bool newton(Run& run, Lane& lane, Mode mode, int limit) {
    limit = std::max(limit, 100);
    lane.iterations = 0;
    bool nodesets_released = false;
    for (;;) {
        Vec next = one_iteration(run, lane, mode);
        for (double v : next) if (std::isnan(v)) return false;   // KLU refuses such a matrix
        if (lane.iterations > limit) return false;
        const Answer answer = run.hooks.accept(run, lane);
        bool converged = answer == Answer::accept;
        if (answer == Answer::again) { lane.full_next = true; lane.iterations--; next = lane.x; }
        if (mode == Mode::floating) {
            if (!run.circuit.nodesets.empty()) { if (nodesets_released) converged = false; nodesets_released = false; }
            if (converged) return true;
        } else if (mode == Mode::junction) mode = Mode::fix;
        else if (mode == Mode::fix) { if (converged) mode = Mode::floating; nodesets_released = true; }
        else mode = Mode::floating;
        lane.x = std::move(next);
    }
}

void clear(Lane& lane) {
    std::fill(lane.x.begin(), lane.x.end(), 0);
    for (DeviceState& d : lane.device) d = {};
}

// cktop.c, dynamic_gmin: a conductance from every node to ground, taken away in steps that adapt.
bool gmin_steps(Run& run, Lane& lane) {
    const double target = 1e-12;
    double factor = 10, reached = 1e-2;
    clear(lane);
    run.diagonal_gmin = reached / factor;
    Lane good = lane;
    Mode mode = Mode::junction;
    for (;;) {
        const long before = run.count.iterations;
        if (newton(run, lane, mode, sweep_iterations)) {
            const long used = run.count.iterations - before;
            mode = Mode::floating;
            if (run.diagonal_gmin <= target) break;
            good = lane;
            if (used <= sweep_iterations / 4) factor = std::min(factor * std::sqrt(factor), 10.);
            if (used > 3 * sweep_iterations / 4) factor = std::max(std::sqrt(factor), 1.00005);
            reached = run.diagonal_gmin;
            if (run.diagonal_gmin < factor * target) { factor = run.diagonal_gmin / target; run.diagonal_gmin = target; }
            else run.diagonal_gmin /= factor;
        } else {
            if (factor < 1.00005) break;
            factor = std::sqrt(std::sqrt(factor));
            run.diagonal_gmin = reached / factor;
            lane.x = good.x;
            lane.device = good.device;
        }
    }
    run.diagonal_gmin = 0;
    return newton(run, lane, mode, most_iterations);
}

// cktop.c, gillespie_src: the sources from zero to their values in steps that adapt.
bool source_steps(Run& run, Lane& lane) {
    clear(lane);
    run.source_factor = 0;
    if (!newton(run, lane, Mode::junction, sweep_iterations)) { run.source_factor = 1; return false; }
    double done = 0, raise = 1e-3;
    Lane good = lane;
    while (done < 1 && raise > 1e-7) {
        run.source_factor = std::min(done + raise, 1.);
        const long before = run.count.iterations;
        if (newton(run, lane, Mode::floating, sweep_iterations)) {
            const long used = run.count.iterations - before;
            done = run.source_factor;
            good = lane;
            if (used <= sweep_iterations / 4) raise *= 1.5;
            if (used > 3 * sweep_iterations / 4) raise *= .5;
        } else {
            if (run.source_factor - done < 1e-8) break;
            raise = std::min(raise / 10, .01);
            lane.x = good.x;
            lane.device = good.device;
        }
    }
    run.source_factor = 1;
    return done >= 1;
}

void operating_point(Run& run, Lane& lane) {
    if (run.hooks.start(run, lane)) {
        // A start replaces the cold one: the devices stand at it, and Newton runs under the same test.
        for (size_t i = 0; i < lane.device.size(); i++) for (int k = 0; k < 4; k++) lane.device[i].point[k] = lane.x[run.circuit.devices[i].node[k]];
        if (newton(run, lane, Mode::floating, most_iterations)) return;
        run.count.notes["start_failed"]++;
    }
    clear(lane);
    if (newton(run, lane, Mode::junction, most_iterations)) return;
    run.count.notes["gmin_stepping"]++;
    if (gmin_steps(run, lane)) return;
    run.count.notes["source_stepping"]++;
    if (source_steps(run, lane)) return;
    refuse("no operating point");
}

} // namespace

Vec run_operating_point(Run& run) {
    Lane lane = run.make_lane();
    operating_point(run, lane);
    return lane.x;
}

std::vector<Vec> run_sweep(Run& run) {
    const Analysis& a = run.circuit.analysis;
    std::vector<Vec> points;
    std::deque<Vec> earlier;
    Lane lane = run.make_lane();
    // dctrcurv.c adds the step to the value, point by point, and compares with a small allowance.
    for (run.sweep_value = a.start; run.sweep_value - a.stop <= 2.2e-16 * 1e3; run.sweep_value += a.step) {
        std::fill(lane.source_current.begin(), lane.source_current.end(), 0);
        if (points.empty()) operating_point(run, lane);
        else {
            run.hooks.sweep_predict(run, lane, earlier);
            if (!newton(run, lane, Mode::predicted, sweep_iterations)) operating_point(run, lane);
        }
        if (points.empty()) earlier.push_back(lane.x);
        earlier.push_front(lane.x);
        while (earlier.size() > 4) earlier.pop_back();
        points.push_back(lane.x);
        run.count.steps++;
    }
    return points;
}
