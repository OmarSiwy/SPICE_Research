// idea: r5t-C7
// name: Accept after one iterate where the curvature says the second would not move
// changes: after a step's first solve, the change of every device's partials since the last step, scaled to the update,
//          gives the part of the current the linear model misses; one solve on the same factor turns it into the second
//          update, and where that is under `skip` tolerances the step is accepted as it stands. The other steps run on
// class: approximate (its own accuracy number)
// bench: tran
// hooks: accept (wraps), evaluate (wraps)
// term: factors
// options: skip=0.1: the predicted next update, in ngspice's tolerances. every=1: ask after any iterate, with the change of
//          the partials since the iterate before (0: after the first alone). signed=1: the devices' misses may cancel at a
//          node (0: their sizes add). The first run, killed at 1.15x on the busy group, was every=0 signed=0
// kill: under 1.3x fewer factors at equal error on the quiet, the busy or the gain group (the line of the verdict, with
//       the high-gain circuits added), or an error over 1.5 of ngspice's on a gain case at the defaults
// kill-if: at_equal_error("quiet", "factors") < 1.3 or at_equal_error("busy", "factors") < 1.3 or at_equal_error("gain", "factors") < 1.3 or error_ratio("gain") > 1.5
// record: the second update is 0.018 of the tolerance in the median on tran_post_200 and 1.14 on the chains (r5 timeloop)
#include "publish.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

IDEA(curvature, "r5t-C7") {
    auto old = std::make_shared<std::vector<DeviceState>>();     // the models of the step before
    const double skip = run.option("skip", .1);
    const bool polish = run.option("polish", 1);                 // as in ci-rate
    const bool every = run.option("every", 1), with_sign = run.option("signed", 1);
    if (run.hooks.window(run) > 1) refuse("r5t-C7 is written for one lane");
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) { if (lane.iterations == 0 || every) *old = lane.device; inner(run, lane); };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer == Answer::accept && polish) { take_update(run, lane); return answer; }
            if (answer == Answer::accept || (lane.iterations > 1 && !every) || lane.limited || lane.before.first) return answer;
            const Circuit& c = run.circuit;
            const Tolerances& t = run.tolerance;
            Vec missed(c.nodes, 0);
            for (size_t i = 0; i < c.devices.size(); i++) {
                const Linear &now = lane.device[i].model, &then = (*old)[i].model;
                double dx[4], move = 0, came = 0;
                for (int k = 0; k < 4; k++) {
                    dx[k] = lane.x[c.devices[i].node[k]] + lane.dx[c.devices[i].node[k]] - now.at[k];
                    move = std::max(move, std::fabs(dx[k]));
                    came = std::max(came, std::fabs(now.at[k] - then.at[k]));
                }
                if (move <= t.volt) continue;
                if (came < .1 * move) return answer;             // it stood still until now: nothing to judge by
                const double scale = .5 * move / came;
                for (int r = 0; r < 4; r++) {
                    double f = 0;
                    for (int k = 0; k < 4; k++) f += (now.g[4 * r + k] - then.g[4 * r + k] + lane.formula.a * (now.c[4 * r + k] - then.c[4 * r + k])) * dx[k];
                    missed[c.devices[i].node[r]] += scale * (with_sign ? f : std::fabs(f));
                }
            }
            Vec y(c.unknowns);
            for (int u = 0; u < c.unknowns; u++) y[u] = missed[c.node_of[u]];
            run.solve(lane, y);
            double worst = 0;
            for (int u = 0; u < c.unknowns; u++) {
                const int n = c.node_of[u];
                worst = std::max(worst, std::fabs(y[u]) / (t.rel * std::max(std::fabs(lane.x[n] + lane.dx[n]), std::fabs(lane.x[n])) + t.volt));
            }
            if (!(worst <= skip)) { run.count.notes["asked_in_vain"]++; return answer; }
            take_update(run, lane);
            run.count.notes["skipped"]++;
            return Answer::accept;
        };
    });
}
