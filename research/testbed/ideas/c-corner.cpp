// idea: c-corner
// name: Through a corner without a restart (the reopening of NG-Restart, under the trapezoid)
// changes: a node's capacitor currents sum to what flows into it, which a corner of a source does not move, so the
//          trapezoid may cross a corner at second order. After a corner the step is `cut` of the step before the landing,
//          and the truncation test reads only points behind the corner
// class: approximate (another grid)
// bench: tran
// hooks: propose, judge, bound (wraps)
// term: steps
// options: cut=0.3 growth=3 order=2
// kill: under 1.2x fewer iterations at equal error on logic_1k and on the edges group, at the best cut of 0.1, 0.3 and 1
// kill-if: at_equal_error("large", "iterations") < 1.2 or at_equal_error("edges", "iterations") < 1.2
// record: ngspice spends 5.6 steps a corner (round 4, oracle)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

namespace {

bool is_corner(const Run& run, double time) {
    const Vec& breaks = run.breakpoints;
    auto at = std::lower_bound(breaks.begin(), breaks.end(), time - run.breakpoint_gap);
    return at != breaks.end() && std::fabs(*at - time) <= run.breakpoint_gap;
}

} // namespace

IDEA(through_a_corner, "c-corner") {
    const double cut = run.option("cut", .3), g = run.option("growth", 3);
    const int order = run.option("order", 2);
    run.hooks.propose.replace(idea, [=](Run& run, Clock& c) {
        const Vec& breaks = run.breakpoints;
        const int last = breaks.size() - 1;
        Step step;
        step.limit = c.next_step >= run.longest_step ? Limit::cap : c.limit;
        c.next_step = std::min(c.next_step, run.longest_step);
        while (c.breakpoint < last && c.time > breaks[c.breakpoint] && !nearly_equal(c.time, breaks[c.breakpoint])) c.breakpoint++;
        if (nearly_equal(c.time, breaks[c.breakpoint]) || breaks[c.breakpoint] - c.time <= run.least_step) {
            c.order = c.first ? 1 : order;
            const double restart = (c.first ? .01 : cut) * std::min(c.saved_step, run.longest_step);
            if (restart < c.next_step || !c.first) { c.next_step = restart; step.limit = Limit::breakpoint; }
        }
        while (c.breakpoint < last && (breaks[c.breakpoint] <= c.time + run.breakpoint_gap || nearly_equal(breaks[c.breakpoint], c.time)) && breaks[c.breakpoint] < run.end)
            c.breakpoint++;
        if (c.time + c.next_step > breaks[c.breakpoint]) {
            c.saved_step = c.next_step;
            c.next_step = breaks[c.breakpoint] - c.time;
            step.limit = Limit::breakpoint;
        } else if (c.time + 1.6 * c.next_step > breaks[c.breakpoint]) {
            // Two steps of a like length to the corner, not a long one and a sliver.
            c.saved_step = c.next_step;
            c.next_step = .5 * (breaks[c.breakpoint] - c.time);
            step.limit = Limit::breakpoint;
        }
        step.h = c.next_step;
        step.order = c.order;
        return step;
    });
    run.hooks.judge.replace(idea, [=](Run&, Clock& c, const Step& step, const Bound& bound) {
        const double h = step.h;
        if (c.first) { c.first = false; c.time += h; return true; }
        double next = std::min(g * h, bound.at(c.order));
        c.limit = Limit::error;
        if (next <= .9 * h) { c.next_step = next; return false; }
        if (c.order == 1) { next = std::min(g * h, bound.second); c.order = next <= 1.05 * h ? 1 : 2; }
        if (next == g * h) c.limit = Limit::growth;
        c.time += h;
        c.next_step = next;
        return true;
    });
    run.hooks.bound.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            // A third difference needs four points behind the corner. With three, the second difference bounds the step as
            // it bounds backward Euler's; with two there is nothing to read.
            if (is_corner(run, past(1).time)) lane.bound = {};
            else if (is_corner(run, past(2).time)) lane.bound.second = std::max(lane.bound.second, lane.bound.first);
        };
    });
}
