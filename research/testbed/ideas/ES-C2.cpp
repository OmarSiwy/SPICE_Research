// idea: ES-C2
// name: Confirming solve on the held factor (values-only last iteration)
// changes: an iterate that starts near the solution keeps the matrix and the factor of the one before; it is accepted on
//          ngspice's test and an estimate of what the old factor missed, else the point is evaluated in full
// class: tolerance
// bench: tran, dc
// hooks: evaluate (wraps), accept (wraps)
// term: factors, evaluations
// kill: over 0.8 of the factors on the busy group at equal error, or any change of steps on the five quiet and busy cases of r5
// kill-if: at_equal_error("busy", "factors") < 1.25
// record: factors x0.711 on tran_chain_100 and x0.62 on tran_post_200, along ngspice's own iterates (r5 solver, S7).
//         Run forward they are 0.61 and 0.55: the record measured a step's first update from the last solution, because
//         its dumps do not hold the predicted point, and so held the factor less often than its own rule allows. With
//         that distance in place of the true one the testbed gives 0.72 and 0.63. The sweeps: 0.72 and 0.52.
#include "../engine/run.hpp"
#include <map>
#include <memory>

IDEA(held_factor, "ES-C2") {
    auto last_update = std::make_shared<std::map<long, double>>();   // lane -> the update before this one, in tolerances
    const double gate = run.option("held_gate", 300);                // farther than this the estimate is too hopeful
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            (*last_update)[lane.id] = lane.worst;
            lane.values_only = lane.iterations >= 1 && lane.evaluated && !lane.full_next && lane.worst <= gate;
            inner(run, lane);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            if (!lane.values_only) return inner(run, lane);
            const double before = (*last_update)[lane.id], ratio = before > 0 ? lane.worst / before : 0;
            const bool certain = lane.worst <= 1 && ratio < 1 && ratio / (1 - ratio) * lane.worst <= 1;
            if (certain && inner(run, lane) == Answer::accept) { run.count.notes["accepted_on_held"]++; return Answer::accept; }
            lane.worst = before;
            run.count.notes["evaluated_again"]++;
            return Answer::again;
        };
    });
}
