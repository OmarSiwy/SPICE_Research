// idea: r3-P3
// name: Values only and the held factor after a step's first iterate (also r5-valuesonly)
// changes: a step evaluates, factors and solves once in full; every later iterate evaluates currents and charges alone and
//          solves on the held factor, and ngspice's own test on that update accepts. An update that shrinks by less than
//          half of the one before sends the point back for a full evaluation
// class: approximate (the held factor makes the last update smaller than the error left)
// bench: tran
// hooks: evaluate (wraps), accept (wraps)
// term: factors
// options: first=1: full iterates before the factor is held; only_last=0: 1 holds it only once an update is within
//          ngspice's tolerance times `near` (r5-valuesonly: the confirming iterate alone); near=30; shrink=0.5
// kill: under 1.25x fewer factors at equal error on the busy group; or, beside ce-trust and ce-certify, no better modelled
//       time on 16 cores than they reach without it
// second line, for r3-P3 with ce-publish, on the twelve unseen circuits of ce-budget (own.py, UNSEEN), written before its run
//       there: over the accuracy limit on any one of them; or under 2x fewer factors on any of u_logic_10k, u_sram_10k and
//       u_ring_10k; or under 1.5x less modelled time than ce-publish alone on 16 cores on u_logic_10k. It holds a factor within
//       a step, a shape the owner declined once (ES-C2): if it passes it goes to the owner as an option
// kill-if: at_equal_error("busy", "factors") < 1.25
#include "../engine/run.hpp"
#include <map>
#include <memory>

IDEA(values, "r3-P3") {
    auto last = std::make_shared<std::map<long, double>>();
    const int first = run.option("first", 1);
    const bool only_last = run.option("only_last", 0);
    const double near = run.option("near", 30), shrink = run.option("shrink", .5);
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            (*last)[lane.id] = lane.worst;
            lane.values_only = lane.iterations >= first && lane.evaluated && !lane.full_next && !lane.limited && (!only_last || lane.worst <= near);
            inner(run, lane);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            if (!lane.values_only) return inner(run, lane);
            const double before = (*last)[lane.id];
            const Answer answer = inner(run, lane);
            if (answer == Answer::accept) { run.count.notes["accepted_on_held"]++; return answer; }
            if (lane.worst <= shrink * before && !lane.limited) return answer;
            lane.worst = before;
            run.count.notes["evaluated_again"]++;
            return Answer::again;
        };
    });
}
