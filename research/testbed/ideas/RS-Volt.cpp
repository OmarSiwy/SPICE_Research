// idea: RS-Volt
// name: Bound the voltage a device may move in a step
// changes: a step in which a transistor's terminal moves by more than `most` volts is bounded as truncation bounds it: the
//          step is cut in proportion, and refused when that is under nine tenths of it
// class: approximate (another grid)
// bench: tran
// hooks: bound (wraps)
// term: steps
// options: most=0.4
// kill: no circuit of the busy or the big group on which it saves 1.05x of the iterations at equal error
// kill-if: max(at_equal_error("sram_100", "iterations"), at_equal_error("logic_100", "iterations"), at_equal_error("ring_100", "iterations"), at_equal_error("sampler_100", "iterations"), at_equal_error("logic_10k", "iterations")) < 1.05
// record: RSpice's rule at 0.4 V; sram_100 is 67 mV from the fine run at ngspice's defaults
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

IDEA(volts_a_step, "RS-Volt") {
    const double most = run.option("most", .4);
    run.hooks.bound.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            const Point& before = past(1);
            double moved = 0;
            for (const Device& device : run.circuit.devices)
                for (int n : device.node) moved = std::max(moved, std::fabs(lane.x[n] + lane.dx[n] - before.x[n]));
            if (moved <= 0) return;
            const double allowed = lane.h * most / moved;
            if (allowed < lane.bound.second) run.count.notes["bounded_by_volts"]++;
            lane.bound.first = std::min(lane.bound.first, allowed);
            lane.bound.second = std::min(lane.bound.second, allowed);
        };
    });
}
