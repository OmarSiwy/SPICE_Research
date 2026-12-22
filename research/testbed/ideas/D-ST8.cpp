// idea: D-ST8
// name: Warm sweep points with no slope
// changes: a sweep point starts at the solution of the one before, not on the line through the last two
// class: tolerance
// bench: dc
// hooks: sweep_predict
// term: iterations
// kill: more iterations than ngspice's line on either sweep, or an answer over ngspice's tolerance
// kill-if: least_saving("sweep", "iterations") < 1 or error_ratio("sweep") > 1
// record: the slope saved 0.02 iterations a point and moved answers by 0.95 of the bound (core)
#include "../engine/run.hpp"

IDEA(no_slope, "D-ST8") {
    run.hooks.sweep_predict.replace(idea, [](Run&, Lane& lane, const std::deque<Vec>& earlier) { lane.x = earlier[0]; });
}
