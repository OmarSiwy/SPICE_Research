// idea: ce-publish
// name: Publish the point after the last update
// changes: ngspice accepts a step when its last update is small, and keeps the point before that update. This keeps the
//          point after it: voltages plus the update, charges and charge currents moved along the linear models of the last
//          evaluation. No evaluation, no factor, no solve; the update is already there. Newton's error falls from
//          first to second order in the last update
// class: no worse (a smaller Newton error on the same grid)
// bench: tran
// hooks: accept (wraps)
// term: iterations
// kill: an added error over 0.5 of ngspice's own, worst or rms, on any case of gain and attack; or, with r5w-W at width 8 or 16, an
//       added error over its limit on any case
#include "../engine/run.hpp"
#include <algorithm>

IDEA(publish, "ce-publish") {
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer != Answer::accept) return answer;
            const Vec charge = lane.Q;
            for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] += lane.dx[n];
            std::fill(lane.dx.begin(), lane.dx.end(), 0);
            for (size_t i = 0; i < lane.device.size(); i++) for (int k = 0; k < 4; k++) lane.device[i].point[k] = lane.x[run.circuit.devices[i].node[k]];
            run.hooks.assemble(run, lane);                      // currents and charges at the new point; the engine makes the sites' currents
            for (size_t n = 0; n < charge.size(); n++) lane.I[n] += lane.formula.a * (lane.Q[n] - charge[n]);
            return answer;
        };
    });
}
