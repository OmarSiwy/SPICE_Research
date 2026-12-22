// idea: D-6.2
// name: P3, the residual-confirmed step
// changes: from the second iterate on, the devices give their currents and charges alone; if the current left over at
//          every node is under `reltol` of what flows there, the point is accepted without a factor or a solve, else it
//          is evaluated in full. The full rule holds after the operating point and after corners
// class: approximate (its own accuracy number)
// bench: tran
// hooks: evaluate (wraps), accept (wraps)
// term: factors
// options: left=0.1: the share of ngspice's tolerance that may be left over
// kill: under 1.4x fewer factors at equal error on the busy group or on logic_10k (ES-C2 gives that by solving on the
//       held factor, with ngspice's own test), or an error over 1.5 of ngspice's on a gain case
// kill-if: at_equal_error("busy", "factors") < 1.4 or at_equal_error("logic_10k", "factors") < 1.4 or error_ratio("gain") > 1.5
// record: 0.81 to 0.93 of the evaluation cost on toys; ESpice lost an operating point to the same shape
//
// The engine solves before it asks for the verdict. Where the residual decides, that solve is not used and its count is
// taken back.
#include "publish.hpp"
#include <algorithm>
#include <cmath>

IDEA(residual, "D-6.2") {
    const double left = run.option("left", .1);
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            lane.values_only = lane.iterations >= 1 && lane.evaluated && !lane.full_next && !after_corner(run, lane);
            inner(run, lane);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            if (!lane.values_only) return inner(run, lane);
            const Circuit& c = run.circuit;
            const Tolerances& t = run.tolerance;
            run.count.solves--;
            run.count.solve_entries -= lane.solved;
            lane.solved = 0;
            Vec over(c.nodes), through(c.nodes, t.current / t.rel);
            const double a = lane.formula.a;
            for (int n = 0; n < c.nodes; n++) over[n] = lane.static_current[n] + lane.I[n] + a * lane.shift[n];
            for (size_t i = 0; i < c.devices.size(); i++)
                for (int r = 0; r < 4; r++) through[c.devices[i].node[r]] = std::max(through[c.devices[i].node[r]], std::fabs(lane.device[i].model.f[r]));
            for (const auto& e : c.resistors) {
                const double u = std::fabs(lane.x[e.a] - lane.x[e.b]) / e.value;
                through[e.a] = std::max(through[e.a], u); through[e.b] = std::max(through[e.b], u);
            }
            for (int n = 0; n < c.nodes; n++) through[n] = std::max(through[n], std::fabs(lane.I[n]));
            bool good = !lane.limited;
            for (int n : c.node_of) if (!(std::fabs(over[n]) <= left * t.rel * through[n])) { good = false; break; }
            if (good) { run.count.notes["accepted_on_residual"]++; return Answer::accept; }
            run.count.notes["evaluated_again"]++;
            return Answer::again;
        };
    });
}
