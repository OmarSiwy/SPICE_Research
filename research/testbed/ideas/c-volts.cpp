// idea: c-volts
// name: The step held by its error in volts, through corners, without a longest step (new)
// changes: ngspice's truncation test compares a charge with chgtol, 1e-14 C, which is ten times the charge of a gate: it
//          hardly ever acts, and the longest step and the restart after a corner hold the grid in its place. Here the
//          third difference of each node's charge is turned into the volts the step gets wrong, and that alone sets the
//          step; corners are crossed as in c-through; the longest step is `cap` times ngspice's
// class: approximate (another grid)
// bench: tran
// hooks: propose, judge, bound
// term: steps
// options: millivolts=2 (at reltol 1e-3, in proportion to it) cut=0.3 growth=3 first=1 cap=5
//          whole=1: the error of all nodes together, by one more solve with the step's own factor; 0: each node by itself,
//          which misses a line whose nodes all err the same way (line_200: 20 mV at any setting)
//          safety=0.85: the next step aims under the bound; a step is refused beyond `refuse`=1.25 times its bound
// kill: under 1.5x fewer iterations at equal error on logic_1k or on the busy group, at the best of 0.5, 2 and 8 mV
// kill-if: at_equal_error("logic_1k", "iterations") < 1.5 or at_equal_error("busy", "iterations") < 1.5
// record: RS-Volt at 0.4 V a step alone is worth 1.35x on the busy group, c-corner 1.46x (this campaign)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {

bool is_corner(const Run& run, double time) {
    const Vec& breaks = run.breakpoints;
    auto at = std::lower_bound(breaks.begin(), breaks.end(), time - run.breakpoint_gap);
    return at != breaks.end() && std::fabs(*at - time) <= run.breakpoint_gap;
}

// The step whose error reaches `volts` at the worst node: the trapezoid's h^3/2 times the third difference of the node's
// charge, through the node's own share of the matrix.
double step_for(Run& run, Lane& lane, const Past& past, double volts, double first, bool whole) {
    const Point &one = past(1), &two = past(2), &three = past(3);
    const double h = lane.h, h1 = one.h, h2 = two.h, a = lane.formula.a;
    const bool behind_one = is_corner(run, one.time) || one.time == 0, behind_two = !behind_one && (is_corner(run, two.time) || two.time == 0);
    double worst = 0;
    Vec wrong_current(run.circuit.unknowns);
    for (int n : run.circuit.node_of) {
        double now = a * lane.Q[n];
        for (int j = 1; j <= Formula::depth; j++) {
            if (lane.formula.q[j] == 0 && lane.formula.i[j] == 0) continue;
            now += lane.formula.q[j] * past(j).Q[n] + lane.formula.i[j] * past(j).I[n];
        }
        const double b = (lane.Q[n] - one.Q[n]) / h;
        double third;                                   // the third divided difference of the charge
        if (behind_one) third = first * (now - one.I[n]) / (2 * h * h);
        else {
            const double before = (one.Q[n] - two.Q[n]) / h1, high = (b - before) / (h + h1);
            // What flows into a node does not jump at a corner: its current there stands in for a fourth point.
            if (behind_two) third = (high - (before - two.I[n]) / h1) / (h + h1);
            else third = (high - (before - (two.Q[n] - three.Q[n]) / h2) / (h1 + h2)) / (h + h1 + h2);
        }
        const double current = .5 * h * h * h * third * a;
        wrong_current[run.circuit.unknown_of[n]] = current;
        const int own = run.circuit.pattern.find(n, n);
        if (!whole) worst = std::max(worst, std::fabs(current) / (a * lane.C[own] + lane.G[own]));
    }
    if (whole) {
        run.solve(lane, wrong_current);
        for (double v : wrong_current) worst = std::max(worst, std::fabs(v));
    }
    return worst > 0 ? h * std::cbrt(volts / worst) : 1e300;
}

// The charge current into every node at this iterate. In a window the lanes before this one are still moving: each leaves
// its own here for the lane behind it.
void keep_currents(const Run& run, Lane& lane, const Past& past) {
    for (int n = 0; n < run.circuit.nodes; n++) lane.I[n] = lane.formula.a * lane.Q[n];
    for (int j = 1; j <= Formula::depth; j++) {
        const double q = lane.formula.q[j], i = lane.formula.i[j];
        if (q == 0 && i == 0) continue;
        const Point& p = past(j);
        for (int n = 0; n < run.circuit.nodes; n++) lane.I[n] += q * p.Q[n] + i * p.I[n];
    }
}

} // namespace

IDEA(by_volts, "c-volts") {
    const double cut = run.option("cut", .3), g = run.option("growth", 3), first = run.option("first", 1), cap = run.option("cap", 5), safety = run.option("safety", .85), refuse_at = run.option("refuse", 1.25);
    const bool whole = run.option("whole", 1);
    const double volts = 1e-3 * run.option("millivolts", 2) * run.tolerance.rel / 1e-3;
    auto capped = std::make_shared<bool>(false);
    run.hooks.propose.replace(idea, [=](Run& run, Clock& c) {
        if (!*capped) { run.longest_step *= cap; *capped = true; }
        const Vec& breaks = run.breakpoints;
        const int last = breaks.size() - 1;
        Step step;
        step.limit = c.next_step >= run.longest_step ? Limit::cap : c.limit;
        c.next_step = std::min(c.next_step, run.longest_step);
        while (c.breakpoint < last && c.time > breaks[c.breakpoint] && !nearly_equal(c.time, breaks[c.breakpoint])) c.breakpoint++;
        const bool landed = nearly_equal(c.time, breaks[c.breakpoint]) || breaks[c.breakpoint] - c.time <= run.least_step;
        if (landed && !(c.limit == Limit::error)) {     // a step refused behind a corner is not cut again
            c.order = c.first ? 1 : 2;
            c.next_step = (c.first ? .01 : cut) * std::min(c.saved_step, run.longest_step);
            step.limit = Limit::breakpoint;
        }
        while (c.breakpoint < last && (breaks[c.breakpoint] <= c.time + run.breakpoint_gap || nearly_equal(breaks[c.breakpoint], c.time)) && breaks[c.breakpoint] < run.end)
            c.breakpoint++;
        const double left = breaks[c.breakpoint] - c.time;
        if (c.next_step > left) { c.saved_step = c.next_step; c.next_step = left; step.limit = Limit::breakpoint; }
        else if (1.6 * c.next_step > left) { c.saved_step = c.next_step; c.next_step = .5 * left; step.limit = Limit::breakpoint; }
        step.h = c.next_step;
        step.order = c.order;
        return step;
    });
    run.hooks.judge.replace(idea, [=](Run& run, Clock& c, const Step& step, const Bound& bound) {
        const double h = step.h;
        if (c.first) { c.first = false; c.time += h; return true; }
        c.limit = Limit::error;
        if (bound.second * refuse_at < h) { c.next_step = safety * bound.second; return false; }
        const double next = std::min(g * h, safety * bound.second);
        c.order = 2;
        if (next == g * h) c.limit = Limit::growth;
        c.time += h;
        if (is_corner(run, c.time)) c.limit = Limit::growth;   // the landing is what holds the next step, not the error
        c.next_step = next;
        return true;
    });
    run.hooks.bound.replace(idea, [=](Run& run, Lane& lane, const Past& past) {
        keep_currents(run, lane, past);
        lane.bound.first = lane.bound.second = step_for(run, lane, past, volts, first, whole);
        run.count.step_charges += run.circuit.unknowns;
    });
}
