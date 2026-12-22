// idea: ES-C3
// name: One solve a step for a circuit without devices
// changes: with no transistor the first solve of a step is exact: the point is moved there, its charges are formed as the
//          second iteration would form them, and the step is accepted without a second factor and solve
// class: bitwise
// bench: tran
// hooks: accept (wraps)
// term: solves
// kill: one bit of difference anywhere, or under 1.9x fewer solves on the device-free group
// kill-if: not same_bits("free") or saving("free", "solves") < 1.9
// record: 1.37 to 2x argued in ESpice, never timed
#include "../engine/run.hpp"

IDEA(one_solve, "ES-C3") {
    if (!run.circuit.devices.empty()) return;
    run.hooks.accept.wrap([](auto) {
        return [](Run& run, Lane& lane) {
            for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] += lane.dx[n];
            run.hooks.assemble(run, lane);
            // The node currents again in the order the second iteration adds them, for the same bits.
            const Past past{run, size_t(&lane - run.window.data())};
            for (size_t n = 0; n < lane.I.size(); n++) lane.I[n] = lane.formula.a * lane.Q[n];
            for (int j = 1; j <= Formula::depth; j++) {
                const double q = lane.formula.q[j], i = lane.formula.i[j];
                if (q == 0 && i == 0) continue;
                for (size_t n = 0; n < lane.I.size(); n++) lane.I[n] += q * past(j).Q[n] + i * past(j).I[n];
            }
            return Answer::accept;
        };
    });
}
