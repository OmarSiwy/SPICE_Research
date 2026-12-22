// idea: ce-early
// name: Accept sooner, because the published point is second order
// changes: with ce-publish (named after this one) the error left after an update of size u is of order u squared, so a step is
//          accepted once its last update is within `at` of ngspice's tolerances instead of one, and after one system
//          if that is so. Limited devices still refuse
// class: no worse at the largest `at` whose added error is inside the limit on every case
// bench: tran
// hooks: accept (wraps)
// term: iterations
//
// Two rules. A number (`at`), which knows nothing of the circuit; and an estimate of what is left (`share` over 0, which
// replaces the number). After the update d the equations at the new point are off by the second-order remainder of every
// device's linear model alone. For row r of a device it is about H_r max|d|^2, with H_r half the change of the row's slopes
// between its last two evaluations over the move between them, and never under the slopes over 0.3 V. The charge's
// remainder counts times the integrator's a. Summed without signs over the devices at node n and divided by the node's own
// matrix entry it is a voltage, the next update to first order; the step is accepted when that is under `share` of
// ngspice's tolerance reltol |V_n| + vntol at every node.
//
// options: share=0.01 (by the second kill line: 0.1 is over on opamp_open, 0.03 is not, a third of that); 0 turns to the number; at=10; least=1: systems a step must have solved (ngspice: 2)
// kill: at the largest `at` among 3, 10, 30, 100, 300 that keeps every case inside its limit, under 1.15x fewer systems than
//       ngspice on the busy group or on logic_1k
// second kill line, for the estimate, written before its first run: take the largest `share` among 0.001, 0.003, 0.01, 0.03, 0.1,
//       0.3 and 1 below the first at which a case of gain or attack is over its limit, and use a third of it. At that share over the
//       limit on any case, 10,000 transistors included, or under 1.15x fewer systems than ngspice on the busy group or logic_1k
// kill-if: max(accuracy("quiet"), accuracy("busy"), accuracy("truncation"), accuracy("linear"), accuracy("edges"), accuracy("gain"), accuracy("attack"), accuracy("logic_1k")) > 1 or saving("busy", "iterations") < 1.15 or saving("logic_1k", "iterations") < 1.15
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

namespace {

double slope_change(const double* now, const double* before, int r) {
    double sum = 0;
    for (int k = 0; k < 4; k++) sum += std::fabs(now[4 * r + k] - before[4 * r + k]);
    return sum;
}

double slope(const double* now, int r) { return std::fabs(now[4 * r]) + std::fabs(now[4 * r + 1]) + std::fabs(now[4 * r + 2]) + std::fabs(now[4 * r + 3]); }

double move(const double* a, const double* b) {
    double d = 0;
    for (int k : {0, 1, 3}) d = std::max(d, std::fabs((a[k] - a[2]) - (b[k] - b[2])));
    return d;
}

// The next update, to first order, in ngspice's tolerances: the worst node.
double what_is_left(const Run& run, const Lane& lane, const std::vector<Linear>& before) {
    const Circuit& c = run.circuit;
    const double a = lane.formula.a;
    Vec left(c.nodes, 0);
    for (size_t i = 0; i < lane.device.size(); i++) {
        const Linear &m = lane.device[i].model, &old = before[i];
        double to[4];
        for (int k = 0; k < 4; k++) to[k] = lane.x[c.devices[i].node[k]] + lane.dx[c.devices[i].node[k]];
        const double d = move(to, m.at), last = move(m.at, old.at), known = last > 1e-6 ? 1 / last : 0;
        for (int r = 0; r < 4; r++) {
            const double current = std::max(slope_change(m.g, old.g, r) * known, slope(m.g, r) / .3), charge = std::max(slope_change(m.c, old.c, r) * known, slope(m.c, r) / .3);
            left[c.devices[i].node[r]] += .5 * d * d * (current + a * charge);
        }
    }
    double worst = 0;
    for (int u = 0; u < c.unknowns; u++) {
        const int n = c.node_of[u], s = c.pattern.find(n, n);
        worst = std::max(worst, left[n] / std::fabs(lane.G[s] + a * lane.C[s]) / (run.tolerance.rel * std::fabs(lane.x[n] + lane.dx[n]) + run.tolerance.volt));
    }
    return worst;
}

} // namespace

IDEA(early, "ce-early") {
    const double at = run.option("at", 10), share = run.option("share", .01);
    const int least = run.option("least", 1);
    auto models = std::make_shared<std::map<long, std::vector<Linear>>>();      // lane -> the models before its last evaluation
    if (share > 0) run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            std::vector<Linear>& before = (*models)[lane.id];
            before.resize(lane.device.size());
            for (size_t i = 0; i < before.size(); i++) before[i] = lane.device[i].model;
            while (models->begin()->first < lane.id - 70) models->erase(models->begin());
            inner(run, lane);
        };
    });
    // Name it before ce-publish, whose wrap must see this answer.
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const Answer answer = inner(run, lane);
            if (lane.limited || lane.iterations < least || answer == Answer::again || (share <= 0 && answer == Answer::accept)) return answer;
            const bool good = share > 0 ? what_is_left(run, lane, (*models)[lane.id]) <= share : lane.worst <= at;
            if (share > 0 && !good) { run.count.notes["held_back"] += answer == Answer::accept; return answer; }
            if (!good) return answer;
            run.count.notes["early"] += answer != Answer::accept;
            return Answer::accept;
        };
    });
}
