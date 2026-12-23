// idea: ce-certify
// name: No linear system when every device replays
// changes: after an update, if every device still replays at the new point, the new point already solves the system it
//          came from, exactly: the step is accepted without another matrix or solve, and one system can be enough for a
//          step. Needs a replay (r5t-R1, ce-trust, cA11-latency) named before it
// class: exact, given the replay: it changes no answer, only leaves out work whose result is known
//
// Proof. Iterate k of a step solves A x' = b, where A and b are sums over the devices' linear models, the wires, the
// integrator's formula and its history. Take x' as the next iterate. If every device replays there, none is limited, and the
// step has the same time and formula, then every linear model, and so A and b, are what they were, bit for bit: x'
// already solves the system of iterate k + 1 as well as it solved that of iterate k: exactly behind a direct solver. A
// solver that stops early leaves a residual; it is the residual of iterate k + 1 at x' too, and the round is left out only
// where that, in the tolerances at x', is under what the solver leaves alone. Then the solver would do nothing: the
// update is x' - x' = 0, its source currents repeat, no device stands at a
// limited point, and iterate k + 1 is at least the second: every part of ngspice's test (niconv.c, b4cvtest.c) holds.
// Without a replay it never applies. What the replay itself changes is the replay's class, not this one's.
// The testbed still solves the round and stops the run (`refuse`) if a matrix entry differs, an update is over 1e-6 of
// ngspice's tolerance, or the step is not accepted.
// bench: tran
// hooks: evaluate (wraps), accept (wraps)
// term: iterations
// notes: the testbed still does the arithmetic of the round, so that `certified_update`, the largest update it finds
//          there in ngspice's tolerances, can show that there was nothing left to do; its counts are taken back
// kill: with ce-trust, under 1.15x fewer systems than ngspice at equal error on the busy group or on the 10,000
//       transistor cases, or a certified round whose update is over 0.01 of ngspice's tolerance
// kill-if: at_equal_error("busy", "solves") < 1.15 or note("logic_10k", "certified_update") > 0.01 or note("logic_1k", "certified_update") > 0.01
#include "../engine/run.hpp"
#include <algorithm>
#include <array>
#include <map>
#include <memory>
#include <set>

IDEA(certify, "ce-certify") {
    auto certified = std::make_shared<std::set<long>>();
    auto solved = std::make_shared<std::map<long, Vec>>();        // lane -> the matrix of its last system
    auto checked = std::make_shared<std::map<long, std::array<long, 6>>>();     // what asking the solver cost: it stays counted
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const bool started = lane.evaluated && !lane.full_next;     // a system was solved at this time already, and its update taken
            const long before = lane.evaluated_devices + lane.value_devices;
            inner(run, lane);
            bool empty = started && lane.evaluated_devices + lane.value_devices == before;
            if (empty) {
                const Counts c = run.count;
                empty = run.solver->left_over(lane, run.count) <= .999;     // the rest is rounding
                (*checked)[lane.id] = {run.count.products - c.products, run.count.product_entries - c.product_entries, run.count.vector_entries - c.vector_entries, run.count.reductions - c.reductions, run.count.solves - c.solves, run.count.solve_entries - c.solve_entries};
                lane.sweeps += run.count.solves - c.solves;
                lane.solved += run.count.solve_entries - c.solve_entries;
                lane.products += run.count.products - c.products;
                lane.product_entries += run.count.product_entries - c.product_entries;
                lane.vector_entries += run.count.vector_entries - c.vector_entries;
                lane.reductions += run.count.reductions - c.reductions;
                run.count.notes[empty ? "left_nothing" : "left_too_much"]++;
            }
            if (empty) certified->insert(lane.id); else certified->erase(lane.id);
        };
    });
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            // In a window a lane is certain only when the lanes before it are: this one counts single steps.
            const bool sure = run.window.size() == 1 && certified->erase(lane.id);
            if (sure && (lane.A != (*solved)[lane.id] || !(lane.worst <= std::max(1e-6, run.solver->leaves())) || answer != Answer::accept)) refuse("ce-certify: a certified round was not empty");
            if (!sure) { solved->clear(); (*solved)[lane.id] = lane.A; return answer; }
            Counts& c = run.count;
            c.notes["certified"]++;
            c.notes["certified_update"] = std::max(c.notes["certified_update"], lane.worst);
            const std::array<long, 6> check = (*checked)[lane.id];
            c.factors -= lane.pairs > 0 || lane.factored > 0;
            c.factor_pairs -= lane.pairs;
            c.factor_entries -= lane.factored;
            c.solves -= lane.sweeps - check[4];
            c.solve_entries -= lane.solved - check[5];
            c.products -= lane.products - check[0];
            c.product_entries -= lane.product_entries - check[1];
            c.vector_entries -= lane.vector_entries - check[2];
            c.reductions -= lane.reductions - check[3];
            c.assembled -= lane.stamped;
            c.iterations--;
            c.rounds--;
            lane.pairs = lane.factored = lane.stamped = 0;
            lane.sweeps = check[4]; lane.solved = check[5];
            lane.products = check[0]; lane.product_entries = check[1]; lane.vector_entries = check[2]; lane.reductions = check[3];
            checked->clear();
            return answer;
        };
    });
}
