// idea: r1-A10
// name: Event-scoped multirate: a census of what it could save
// changes: nothing. Counts, on ngspice's own steps, the evaluations of transistors in steps that an event cut short (landed on a
//          corner, or still doubling behind one) while none of their terminals moved by more than `still` millivolts: what a
//          scope would let run on at the longest step. The same with replay taken first, which leaves such devices alone
//          when they move by under a microvolt
// class: bitwise (a census)
// bench: tran
// hooks: bound (wraps)
// term: evaluations
// options: still=1
// kill: with replay taken, the still transistors of cut steps are under 1.25x of the evaluations that are left on logic_10k,
//       sram_10k and tran_chain_10k; the grid's dependent steps stay as they are in any case, since the scope that the event does
//       reach takes them all
// kill-if: note("logic_1k", "left_with_scope") > 0.8 * note("logic_1k", "left_with_replay")
// record: 2.2 to 28x (ESpice's estimate, never measured)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

IDEA(scope_census, "r1-A10") {
    const double still = run.option("still", 1) * 1e-3;
    run.hooks.bound.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            auto& notes = run.count.notes;
            const Vec& before = past(1).x;
            const bool cut = lane.step.limit == Limit::breakpoint || lane.step.limit == Limit::growth;
            const double rounds = lane.iterations;
            for (const Device& device : run.circuit.devices) {
                double moved = 0;
                for (int n : device.node) moved = std::max(moved, std::fabs(lane.x[n] + lane.dx[n] - before[n]));
                notes["evaluations"] += rounds;
                notes["in_cut_steps"] += cut ? rounds : 0;
                const bool replayed = moved < 1e-6;
                if (!replayed) notes["left_with_replay"] += rounds;
                if (!replayed && !(cut && moved < still)) notes["left_with_scope"] += rounds;
            }
        };
    });
}
