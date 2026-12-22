// idea: r2-B5
// name: TR-BDF2
// changes: a step is a trapezoid stage to t + gamma h and a BDF2 stage to t + h, bounded by an embedded estimate; no
//          restart after a breakpoint
// class: approximate (another integrator)
// bench: tran
// hooks: propose, judge, bound, formula, predict
// term: steps
// options: corner=0: as the core has it (DECISIONS T10). corner=1: the step that starts on a breakpoint takes its first
//          stage by backward Euler, since a gate at a source sees its charge current jump at the corner; without it the
//          steps after a corner are rejected again and again (312 of 760 attempts on logic_100)
// kill: under 1.5x fewer steps at equal error on the truncation group, or over 1.36x the iterations
// kill-if: at_equal_error("truncation", "steps") < 1.5 or at_equal_error("truncation", "iterations") < 0.73
// record: 1.53 to 1.91x fewer steps for 1.01 to 1.36x the iterations at equal error, on pulse trains (DECISIONS T11)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

static const double gamma_ = 2 - std::sqrt(2.);

static const Point& accepted(const Past& past, int which) {   // the which-th point back that is no stage
    for (int back = 1;; back++) if (!past(back).stage && --which == 0) return past(back);
}

IDEA(trbdf2, "r2-B5") {
    run.hooks.propose.replace(idea, [](Run& run, Clock& c) {
        const Vec& breaks = run.breakpoints;
        const int last = breaks.size() - 1;
        Step step;
        step.stages = 2;
        const bool on_corner = !c.first && nearly_equal(c.time, breaks[c.breakpoint]);
        step.order = 2;
        if (on_corner) c.next_step = c.saved_step;   // landed: go on as before the cut
        while (c.breakpoint < last && breaks[c.breakpoint] <= c.time + run.breakpoint_gap) c.breakpoint++;
        step.limit = c.next_step >= run.longest_step ? Limit::cap : c.limit;
        c.next_step = std::min(c.next_step, run.longest_step);
        if (c.time + c.next_step >= breaks[c.breakpoint] - run.breakpoint_gap) {
            c.saved_step = c.next_step;
            c.next_step = breaks[c.breakpoint] - c.time;
            step.limit = Limit::breakpoint;
        }
        step.h = c.next_step;
        if (run.option("corner", 0) && (on_corner || c.first)) step.order = 1;
        return step;
    });
    run.hooks.judge.replace(idea, [](Run&, Clock& c, const Step& step, const Bound& bound) {
        const bool good = c.first || bound.second >= .9 * step.h;
        c.limit = bound.second >= 2 * step.h ? Limit::growth : Limit::error;
        c.next_step = std::min(bound.second, 2 * step.h);
        if (good) { c.time += step.h; c.first = false; }
        return good;
    });
    run.hooks.formula.replace(idea, [](Run&, Lane& lane, const Past&) {
        const double g = gamma_, h = lane.step.h;
        const bool euler = lane.step.order == 1 && lane.stage_index == 0;
        lane.formula = {};
        lane.formula.a = (euler ? 1 : 2) / (g * h);
        if (lane.stage_index == 0) {
            lane.formula.q[1] = -lane.formula.a;
            lane.formula.i[1] = euler ? 0 : -1;
            lane.time = lane.before.time + g * h;
            lane.h = g * h;
        } else {
            lane.formula.q[1] = -1 / (g * (1 - g) * h);
            lane.formula.q[2] = (1 - g) / (g * h);
            lane.time = lane.before.time + h;
            lane.h = (1 - g) * h;
        }
    });
    run.hooks.predict.replace(idea, [](Run&, Lane& lane, const Past& past) {
        // The first stage along the last two accepted points, the second along the step's start and its first stage.
        const Point& one = lane.stage_index == 0 ? accepted(past, 1) : past(1);
        const Point& two = lane.stage_index == 0 ? accepted(past, 2) : past(2);
        const double slope = one.time > two.time ? (lane.time - one.time) / (one.time - two.time) : 0;
        for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] = one.x[n] + slope * (one.x[n] - two.x[n]);
        lane.device = past(1).device;
    });
    run.hooks.bound.replace(idea, [](Run& run, Lane& lane, const Past& past) {
        if (lane.stage_index == 0) { lane.bound = {}; return; }
        const double g = gamma_, h = lane.step.h, k = (-3 * g * g + 4 * g - 2) / (12 * (2 - g));
        const Tolerances& t = run.tolerance;
        const Point &stage = past(1), &start = past(2);
        const Vec& begun = lane.step.order == 1 ? stage.current : start.current;   // the current just after a corner
        double least = 1e300;
        for (size_t s = 0; s < lane.charge.size(); s++) {
            const double estimate = 2 * k * h * (begun[s] / g - stage.current[s] / (g * (1 - g)) + lane.current[s] / (1 - g));
            const double by_current = t.current + t.rel * std::max(std::fabs(lane.current[s]), std::fabs(begun[s]));
            const double by_charge = t.rel * std::max(std::max(std::fabs(lane.charge[s]), std::fabs(start.charge[s])), t.charge) / h;
            least = std::min(least, h * std::cbrt(t.truncation * std::max(by_current, by_charge) / std::max(t.current, std::fabs(estimate) / h)));
        }
        lane.bound.first = lane.bound.second = least;
        run.count.step_charges += lane.charge.size();
    });
}
