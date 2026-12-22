// idea: Y5c
// name: Device-free symmetric factor as preconditioner
// changes: the held factor is of the wires and capacitors alone, with a mean conductance between each drain and source
//          (mean=1; 0 leaves the devices out): symmetric, in f32, one for each length of step, good for every state
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: factor_pairs
// kill: at ngspice's own steps on real layouts (digital_pll, caravel_clocking, mgmt_protect): over 10 sweeps an
//       iteration, or on mgmt_protect dearer than es-stale in measured time of factor plus solve
// options: mean, shelf (factors held), same_a (how near a step's coefficient must be), and those of engine/stale.hpp
#include "../engine/device_free.hpp"

IDEA(Y5c, "Y5c") {
    StaleOptions o = StaleOptions::from(run, StaleOptions::device_free());
    o.symmetric = true;
    run.install_solver(idea, std::make_shared<DeviceFree>(run, o));
}
