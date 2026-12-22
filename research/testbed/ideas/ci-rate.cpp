// idea: ci-rate
// name: Accept on the rate Newton showed before (new in this campaign)
// changes: Newton's update shrinks as K times its square. K is measured wherever a step has two iterates with a fresh
//          factor and carried to the next steps, as DASSL and VODE carry a rate; a step whose K times the square of its
//          last update is under `skip` tolerances is accepted with that update taken, even after one iterate. No solve,
//          no evaluation, no second-order term is computed
// class: approximate (its own accuracy number)
// bench: tran
// hooks: accept (wraps)
// term: factors
// options: skip=0.3, in ngspice's tolerances. forget=0.7: K falls by this a measurement at most, so that one easy step
//          does not make the next bold. wrong=1: K times this, to see what a bad estimate does
// kill: under 1.3x fewer factors at equal error on the busy or the gain group, or an error over 1.1 of ngspice's there
// kill-if: at_equal_error("busy", "factors") < 1.3 or at_equal_error("gain", "factors") < 1.3 or error_ratio("busy") > 1.1 or error_ratio("gain") > 1.1
// record: none
#include "publish.hpp"
#include <algorithm>
#include <memory>

IDEA(carried_rate, "ci-rate") {
    struct State { double constant = -1, before = 0; };   // below zero: not measured yet (1e300 in the first run, which
                                                             // `forget` could never bring down: it skipped nothing)
    auto state = std::make_shared<State>();
    const double skip = run.option("skip", .3), forget = run.option("forget", .7), wrong = run.option("wrong", 1);
    if (run.hooks.window(run) > 1) refuse("ci-rate is written for one lane");
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (lane.iterations > 1 && state->before > 0) state->constant = std::max(lane.worst / (state->before * state->before), forget * state->constant);
            state->before = lane.worst;
            if (answer == Answer::accept || lane.limited || lane.before.first) return answer;
            if (lane.iterations == 1 && after_corner(run, lane)) return answer;
            if (state->constant < 0 || !(wrong * state->constant * lane.worst * lane.worst <= skip)) return answer;
            take_update(run, lane);
            run.count.notes["skipped"]++;
            return Answer::accept;
        };
    });
}
