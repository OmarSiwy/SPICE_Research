// idea: RQ-38
// name: Transient on a stiff supply mesh: the core's own test for "a limit moved this iterate", in ngspice's loop
// changes: an iterate is refused when VerA's limit returns a point one rounding away from the iterate. The core compares
//          the two bit for bit (assembly.limitedLanes); VerA rebuilds the bulk's voltage as d + (b - d) when a
//          transistor conducts backwards, which is not b again unless d or b is 0
// class: tolerance (a diagnosis, not a proposal: it exists to be refused)
// bench: tran
// hooks: evaluate (wraps)
// term: iterations
// kill: the diagnosis is wrong if the 4 by 4 mesh completes with this rule
// kill-if: saving("mesh_16", "steps") > 0
// record: request 38: the core fails after 405 iterations from 4 by 4 cells up; ngspice was never asked
#include "../engine/run.hpp"

IDEA(one_rounding, "RQ-38") {
    run.hooks.evaluate.wrap([](auto inner) {
        return [=](Run& run, Lane& lane) {
            inner(run, lane);
            for (const Device& device : run.circuit.devices) {
                volatile const double d = lane.x[device.node[0]], s = lane.x[device.node[2]], b = lane.x[device.node[3]];
                volatile const double from = device.sign * (d - s) >= 0 ? s : d;
                volatile const double across = b - from;
                volatile const double rebuilt = from + across;
                if (rebuilt != b) { lane.limited = true; run.count.notes["refused_for_a_rounding"]++; }
            }
        };
    });
}
