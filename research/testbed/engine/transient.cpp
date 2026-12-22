// The one time loop. With no idea installed it is ngspice's (dctran.c, niiter.c): one lane, one step at a time.
#include "run.hpp"
#include <algorithm>
#include <cmath>
#include <cstdlib>

const Point& Past::operator()(int back) const {
    if ((size_t)back <= lane) return run.window[lane - back];
    return run.history[back - lane - 1];
}

void parallel_phase(Run& run, Lane& lane) {
    lane.clear_work();
    lane.limited = lane.values_only = false;
    run.hooks.evaluate(run, lane);
    lane.full_next = false;
    run.hooks.assemble(run, lane);
    if (!lane.values_only) {
        for (size_t s = 0; s < lane.G.size(); s++)
            if (run.entry_of_slot[s] >= 0) lane.A[run.entry_of_slot[s]] = lane.G[s] + lane.formula.a * lane.C[s];
        const Counts before = run.count;
        if (run.hooks.couple.call) {}                   // it factors what it needs
        else if (!run.solver->factor(lane.A, lane.factor, run.count)) refuse("singular matrix");
        lane.pairs += run.count.factor_pairs - before.factor_pairs;
        lane.factored += run.count.factor_entries - before.factor_entries;
    }
    lane.iterations++;
    lane.evaluated = true;
    run.count.iterations++;
}

namespace {

// The updates of the lanes before, at nodes: what a published lane passes on is zero.
struct Carry { Vec charge, current; };

struct Sweep {
    size_t retired = 0;
    bool rejected = false;
};

void site_currents(Run& run, size_t k) {
    Lane& lane = run.window[k];
    const Past past{run, k};
    for (size_t s = 0; s < lane.charge.size(); s++) lane.current[s] = lane.formula.a * lane.charge[s];
    for (int j = 1; j <= Formula::depth; j++) {
        const double q = lane.formula.q[j], i = lane.formula.i[j];
        if (q == 0 && i == 0) continue;
        const Point& p = past(j);
        for (size_t s = 0; s < lane.charge.size(); s++) lane.current[s] += q * p.charge[s] + i * p.current[s];
    }
}

// The exact linear step of lane k, given the updates of the lanes before it.
void linear_step(Run& run, size_t k, std::vector<Carry>& carry, const Vec* known) {
    const Circuit& c = run.circuit;
    Lane& lane = run.window[k];
    const Past past{run, k};
    const double a = lane.formula.a;
    Vec residual(c.nodes);
    for (int n = 0; n < c.nodes; n++) lane.I[n] = a * lane.Q[n];
    for (int j = 1; j <= Formula::depth; j++) {
        const double q = lane.formula.q[j], i = lane.formula.i[j];
        if (q == 0 && i == 0) continue;
        const Point& p = past(j);
        for (int n = 0; n < c.nodes; n++) lane.I[n] += q * p.Q[n] + i * p.I[n];
        if ((size_t)j <= k && !carry[k - j].charge.empty()) {
            const Carry& from = carry[k - j];
            for (int n = 0; n < c.nodes; n++) residual[n] += q * from.charge[n] + i * from.current[n];
        }
    }
    for (int n = 0; n < c.nodes; n++) residual[n] += lane.static_current[n] + lane.I[n] + a * lane.shift[n];

    // Sources: their nodes move to the source's value; their columns go to the right side.
    std::fill(lane.dx.begin(), lane.dx.end(), 0);
    for (size_t s = 0; s < c.sources.size(); s++) lane.dx[c.sources[s].node] = run.hooks.source(run, lane, s) - lane.x[c.sources[s].node];
    Vec y(c.unknowns);
    for (int u = 0; u < c.unknowns; u++) {
        const int n = c.node_of[u];
        double r = residual[n];
        for (int p = c.pattern.row_start[n]; p < c.pattern.row_start[n + 1]; p++)
            if (c.source_of[c.pattern.column[p]] >= 0) r += (lane.G[p] + a * lane.C[p]) * lane.dx[c.pattern.column[p]];
        y[u] = -r;
    }
    if (known) y = *known; else run.solve(lane, y);
    for (int u = 0; u < c.unknowns; u++) lane.dx[c.node_of[u]] = y[u];

    // ngspice's test (niconv.c) reads every node and every source current.
    const Tolerances& t = run.tolerance;
    lane.worst = 0;
    for (int n = 1; n < c.nodes; n++) {
        const double over = std::fabs(lane.dx[n]) / (t.rel * std::max(std::fabs(lane.x[n] + lane.dx[n]), std::fabs(lane.x[n])) + t.volt);
        if (!(over <= lane.worst)) lane.worst = over;
    }
    lane.sources_settled = true;
    for (size_t s = 0; s < c.sources.size(); s++) {
        const int n = c.sources[s].node;
        double current = residual[n];
        for (int p = c.pattern.row_start[n]; p < c.pattern.row_start[n + 1]; p++) current += (lane.G[p] + a * lane.C[p]) * lane.dx[c.pattern.column[p]];
        const double before = lane.source_current[s];
        lane.source_current[s] = -current;
        if (!(std::fabs(-current - before) <= t.rel * std::max(std::fabs(current), std::fabs(before)) + t.current)) lane.sources_settled = false;
    }
}

// What lane k's update does to the charges and currents the lanes behind it read.
void pass_on(Run& run, size_t k, std::vector<Carry>& carry) {
    const Lane& lane = run.window[k];
    Carry& to = carry[k];
    to.charge = lane.shift;
    run.multiply(lane.C, lane.dx, to.charge);
    to.current.assign(to.charge.size(), 0);
    for (size_t n = 0; n < to.charge.size(); n++) to.current[n] = lane.formula.a * to.charge[n];
    for (int j = 1; j <= Formula::depth && (size_t)j <= k; j++) {
        const Carry& from = carry[k - j];
        if (from.charge.empty()) continue;
        for (size_t n = 0; n < to.charge.size(); n++) to.current[n] += lane.formula.q[j] * from.charge[n] + lane.formula.i[j] * from.current[n];
    }
}

// Does the lane behind stand where the step control now wants the next step?
// If so its clock becomes the true one: two clocks can ask for steps that end at the same corner.
bool on_the_grid(Run& run, Clock clock, Lane& next) {
    if (clock.time >= run.end || nearly_equal(clock.time, run.end)) return false;
    const Step step = run.hooks.propose(run, clock);
    const double end = clock.time + step.h, there = next.before.time + next.step.h;
    const bool same = std::fabs(end - there) <= 1e-9 * step.h && step.order == next.step.order && next.stage_index == 0;
    if (same) next.before = clock;
    return same;
}

Sweep sweep(Run& run) {
    Sweep result;
    std::vector<Carry> carry(run.window.size());
    std::vector<Vec> known;
    if (run.hooks.couple.call) run.hooks.couple(run, known);
    // 1: an accepted lane hands its last update on although its point is published without it, as a solve of all lanes at once does.
    const bool carry_accepted = run.option("carry_accepted", run.hooks.couple.call ? 1 : 0);
    bool in_front = true;                       // every lane so far was accepted: this one is solved against published points
    for (size_t k = 0; k < run.window.size(); k++) {
        Lane& lane = run.window[k];
        linear_step(run, k, carry, known.empty() ? nullptr : &known[k]);
        const Answer answer = run.hooks.accept(run, lane);
        if (in_front && answer == Answer::accept) {
            if (carry_accepted) pass_on(run, k, carry);
            const bool last_stage = lane.stage_index + 1 == lane.step.stages;
            site_currents(run, k);
            if (!last_stage) { result.retired = k + 1; continue; }
            if (run.window.size() == 1) run.hooks.bound(run, lane, Past{run, k});
            Clock clock = lane.before;
            if (run.hooks.judge(run, clock, lane.step, lane.bound)) {
                result.retired = k + 1;
                run.clock = clock;
                if (k + 1 < run.window.size() && !on_the_grid(run, clock, run.window[k + 1])) in_front = false;
                continue;
            }
            run.count.rejected++;
            run.clock = clock;
            result.rejected = true;
            in_front = false;
            if (clock.next_step <= run.least_step) refuse("time step too small");
        } else if (in_front && lane.iterations > 100) {
            run.count.rejected++;
            run.count.not_converged++;
            run.clock = lane.before;
            run.clock.next_step = lane.step.h / 8;
            run.clock.order = 1;
            result.rejected = true;
            in_front = false;
        } else in_front = false;
        if (answer == Answer::again) { lane.full_next = true; lane.iterations--; lane.dx.assign(lane.dx.size(), 0); }
        if (k + 1 < run.window.size()) pass_on(run, k, carry);
        for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] += lane.dx[n];
    }
    return result;
}

void retire(Run& run, size_t count) {
    for (size_t k = 0; k < count; k++) {
        Lane& lane = run.window[k];
        const bool last_stage = lane.stage_index + 1 == lane.step.stages;
        Point point = std::move(static_cast<Point&>(lane));
        point.stage = !last_stage;
        run.history.push_front(std::move(point));
        if (!last_stage) continue;
        run.count.steps++;
        switch (lane.step.limit) {
            case Limit::cap: run.count.capped++; break;
            case Limit::breakpoint: run.count.at_breakpoint++; break;
            case Limit::error: run.count.by_error++; break;
            case Limit::growth: run.count.by_growth++; break;
        }
        Point kept;
        kept.time = run.history.front().time;
        kept.h = lane.step.h;
        kept.order = lane.step.order;
        kept.stages = lane.step.stages;
        kept.x = run.history.front().x;
        run.published.push_back(std::move(kept));
    }
    run.window.erase(run.window.begin(), run.window.begin() + count);
}

// Is the last step that joined still short of a stage? Its earlier ones are in the window or already in the history.
bool step_is_open(const Run& run) {
    if (!run.window.empty()) return run.window.back().stage_index + 1 < run.window.back().step.stages;
    return run.history.front().stage;
}

// Gives a lane its place in time: the next stage of the step before it, or the first of a new step.
void join(Run& run) {
    Lane lane = run.make_lane();
    if (step_is_open(run)) { lane.before = run.newest.before; lane.step = run.newest.step; lane.stage_index = run.newest.stage_index + 1; }
    else { lane.before = run.hooks.next_clock(run); lane.step = run.hooks.propose(run, lane.before); }
    lane.h = lane.step.h;
    lane.time = lane.before.time + lane.step.h;
    run.window.push_back(std::move(lane));
    Lane& placed = run.window.back();
    const Past past{run, run.window.size() - 1};
    run.hooks.formula(run, placed, past);       // an integrator with stages also moves `time` and `h` here
    run.hooks.predict(run, placed, past);
    run.newest = {placed.before, placed.step, placed.stage_index};
}

bool finished(const Run& run) {
    if (step_is_open(run)) return false;
    const double at = run.window.empty() ? run.clock.time : run.window.back().before.time + run.window.back().step.h;
    return at >= run.end * (1 - 1e-12) || nearly_equal(at, run.end);
}

void time_loop(Run& run) {
    const long most = run.option("most_rounds", 60000);   // the cases take 100 to 1,200, about 10,000 at the tightest scale
    for (long guard = 0; guard < most; guard++) {
        const size_t width = run.hooks.window(run);
        while (run.window.size() < width && !finished(run)) join(run);
        if (run.window.empty()) return;

        for (Lane& lane : run.window) parallel_phase(run, lane);
        if (run.window.size() > 1)
            for (size_t k = 0; k < run.window.size(); k++) { site_currents(run, k); run.hooks.bound(run, run.window[k], Past{run, k}); }

        const Sweep swept = sweep(run);
        run.end_round(swept.retired);
        retire(run, swept.retired);
        if (swept.rejected) while (run.history.front().stage) run.history.pop_front();
        run.hooks.regrid(run, swept.retired, swept.rejected);
        while (run.history.size() > run.window.size() + width + 8) run.history.pop_back();
    }
    refuse("over 60,000 rounds (most_rounds): the step collapses");
}

void find_breakpoints(Run& run) {
    Vec all{0, run.end};
    for (const Source& s : run.circuit.sources) {
        if (s.is_dc) continue;
        for (int n = 0;; n++) {
            const double t = s.delay + n * s.period;
            if (t >= run.end) break;
            for (double corner : {t, t + s.rise, t + s.rise + s.width, t + s.rise + s.width + s.fall}) if (corner < run.end) all.push_back(corner);
        }
    }
    std::sort(all.begin(), all.end());
    run.breakpoints.clear();
    for (double t : all) if (run.breakpoints.empty() || t - run.breakpoints.back() > run.breakpoint_gap) run.breakpoints.push_back(t);
    run.breakpoints.back() = run.end;
}

} // namespace

void whole_circuit_loop(Run& run) { run.window.clear(); time_loop(run); }

Point point_at(Run& run, const Vec& x) {
    const Counts before = run.count;
    Lane lane = run.make_lane();
    lane.x = x;
    const auto& devices = run.circuit.devices;
    Ints all(devices.size());
    std::vector<std::array<double, 4>> points(devices.size());
    for (size_t i = 0; i < devices.size(); i++) { all[i] = i; for (int k = 0; k < 4; k++) points[i][k] = x[devices[i].node[k]]; }
    run.evaluate_devices(lane, all, points);
    run.hooks.assemble(run, lane);
    lane.h = run.longest_step;                  // CKTdeltaOld starts at the longest step
    std::fill(lane.I.begin(), lane.I.end(), 0);
    run.count = before;
    return lane;
}

void run_transient(Run& run, const Vec& start) {
    run.end = run.circuit.analysis.end;
    const double print = run.circuit.analysis.print_step, natural = std::min(print, run.end / 50);
    run.longest_step = natural * run.option("longest_step_scale", 1);
    run.least_step = 1e-11 * natural;
    run.breakpoint_gap = 10 * run.least_step;
    find_breakpoints(run);
    run.asked.clear();
    run.clock = {};
    run.clock.next_step = std::min(run.end / 100, print) / 10;
    run.clock.saved_step = run.end / 50;
    run.history.assign(6, point_at(run, start));
    run.lanes_made = 0;
    if (run.hooks.transient.call) run.hooks.transient(run);
    else time_loop(run);
}
