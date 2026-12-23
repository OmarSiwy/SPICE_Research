// idea: r5t-R1
// name: First-order replay
// changes: a device whose terminals moved at most vntol since its last evaluation keeps its linear model
// class: tolerance
// bench: tran, dc
// hooks: evaluate
// term: evaluations
// kill: under 1.3x fewer evaluations on random logic of 1,000 transistors (r5 timeloop), or any change of steps or iterations on a transient case
// kill-if: saving("logic_1k", "evaluations") < 1.3 or not same_counts("quiet", "busy")
// record: 16,904 of 58,900 evaluations left on tran_chain_100 and 5,274 of 95,200 on tran_post_200 (r5 small, section 2)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

IDEA(replay, "r5t-R1") {
    run.hooks.evaluate.replace(idea, [](Run& run, Lane& lane) {
        const double threshold = run.option("replay_threshold", run.tolerance.volt);
        Ints awake;
        std::vector<std::array<double, 4>> points;
        for (size_t i = 0; i < lane.device.size(); i++) {
            std::array<double, 4> point;
            const bool limited = run.device_point(lane, i, point);
            DeviceState& device = lane.device[i];
            const double* at = device.model.at;
            double move = 0;
            for (int k = 0; k < 4; k++) move = std::max(move, std::fabs(point[k] - at[k]));
            // The charges have a kink at Vds = 0, where every resting transistor sits.
            const bool crossed = (point[0] >= point[2]) != (at[0] >= at[2]);
            if (!limited && !crossed && !lane.full_next && move <= threshold) { std::copy(point.begin(), point.end(), device.point); continue; }
            awake.push_back(i);
            points.push_back(point);
        }
        run.evaluate_devices(lane, awake, points);
        run.count.tests += lane.device.size();
        lane.tested_devices += lane.device.size();
        run.count.bytes += 64. * lane.device.size();
    });
}
