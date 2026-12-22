// idea: mx-squeeze
// name: An exact factor, squeezed for the sweeps
// changes: Y5c's factor is made exactly, as rarely as before; what the sweeps read of it keeps `bits` bits an entry (one
//          scale for 64 rows of a column) and loses the entries of L under `cut`
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: solve_entries
// kill: at 8 bits, or at a cut that leaves under half of the entries, over 1.25 times Y5c's sweeps on mgmt_protect
// options: bits=8, cut=0, and those of Y5c
#include "../engine/device_free.hpp"

IDEA(squeeze, "mx-squeeze") {
    StaleOptions o = StaleOptions::from(run, StaleOptions::device_free());
    o.symmetric = true;
    if (o.bits == 0 && o.cut == 0) o.bits = 8;
    run.install_solver(idea, std::make_shared<DeviceFree>(run, o));
}
