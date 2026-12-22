// idea: ce-early
// name: Accept sooner, because the published point is second order
// changes: with ce-publish (named after this one) the error left after an update of size u is of order u squared, so a step is
//          accepted once its last update is within `at` of ngspice's tolerances instead of one, and after one system
//          if that is so. Limited devices still refuse
// class: no worse at the largest `at` whose added error is inside the limit on every case
// bench: tran
// hooks: accept (wraps)
// term: iterations
// options: at=10; least=1: systems a step must have solved (ngspice: 2)
// kill: at the largest `at` among 3, 10, 30, 100, 300 that keeps every case inside its limit, under 1.15x fewer systems than
//       ngspice on the busy group or on logic_1k
// kill-if: max(accuracy("quiet"), accuracy("busy"), accuracy("truncation"), accuracy("linear"), accuracy("edges"), accuracy("gain"), accuracy("attack"), accuracy("logic_1k")) > 1 or saving("busy", "iterations") < 1.15 or saving("logic_1k", "iterations") < 1.15
#include "../engine/run.hpp"

IDEA(early, "ce-early") {
    const double at = run.option("at", 10);
    const int least = run.option("least", 1);
    // Name it before ce-publish, whose wrap must see this answer.
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer != Answer::iterate || lane.limited || lane.iterations < least || !(lane.worst <= at)) return answer;
            run.count.notes["early"]++;
            return Answer::accept;
        };
    });
}
