// idea: ce-certify
// name: No linear system when every device replays
// changes: after an update, if every device still replays at the new point, the new point already solves the system it
//          came from, exactly: the step is accepted without another matrix or solve, and one system can be enough for a
//          step. Needs a replay (r5t-R1, ce-trust, cA11-latency) named before it
// class: tolerance (the answer is that of the replay; only work goes)
// bench: tran
// hooks: evaluate (wraps), accept (wraps)
// term: iterations
// options: the testbed still does the arithmetic of the round, so that `certified_update`, the largest update it finds
//          there in ngspice's tolerances, can show that there was nothing left to do; its counts are taken back
// kill: with ce-trust, under 1.15x fewer systems than ngspice at equal error on the busy group or on the 10,000
//       transistor cases, or a certified round whose update is over 0.01 of ngspice's tolerance
// kill-if: at_equal_error("busy", "solves") < 1.15 or note("logic_10k", "certified_update") > 0.01 or note("logic_1k", "certified_update") > 0.01
#include "../engine/run.hpp"
#include <algorithm>
#include <memory>
#include <set>

IDEA(certify, "ce-certify") {
    auto certified = std::make_shared<std::set<long>>();
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const bool started = lane.evaluated;                 // a system was solved at this time already
            const long before = lane.evaluated_devices + lane.value_devices;
            inner(run, lane);
            if (started && lane.evaluated_devices + lane.value_devices == before) certified->insert(lane.id);
            else certified->erase(lane.id);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            // In a window a lane is certain only when the lanes before it are: this one counts single steps.
            if (run.window.size() > 1 || !certified->erase(lane.id)) return answer;
            Counts& c = run.count;
            c.notes["certified"]++;
            c.notes["certified_update"] = std::max(c.notes["certified_update"], lane.worst);
            c.notes["certified_refused"] += answer != Answer::accept;
            c.factors -= lane.pairs > 0 || lane.factored > 0;
            c.factor_pairs -= lane.pairs;
            c.factor_entries -= lane.factored;
            c.solves--;
            c.solve_entries -= lane.solved;
            c.iterations--;
            c.rounds--;
            lane.pairs = lane.factored = lane.solved = 0;
            return answer;
        };
    });
}
