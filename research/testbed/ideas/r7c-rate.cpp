// idea: r7c-rate
// name: Solve no further than the next round will undo: the linear stop from the last step's own rounds
// changes: mx-incomplete's solve (GCR on the exact matrix behind a thinned device-free L D L') with another stop. Newton's rounds of one
//          step look like those of the step before: updates of 300, 5 and 0.02 tests, say. What a solve leaves unsolved is met by the
//          next round, so round k stops at `rate` times the update that round k + 1 made in the last steps, where that is looser than candidate A's
//          stop. A round that may be the step's last keeps candidate A's stop: its own update says whether it may (under 3 tests)
// class: tolerance
// bench: tran
// hooks: the linear solver, accept (wraps, to read the updates)
// term: solves
//
// Outside: rate control in video encoders, which spends bits by what the last frame of the same kind took. Inexact Newton (Eisenstat and Walker)
// ties the stop to the residual that was; this ties it to the update that will be, read from the step before.
//
// options: rate=0.03 (0: candidate A's stop, the control); loose=1e-3, share=1e-5, incomplete=1e-3: candidate A's.
//          A second thing tried in the same solver, off by default: after each sweep an exact solve of the few rows on which
//          the matrix has left the held one, in small dense clusters (reflexes: the spinal cord answers first). far=1e9: a row is patched where
//          the entries of A - P sum to more than this share of its diagonal; grow=0: 1 takes the rows joined to those too; twice=0: 1 patches before
//          the sweep as well; largest=64: rows of a cluster at most
// notes: directions, directions_1 .. _4 and solves_1 .. _4 by round of the step; looser (solves stopped by the rate); patch_rows, patch_clusters, patch_largest,
//        patch_factor (products), patch_sweep (entries read), patch_products (entries of A read for the patched columns)
// kill: written before the first run on a runner, in research/round7/c-lines.md
#include "../engine/patched.hpp"

IDEA(rate, "r7c-rate") {
    auto rounds = std::make_shared<Rounds>();
    run.install_solver(idea, std::make_shared<Patched>(run, rounds));
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            Rounds& r = *rounds;
            const double worst = lane.worst;
            const int at = std::min(std::max(lane.iterations, 1), 7);
            const Answer answer = inner(run, lane);
            r.now[at] = worst;
            if (answer == Answer::accept) { std::copy(r.one, r.one + 8, r.two); std::copy(r.now, r.now + 8, r.one); std::fill(r.now, r.now + 8, 0); }
            return answer;
        };
    });
}
