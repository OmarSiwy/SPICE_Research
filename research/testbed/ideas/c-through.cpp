// idea: c-through
// name: Through a corner without a restart, with an estimate that holds there (c-corner repaired)
// changes: as c-corner, but the two steps after a corner are tested too. What flows into a node does not jump at a corner,
//          so its charge current just before the corner is the one just after: with it, two steps after a corner hold a
//          third difference, and the first step is held by the change of that current. A step may also end where a
//          transistor's terminal has moved `most` volts (RS-Volt)
// class: approximate (another grid)
// bench: tran
// hooks: propose, judge, bound (wraps)
// term: steps
// options: cut=0.3 growth=3 first=1 most=0 (no bound on volts)
// kill: under 1.2x fewer iterations at equal error on logic_1k, or a loss on any group of quiet, busy, edges, free
// kill-if: at_equal_error("logic_1k", "iterations") < 1.2 or min(at_equal_error("quiet", "iterations"), at_equal_error("busy", "iterations"), at_equal_error("edges", "iterations"), at_equal_error("free", "iterations")) < 0.98
// record: c-corner at cut 0.3: 1.43 on logic_1k and 1.46 on the busy group, but 0.72 where a wire answers a corner (this campaign)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

namespace {

bool is_corner(const Run& run, double time) {
    const Vec& breaks = run.breakpoints;
    auto at = std::lower_bound(breaks.begin(), breaks.end(), time - run.breakpoint_gap);
    return at != breaks.end() && std::fabs(*at - time) <= run.breakpoint_gap;
}

// The truncation test of ngspice on the charge and the charge current of whole nodes, for the steps next to a corner.
double beside_corner(const Run& run, const Lane& lane, const Past& past, bool second, double first) {
    const Tolerances& t = run.tolerance;
    const Point &one = past(1), &two = past(2);
    const double h = lane.h, h1 = one.h;
    double least = 1e300;
    for (int n : run.circuit.node_of) {
        double now = lane.formula.a * lane.Q[n];
        for (int j = 1; j <= Formula::depth; j++) {
            if (lane.formula.q[j] == 0 && lane.formula.i[j] == 0) continue;
            now += lane.formula.q[j] * past(j).Q[n] + lane.formula.i[j] * past(j).I[n];
        }
        const double current = t.current + t.rel * std::max(std::fabs(now), std::fabs(one.I[n]));
        const double charge = t.rel * std::max(std::max(std::fabs(lane.Q[n]), std::fabs(one.Q[n])), t.charge) / h;
        const double tolerance = t.truncation * std::max(current, charge);
        double third;                                   // the third divided difference of the charge
        if (second) {                                   // corner = two: its charge, its current, and two charges behind it
            const double a = (one.Q[n] - two.Q[n]) / h1, b = (lane.Q[n] - one.Q[n]) / h;
            const double low = (a - two.I[n]) / h1, high = (b - a) / (h + h1);
            third = (high - low) / (h + h1);
        } else third = first * (now - one.I[n]) / (2 * h * h);   // corner = one: as if the second difference were all new
        least = std::min(least, std::sqrt(tolerance / std::max(t.current, .08333333333 * std::fabs(third))));
    }
    return least;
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

IDEA(through, "c-through") {
    const double cut = run.option("cut", .3), g = run.option("growth", 3), first = run.option("first", 1), most = run.option("most", 0);
    run.hooks.propose.replace(idea, [=](Run& run, Clock& c) {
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
        double next = std::min(g * h, bound.at(c.order));
        c.limit = Limit::error;
        if (next <= .9 * h) { c.next_step = next; return false; }
        if (c.order == 1) { next = std::min(g * h, bound.second); c.order = next <= 1.05 * h ? 1 : 2; }
        if (next == g * h) c.limit = Limit::growth;
        c.time += h;
        if (is_corner(run, c.time)) c.limit = Limit::growth;   // the landing is what holds the next step, not the error
        c.next_step = next;
        return true;
    });
    run.hooks.bound.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            keep_currents(run, lane, past);
            if (is_corner(run, past(1).time)) lane.bound.first = lane.bound.second = beside_corner(run, lane, past, false, first);
            else if (is_corner(run, past(2).time)) lane.bound.first = lane.bound.second = beside_corner(run, lane, past, true, first);
            if (most <= 0) return;
            double moved = 1e-30;
            for (const Device& device : run.circuit.devices)
                for (int n : device.node) moved = std::max(moved, std::fabs(lane.x[n] + lane.dx[n] - past(1).x[n]));
            lane.bound.first = std::min(lane.bound.first, lane.h * most / moved);
            lane.bound.second = std::min(lane.bound.second, lane.h * most / moved);
        };
    });
}
