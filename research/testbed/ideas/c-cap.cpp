// idea: c-cap
// name: No longest step: truncation alone sets the step (new; ngspice caps it at the print step)
// changes: the longest step is `cap` times ngspice's; `trtol` replaces ngspice's 7, so that the error can be bought back
//          where it is cheapest
// class: approximate (another grid)
// bench: tran
// hooks: propose (wraps)
// term: steps
// options: cap=5 trtol=7
// kill: under 1.2x fewer iterations at equal error on the big group, at the best of trtol 7, 3.5, 1 and 0.3
// kill-if: at_equal_error("big", "iterations") < 1.2
// record: 183 of 231 steps of the chains and 195 of 213 of the rings sit at the longest step (this campaign)
#include "../engine/run.hpp"

IDEA(no_cap, "c-cap") {
    const double cap = run.option("cap", 5);
    run.tolerance.truncation = run.option("trtol", 7);
    run.hooks.propose.wrap([=](auto inner) {
        bool done = false;
        return [=](Run& run, Clock& clock) mutable {
            if (!done) { run.longest_step *= cap; done = true; }
            return inner(run, clock);
        };
    });
}
