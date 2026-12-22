// idea: mx-inverse
// name: A thinned inverse of the thinned factor: no sweep, two products
// changes: mx-incomplete's L is inverted once a factor, entries of L^-1 under `inverted` left out; the held solve is then two
//          sparse products in f32, in which no row waits for another
// class: no worse (with ce-publish and the stop of the REPORT)
// bench: tran
// hooks: the linear solver
// term: solve_entries
// kill: on logic_10k or on digital_pll no `inverted` of 1e-1, 3e-2, 1e-2, 3e-3, 1e-3 keeps the entries read a run (sweeps x
//       2 x entries held) under 4 times those of mx-incomplete at 1e-3. The split sweep of that L gained 2.3x at best (8 cores);
//       products can gain 8 to 16, so 4 is where they stop being worth having
// options: inverted=1e-2, incomplete=1e-3, and those of Y5c
#include "../engine/device_free.hpp"

IDEA(inverse, "mx-inverse") {
    StaleOptions o = StaleOptions::from(run, StaleOptions::device_free());
    if (o.incomplete == 0) o.incomplete = 1e-3;
    if (o.inverted == 0) o.inverted = 1e-2;
    run.install_solver(idea, std::make_shared<DeviceFree>(run, o));
}
