// idea: ci-log
// name: Not an idea: writes the step and the order of every accepted lane
// changes: nothing
// class: bitwise
// bench: tran
// hooks: accept (wraps)
// term: iterations
// options: grid=<file>
// kill: one bit of difference
// kill-if: not same_bits("quiet", "busy")
//
// Beside it `ci-converged`, which takes such a file and solves the same steps until the updates are rounding: the
// solution an idea on that grid should have found. research/campaign/iterations/classes.py uses the two.
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

IDEA(log_grid, "ci-log") {
    FILE* file = std::fopen(run.options["grid"].c_str(), "w");
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer == Answer::accept) { std::fprintf(file, "%.17g %.17g %d\n", lane.time, lane.step.h, lane.step.order); std::fflush(file); }
            return answer;
        };
    });
}

IDEA(converged, "ci-converged") {
    auto steps = std::make_shared<std::vector<Step>>();
    FILE* file = std::fopen(run.options["grid"].c_str(), "r");
    if (!file) refuse("ci-converged needs grid=<file>");
    double time;
    for (Step s; std::fscanf(file, "%lf %lf %d", &time, &s.h, &s.order) == 3;) steps->push_back(s);
    std::fclose(file);
    run.hooks.propose.replace(idea, [=](Run& run, Clock&) {
        if (run.count.steps >= (long)steps->size()) refuse("the grid ends early");
        return (*steps)[run.count.steps];
    });
    run.hooks.judge.replace(idea, [](Run&, Clock& c, const Step& step, const Bound&) { c.first = false; c.time += step.h; c.next_step = step.h; return true; });
    auto before = std::make_shared<double>(0);
    run.hooks.accept.replace(idea, [=](Run& run, Lane& lane) {
        const bool stands = lane.iterations > 2 && lane.worst < 1e-3 && lane.worst > .3 * *before;   // rounding: it shrinks no more
        *before = lane.worst;
        if (!lane.limited && lane.iterations > 1 && (lane.worst < 1e-8 || stands)) return Answer::accept;
        if (lane.iterations > 90) { run.count.notes["not_converged_points"]++; return Answer::accept; }
        return Answer::iterate;
    });
}
