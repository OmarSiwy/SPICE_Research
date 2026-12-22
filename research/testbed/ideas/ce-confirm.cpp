// idea: ce-confirm
// name: Replay on the way, every device evaluated where a step is accepted
// changes: a replay (named before this one) serves the iterates that ngspice will not accept; an iterate that may be
//          accepted evaluates every device, and only such an iterate can be. The equations of every accepted point are
//          ngspice's own, solved to ngspice's own test: what the replay leaves out can cost an iterate, not accuracy
// class: exact
// bench: tran
// hooks: evaluate (wraps), accept (wraps)
// term: evaluations
// options: gate=100: an iterate whose last update was within this many of ngspice's tolerances is evaluated in full at once,
//          so that its acceptance needs no second system at the same point
// kill: with ce-trust, over 1.03x ngspice's systems on any case of the busy, gain or attack groups or on logic_1k; or under
//       1.9x fewer evaluations on the busy group or on logic_1k
// kill-if: saving("busy", "evaluations") < 1.9 or saving("logic_1k", "evaluations") < 1.9 or min(least_saving("busy", "iterations"), least_saving("gain", "iterations"), least_saving("attack", "iterations"), least_saving("logic_1k", "iterations")) < 0.97
#include "../engine/run.hpp"
#include <memory>
#include <set>

IDEA(confirm, "ce-confirm") {
    auto full = std::make_shared<std::set<long>>();         // the lanes whose present iterate is evaluated in full
    const double gate = run.option("gate", 100);
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            full->erase(lane.id);
            if (!lane.full_next && !(lane.iterations >= 1 && lane.evaluated && lane.worst <= gate)) return inner(run, lane);
            full->insert(lane.id);
            const size_t count = lane.device.size();
            Ints all(count);
            std::vector<std::array<double, 4>> points(count);
            for (size_t i = 0; i < count; i++) { all[i] = i; run.device_point(lane, i, points[i]); }
            run.evaluate_devices(lane, all, points);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer != Answer::accept || full->count(lane.id)) return answer;
            run.count.notes["asked_again"]++;
            return Answer::again;
        };
    });
}
