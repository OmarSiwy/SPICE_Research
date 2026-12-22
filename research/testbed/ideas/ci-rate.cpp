// idea: ci-rate
// name: Accept on the rate Newton showed before (new in this campaign)
// changes: Newton's update shrinks as K times its square. K is measured wherever a step has two iterates with a fresh
//          factor and carried to the next steps, as DASSL and VODE carry a rate; a step whose K times the square of its
//          last update is under `skip` tolerances is accepted with that update taken, even after one iterate. No solve,
//          no evaluation, no second-order term is computed
// class: approximate (its own accuracy number)
// bench: tran
// hooks: accept (wraps)
// term: factors
// options: skip=0.3, in ngspice's tolerances. forget=0.7: K falls by this a measurement at most, so that one easy step
//          does not make the next bold. wrong=1: K times this, to see what a bad estimate does
//          local=1: K by node, against the largest update among the nodes it shares a device with; a node whose
//          neighbourhood has not moved since the start takes the largest K seen lately. local=0: one K for the circuit (the
//          first form that worked, one lane only: 1.45x on the small cases, 1.19x on logic_10k, where some node always switches)
//          reach=2: a node's K is trusted up to this many times the update it was measured at; beyond it the step
//          iterates (1e9: no limit, as in the first classes, where the same few steps failed at every `skip`).
//          Name ce-publish after it: that takes the last update where ngspice's own test accepts; this file takes it where
//          the rate does
// kill: under 1.3x fewer factors at equal error on the busy or the gain group, or an error over 1.1 of ngspice's there
// kill-if: at_equal_error("busy", "factors") < 1.3 or at_equal_error("gain", "factors") < 1.3 or error_ratio("busy") > 1.1 or error_ratio("gain") > 1.1
// record: none
#include "publish.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

// The same rule with a K for every node. A carried-over K belongs to a node; the norm it multiplies is the update of the
// node's neighbourhood, since that is what bends the devices around it.
static void by_node(Run& run, double skip, double forget, double wrong) {
    struct State { Vec constant, around, largest; std::map<long, Vec> before; double recent = -1; };   // `before` by lane
    auto state = std::make_shared<State>();
    const double reach = run.option("reach", 2);
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            const Circuit& c = run.circuit;
            const Tolerances& t = run.tolerance;
            State& s = *state;
            if (s.constant.empty()) { s.constant.assign(c.nodes, -1); s.largest.assign(c.nodes, 0); }
            Vec over(c.nodes, 0);
            for (int n = 1; n < c.nodes; n++) over[n] = std::fabs(lane.dx[n]) / (t.rel * std::max(std::fabs(lane.x[n] + lane.dx[n]), std::fabs(lane.x[n])) + t.volt);
            s.around = over;
            for (const Device& d : c.devices) {
                double most = 0;
                for (int n : d.node) most = std::max(most, over[n]);
                for (int n : d.node) if (c.unknown_of[n] >= 0) s.around[n] = std::max(s.around[n], most);
            }
            run.count.vector_entries += 5 * c.devices.size();
            Vec& before = s.before[lane.id];
            if (lane.iterations > 1 && !before.empty()) {
                double most = 0;
                for (int n : c.node_of) {
                    if (before[n] < 1) continue;               // it did not move: nothing learnt
                    const double k = over[n] / (before[n] * before[n]);
                    s.constant[n] = std::max(k, forget * s.constant[n]);
                    s.largest[n] = std::max(before[n], .7 * s.largest[n]);
                    most = std::max(most, k);
                }
                s.recent = std::max(most, forget * s.recent);
            }
            before = s.around;
            while (s.before.size() > 80) s.before.erase(s.before.begin());
            if (answer == Answer::accept || lane.limited || lane.before.first) return answer;
            if (lane.iterations == 1 && after_corner(run, lane)) return answer;
            if (s.recent < 0) return answer;
            for (int n : c.node_of) {
                const double k = s.constant[n] >= 0 ? s.constant[n] : s.recent;
                if (lane.iterations == 1 && s.around[n] > std::max(1., reach * s.largest[n])) return answer;
                if (!(wrong * k * s.around[n] * s.around[n] <= skip)) return answer;
            }
            take_update(run, lane);
            run.count.notes["skipped"]++;
            return Answer::accept;
        };
    });
}

IDEA(carried_rate, "ci-rate") {
    struct State { double constant = -1, before = 0; };   // below zero: not measured yet (1e300 in the first run, which
                                                             // `forget` could never bring down: it skipped nothing)
    auto state = std::make_shared<State>();
    const double skip = run.option("skip", .3), forget = run.option("forget", .7), wrong = run.option("wrong", 1);
    if (run.option("local", 1)) { by_node(run, skip, forget, wrong); return; }
    if (run.hooks.window(run) > 1) refuse("ci-rate with one K for the circuit is written for one lane");
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (lane.iterations > 1 && state->before > 0) state->constant = std::max(lane.worst / (state->before * state->before), forget * state->constant);
            state->before = lane.worst;
            if (answer == Answer::accept || lane.limited || lane.before.first) return answer;
            if (lane.iterations == 1 && after_corner(run, lane)) return answer;
            if (state->constant < 0 || !(wrong * state->constant * lane.worst * lane.worst <= skip)) return answer;
            take_update(run, lane);
            run.count.notes["skipped"]++;
            return Answer::accept;
        };
    });
}
