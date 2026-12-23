// idea: mx-whole
// name: A thinned factor of the whole matrix where steps are long
// changes: mx-incomplete, but before the first sweep of a solve the exact matrix is compared with the device-free one: where
//          1% of its rows are further than `whole` from it, a thinned L U of the matrix itself is held instead, one for each
//          factor of two of the step, renewed when it tires
// class: no worse (with ce-publish and share=1e-5 relative=1)
// bench: tran
// hooks: the linear solver
// term: solve_entries
// kill: research/campaign/matrix/REPORT.md, "Line for long steps"
// options: whole=1, renew=25 (a solve that has spent so many sweeps makes such a factor of its own matrix), whole_ratio=25, incomplete=1e-3, and those of Y5c
#include "../engine/device_free.hpp"

IDEA(whole, "mx-whole") {
    StaleOptions o = StaleOptions::device_free();
    o.whole = 1;
    o.renew = 25;
    o.incomplete = 1e-3;
    run.install_solver(idea, std::make_shared<DeviceFree>(run, StaleOptions::from(run, o)));
}
