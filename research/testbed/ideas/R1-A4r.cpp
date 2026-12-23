// idea: R1-A4r
// name: Rate-aware acceptance on a kept factor
// changes: the chord of r5t-C8 (method 0), accepted only where rate / (1 - rate) times the last update is within ngspice's
//          tolerance, the rate being this step's last two updates
// class: tolerance
// bench: tran
// hooks: the linear solver, evaluate (wraps), accept (wraps)
// term: factors
// options: rate=0.3, aware=1; aware=0 is the plain test, for comparison
// kill: the plain test on the same kept factor has no larger error than 1.05 of ngspice's on any busy or gain case (then
//       the guard guards nothing), read from r5t-C8 method=0; or this idea's own error is over 1.05
// kill-if: error_ratio("busy") > 1.05 or error_ratio("gain") > 1.05
// record: the plain test accepted points up to 65 times further out on a toy (round 1)
#include "held.hpp"

IDEA(rate_aware, "R1-A4r") { install_held(run, idea, Held::chord, run.option("rate", .3), run.option("aware", 1)); }
