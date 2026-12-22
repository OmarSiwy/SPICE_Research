// idea: r5s-D7
// name: Many small steps of one iteration each
// changes: every step is accepted after its first solve, whose update is taken (linearly implicit integration). The
//          truncation test goes on as in ngspice, so tighter tolerances give the smaller steps the idea asks for
// class: approximate
// bench: tran
// hooks: accept (wraps)
// term: iterations
// kill: under 1.2x fewer iterations at equal error on the busy group or on the truncation group
// kill-if: at_equal_error("busy", "iterations") < 1.2 or at_equal_error("truncation", "iterations") < 1.2
// record: r1-A14's 2.2 times the error at equal steps
#include "publish.hpp"

IDEA(one_each, "r5s-D7") {
    run.hooks.accept.wrap([](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (lane.limited && answer != Answer::accept) return answer;
            take_update(run, lane);
            return Answer::accept;
        };
    });
}
