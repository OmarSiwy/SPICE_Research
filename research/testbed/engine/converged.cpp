// The converged solution on a run's own grid: the judge of ideas that keep ngspice's grid (README.md, "Added error").
#include "run.hpp"
#include <algorithm>
#include <cmath>

bool converged_on_grid(const Run& run, const Vec& start, std::vector<Point>& points) {
    const std::vector<Point>& grid = run.published;
    if (grid.empty() || run.hooks.transient.call) return false;         // a loop of its own may use formulas of its own
    for (const Point& p : grid) if (p.stages != 1 || p.order > 2) return false;

    Run twin;
    twin.circuit = run.circuit;
    ngspice_hooks(twin);
    twin.options = {{"longest_step_scale", run.options.count("longest_step_scale") ? run.options.at("longest_step_scale") : "1"}};
    const std::string judge = "converged";
    size_t at = 0;
    bool failed = false;
    double least = 1e300;
    twin.hooks.propose.replace(judge, [&](Run& r, Clock& c) {
        const Point& p = grid[std::min(at, grid.size() - 1)];
        c.next_step = p.h;
        if (at + 1 == grid.size()) c.next_step = std::max(p.h, r.end - c.time);   // the loop ends on `end` whatever the sum rounds to
        return Step{c.next_step, p.order, 1, Limit::cap};
    });
    twin.hooks.judge.replace(judge, [&](Run&, Clock& c, const Step& step, const Bound&) {
        c.time += step.h;
        c.first = false;
        at++;
        least = 1e300;
        return true;
    });
    twin.hooks.bound.replace(judge, [](Run&, Lane&, const Past&) {});
    twin.hooks.accept.replace(judge, [&](Run&, Lane& lane) {
        double update = 0;
        for (double d : lane.dx) update = std::max(update, std::fabs(d));
        // To rounding: under 1e-12 V, or no longer falling once under 1e-9 V.
        const bool done = !lane.limited && lane.iterations >= 2 && (update <= 1e-12 || (update <= 1e-9 && update > .5 * least));
        least = lane.limited ? 1e300 : std::min(least, update);
        if (!done && lane.iterations > 60) { failed = failed || update > 1e-9; return Answer::accept; }
        return done ? Answer::accept : Answer::iterate;
    });
    twin.prepare();
    run_transient(twin, start);
    if (failed || twin.published.size() != grid.size()) return false;
    points = std::move(twin.published);
    return true;
}
