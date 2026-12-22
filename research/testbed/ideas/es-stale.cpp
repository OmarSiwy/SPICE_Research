// idea: es-stale
// name: Stale factor under a Krylov method
// changes: the factor of an earlier matrix, in f32, stays as the preconditioner while the matrix moves (step length,
//          devices, all of it); GCR brings each linear system to a tenth of ngspice's tolerance. Renewed when a solve
//          costs more than the mean since the last factor, the factor counted
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: factor_pairs
// kill: on real layouts (digital_pll, caravel_clocking, mgmt_protect; real BSIM4, 1 ns), at equal error: fewer than
//       10 iterations a factor, or factor plus solve not 1.5 times cheaper in measured time on mgmt_protect than exact
//       fronts in f64 on one core. recycle=0
// options: single, inner, forcing, most, ratio, recycle, same_a, order (engine/stale.hpp)
#include "../engine/stale.hpp"

IDEA(es_stale, "es-stale") { run.install_solver(idea, std::make_shared<StaleSolver>(run, StaleOptions::from(run))); }
