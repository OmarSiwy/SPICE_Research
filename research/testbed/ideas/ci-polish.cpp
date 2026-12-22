// idea: ci-polish
// name: Take the update that ngspice's test accepts (new in this campaign)
// changes: ngspice throws its last update away and publishes the point before it. Here the accepted point is moved by that
//          update and its charges along their slopes: one sparse product, no evaluation, no other iterate count
// class: approximate (published points differ by less than ngspice's own tolerance)
// bench: tran
// hooks: accept (wraps)
// term: iterations
// kill: added error above ngspice's on any case of any group, or under half of it in the geometric mean over the cases
// kill-if: accuracy("quiet") > 1 or accuracy("busy") > 1 or accuracy("gain") > 1 or accuracy("attack") > 1
// record: none
#include "publish.hpp"

IDEA(polish, "ci-polish") {
    run.hooks.accept.wrap([](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (answer == Answer::accept) take_update(run, lane);
            return answer;
        };
    });
}
