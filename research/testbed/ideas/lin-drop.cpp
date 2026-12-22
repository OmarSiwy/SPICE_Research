// idea: lin-drop
// name: Weak couplings left out of the held factor by size
// changes: the held factor is that of Y5c less every pair of entries under `drop` of its rows' diagonals (their sum
//          stays on the diagonal), ordered by minimum degree; the exact matrix is still what is solved
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: solve_entries
// kill: no `drop` between 1e-3 and 0.3 takes under 0.67 of Y5c's measured time of factor, sweeps and Krylov work on
//       mgmt_protect, at ngspice's own steps and equal error
// options: drop=0.02, and those of Y5c
#include "../engine/device_free.hpp"

IDEA(lin_drop, "lin-drop") {
    StaleOptions o = StaleOptions::from(run, StaleOptions::device_free());
    o.symmetric = true;
    if (o.drop == 0) o.drop = 0.02;
    run.install_solver(idea, std::make_shared<DeviceFree>(run, o));
}
