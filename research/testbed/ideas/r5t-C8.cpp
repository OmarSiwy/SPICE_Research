// idea: r5t-C8
// name: Cheaper iterations on a kept factor: chord, Broyden, Anderson, inexact Newton
// changes: the factor is kept over iterates and steps until it stops helping. `method` says how it is used: as it is, with
//          the secants of the step, or as the preconditioner of GMRES on the exact matrix (inexact Newton)
// class: tolerance
// bench: tran
// hooks: the linear solver, evaluate (wraps), accept (wraps)
// term: factors
// options: method=3: 0 chord, 1 Broyden, 2 Anderson, 3 GMRES. rate=0.3: the share of an update that may be left before a
//          new factor (0 to 2). inexact=0.1, relative=0.001, longest=12: where GMRES stops, in tolerances and as a share
//          of the update, and how many steps before it asks for a new factor. tired=3: steps that ask for one at the
//          next iterate (added after the first run, where it never came). aware=0: as R1-A4r
// kill: with 4.5 ms a factor, 0.5 ms a solve and 0.4 ms an evaluation of all devices (the core on logic_10k), under 1.5x
//       less time at equal error on logic_10k. One method that passes keeps the idea; each method gets its own number
// kill-if: 4.5 / at_equal_error("logic_10k", "factors") + 0.5 / at_equal_error("logic_10k", "solve_entries") + 0.4 / at_equal_error("logic_10k", "evaluations") > 3.6
// record: chord, Broyden and Anderson 2.5 to 4.8 times the error on toy rings and chains; closed by a bound of 1.2 to 1.4x
#include "held.hpp"

IDEA(kept_factor, "r5t-C8") {
    install_held(run, idea, (Held::Method)(int)run.option("method", 3), run.option("rate", .3), run.option("aware", 0));
}
