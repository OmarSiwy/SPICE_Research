// idea: mx-incomplete
// name: An incomplete sparse factor of the device-free matrix
// changes: Y5c's matrix is factored in a sparse L D L' in f32 that leaves out every entry of L under `incomplete` as its
//          column is made; no front is ever formed, factor and sweeps both cost a few hundred thousand products
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: solve_entries
// kill: on mgmt_protect, measured alone on the machine: factor, sweeps and Krylov work together not 3 times cheaper than
//       Y5c's; or more than 5% more Newton iterations; or on any of digital_pll, caravel_clocking, logic_10k over 10
//       sweeps an iteration
// options: incomplete=0.01, and those of Y5c
#include "../engine/device_free.hpp"

IDEA(incomplete, "mx-incomplete") {
    StaleOptions o = StaleOptions::from(run, StaleOptions::device_free());
    if (o.incomplete == 0) o.incomplete = 0.01;
    run.install_solver(idea, std::make_shared<DeviceFree>(run, o));
}
