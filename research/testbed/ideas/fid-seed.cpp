// idea: fid-seed
// name: What the junction start is worth: the same Newton from zero volts
// changes: the operating point starts with every node at zero (nodesets and sources at their values) and no device seeded,
//          as the core did, in place of ngspice's cold start (MODEINITJCT). If that fails, ngspice's way follows. The
//          idea (D-L8, V21, RQ-29 are the same one) is what ngspice has: it is worth this run's iterations over ngspice's
// class: tolerance
// bench: op
// hooks: start
// term: iterations
// kill: the junction start is worth nothing if starting from zero takes no more iterations than ngspice in the mean of the
//       group and fails nowhere
// kill-if: saving("op", "iterations") >= 1
// record: 8 against 298 iterations on a 200-stage MOS1 chain
#include "../engine/run.hpp"
#include <algorithm>

IDEA(from_zero, "fid-seed") {
    run.hooks.start.replace(idea, [](Run& run, Lane& lane) {
        std::fill(lane.x.begin(), lane.x.end(), 0);
        for (size_t s = 0; s < run.circuit.sources.size(); s++) lane.x[run.circuit.sources[s].node] = run.source_at(s, 0);
        for (const Nodeset& set : run.circuit.nodesets) lane.x[set.node] = set.volts;
        return true;
    });
}
