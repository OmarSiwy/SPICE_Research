// idea: ce-tight
// name: A smaller last update than ngspice asks for
// changes: a step is accepted only when its last update is under `part` of ngspice's tolerance. For ideas whose Newton does not
//          converge as ngspice's does (a window, a held factor), whose last update says less about the error left
// class: no worse (it is what it is for)
// bench: tran
// hooks: accept (wraps)
// term: iterations
// options: part=0.1
// kill: with r5w-W at width 8, no `part` among 0.3, 0.1, 0.03, 0.01 and 0.001 that brings gain and attack inside the limit; or the
//       first that does costs over 1.15x the window's rounds on the busy group
#include "../engine/run.hpp"

IDEA(tight, "ce-tight") {
    const double part = run.option("part", .1);
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            return answer == Answer::accept && lane.worst > part ? Answer::iterate : answer;
        };
    });
}
