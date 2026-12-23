// idea: D-SC4
// name: The core's stricter acceptance: refuse an iterate in which any device was limited
// changes: ngspice accepts an iterate whose gate or drain voltage was limited (fetlim, limvds) and refuses only a limited
//          junction. This refuses both, as the core does. What it costs is what the idea D-SC4 (follow ngspice) would save
// class: exact
// bench: tran, op, dc
// hooks: evaluate (wraps), accept (wraps)
// term: iterations
// kill: the idea D-SC4 is dead if this costs under 1% of the iterations in the mean of every group; the ratio to read is
//       ngspice's iterations over this
// kill-if: saving("busy", "iterations") > 0.99 and saving("quiet", "iterations") > 0.99 and saving("op", "iterations") > 0.99 and saving("sweep", "iterations") > 0.99
// record: 3 in 355 and 5 in 1,185 in the core
#include "../engine/run.hpp"
#include <map>
#include <memory>

IDEA(refuse_limited, "D-SC4") {
    auto moved = std::make_shared<std::map<long, bool>>();
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) { const long before = run.count.limited; inner(run, lane); (*moved)[lane.id] = run.count.limited > before; };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer != Answer::accept || !(*moved)[lane.id]) return answer;
            run.count.notes["held_back"]++;
            return Answer::iterate;
        };
    });
}
