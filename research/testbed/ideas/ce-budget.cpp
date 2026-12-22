// idea: ce-budget
// name: Replay on a budget per terminal, taken from ngspice's node tolerance
// changes: as ce-trust, but the remainder of a device's linear model is held row by row under the device's own share of
//          what the node can bear, and curvature is known only in the directions the device has lately moved in
// class: no worse (to be shown; a replay is another rule)
// bench: tran, dc
// hooks: evaluate
// term: evaluations
//
// The budget. ngspice calls node n settled when its last update is under t_n = reltol |V_n| + vntol. Replaying devices
// i at the node put errors dI_i into its current and dQ_i into its charge. Device i may replay only while, for each terminal r,
//      dI_ir <= theta t_n (g_irr + c_irr / T)      and      dQ_ir <= theta t_n c_irr,
// with g_irr and c_irr its own diagonal conductance and capacitance and T the length of the run. Summed over any set of
// replaying devices, since the g_irr and c_irr of all devices, with the wires', add up to the node's diagonal:
//      dI <= theta t_n (G_nn + C_nn / T)           and      dQ <= theta t_n C_nn,
// whatever their number: 200 devices at one supply node share one budget, none has its own. A charge error of dQ is a voltage error
// of at most dQ / C_nn <= theta t_n while it lasts and is gone at the next evaluation, because Q is a function of the
// voltages: it does not add up over steps, and the 2 / h of the integrator multiplies dQ and C_nn alike, so h does not enter.
// A current error acts for as long as the device replays, at most T: the G_nn part is a voltage error of theta t_n at rest, the
// C_nn / T part charges the node by at most theta t_n over the whole run. Where the matrix is diagonally dominant the whole
// solution is then off by at most 2 theta t; behind a gain A it is A times that, as ngspice's own tolerance is, which is why theta
// must be small and is judged on amplifiers.
//
// The remainder. For a move d (of drain, gate and bulk against the source) it is at most sum over k of H_rk |d_k| max|d|, H_rk the
// curvature of row r along k: half the change of the row's slopes over the move, when the device's last evaluations moved
// along k (at least a quarter of the largest move). It stays known until the device has travelled `cap` volts since; an
// unknown direction may move vntol, as in r5t-R1, and anything more is evaluated. `safety` covers the growth of an exponential
// within `cap`: e^(20 mV / 35 mV) = 1.8. Vds may not change its sign (the charges' corner); the first run let
// it, within vntol, and the audit found up to 550 times the budget there: a corner has a first-order remainder.
//
// options: scale_volts=0.3: no curvature is believed under the slopes over this many volts, since terminals that moved
//          together can hide it (the audit found 4 times the budget in the stacks of NOR gates); corner=0: volts by which Vds may cross zero; theta=0.03 (0.001 in the first run), cap=0.02, safety=2; audit=0: 1 evaluates every replaying device beside the run and notes the true
//          remainder over its budget (`audit_worst`, `audit_over` of `audit_asked`) and the worst node's sum over the
//          node's budget (`audit_node`)
// first kill line (2026-12-22, theta 0.001; FAILED, ngspice's total error by up to +0.003% and 1.7x on the busy group against
//       2.7x asked): on any case, at default tolerances, an error above ngspice's, worst node or rms, by however little; or an
//       audited node over its budget; or at equal error under 2.7x fewer evaluations on the busy group
// kill: the second line, written before any run at another theta. With theta the largest of 0.001, 0.003, 0.01, 0.03, 0.1, 0.3 and 1
//       whose added error is inside its limit on every case: at that theta under 1.5 times the saving of r5t-R1 in
//       evaluations on logic_1k (so under 2.8x) or on any of logic_10k, sram_10k and ring_10k (6.6x, 2.2x, 3.1x)
// second line, result: FAILED alone. The largest theta inside every limit is 0.003 (at 0.01 tran_post_200 is 0.1% over); there
//       2.90x on logic_1k, 6.97x on logic_10k, but 2.00x on sram_10k and 2.87x on ring_10k
// third line, for ce-budget with ce-publish at theta 0.03, a setting found on 33 cases, so judged on twelve circuits it has not
//       seen (own.py, UNSEEN: other seeds, sizes, widths, supplies of 1.0 and 0.7 V, wires, a mesh, analog chain), written before any of
//       them was made: over the limit on any one of them, or under 1.5x fewer evaluations than r5t-R1 with ce-publish on any
//       of u_logic_10k, u_sram_10k and u_ring_10k. Then r5t-R1 stays
//
// Which bound protects the answer: the node's. A single device may pass its own share, since its curvature is an estimate (up to
// 1.28 times at theta 0.03, 3 of 175,000 on logic_100, by the audit); what moves a voltage is the sum of the
// remainders at a node against the node's diagonal, and devices that use little of their shares leave room for one that
// uses too much. The proof bounds the sum by bounding every term, so it is sure only where the estimates are; the audit measures the
// sum itself: 0.43 of the node's budget at worst on the small cases.
// kill-if: max(accuracy("quiet"), accuracy("busy"), accuracy("truncation"), accuracy("linear"), accuracy("edges"), accuracy("gain"), accuracy("attack"), accuracy("logic_1k")) > 1 or saving("logic_1k", "evaluations") < 2.8
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

namespace {

const int terminal[3] = {0, 1, 3};                              // the directions: drain, gate, bulk, against the source

struct Curve {
    double current[3][4] = {}, charge[3][4] = {};               // H, by direction and row
    double travelled[3] = {1e9, 1e9, 1e9};                      // since that direction was measured
    double weight[3] = {};                                      // worst row's H over its budget: the test
};

void move_of(const double* now, const double* at, double d[3]) { for (int k = 0; k < 3; k++) d[k] = (now[terminal[k]] - now[2]) - (at[terminal[k]] - at[2]); }
double largest(const double d[3]) { return std::max({std::fabs(d[0]), std::fabs(d[1]), std::fabs(d[2])}); }

struct Budget { double current[4], charge[4]; };

Budget budget_of(const Tolerances& t, const Linear& m, double theta, double length) {
    Budget b;
    for (int r = 0; r < 4; r++) {
        const double volt = theta * (t.rel * std::fabs(m.at[r]) + t.volt), g = std::fabs(m.g[5 * r]), c = std::fabs(m.c[5 * r]);
        b.current[r] = volt * (g + (length > 0 ? c / length : 0));
        b.charge[r] = volt * c;
    }
    return b;
}

} // namespace

IDEA(budget, "ce-budget") {
    auto curves = std::make_shared<std::map<long, std::vector<Curve>>>();   // by lane: a window's lanes learn apart
    auto newest = std::make_shared<long>(-1);
    const double theta = run.option("theta", .03), cap = run.option("cap", .02), safety = run.option("safety", 2);
    const bool audit = run.option("audit", 0);
    const double corner = run.option("corner", 0), scale = run.option("scale_volts", .3);
    run.hooks.evaluate.replace(idea, [=](Run& run, Lane& lane) {
        const size_t count = lane.device.size();
        const Tolerances& t = run.tolerance;
        const double length = lane.formula.a > 0 ? run.end : 0;
        if (!curves->count(lane.id)) {                          // a new lane knows what the one before it knew
            const auto known = curves->find(*newest);
            (*curves)[lane.id] = known == curves->end() ? std::vector<Curve>(count) : known->second;
            while (curves->begin()->first < lane.id - 70) curves->erase(curves->begin());
        }
        *newest = std::max(*newest, lane.id);
        std::vector<Curve>& curve = (*curves)[lane.id];

        Ints awake, quiet;
        std::vector<std::array<double, 4>> points;
        for (size_t i = 0; i < count; i++) {
            std::array<double, 4> point;
            const bool limited = run.device_point(lane, i, point);
            DeviceState& device = lane.device[i];
            const double* at = device.model.at;
            double d[3];
            move_of(point.data(), at, d);
            const double most = largest(d), vds = point[0] - point[2];
            double used = 0;
            bool replays = !limited && most <= cap && !((vds >= 0) != (at[0] >= at[2]) && std::fabs(vds) > corner);
            for (int k = 0; k < 3; k++) {
                if (std::fabs(d[k]) <= t.volt) continue;
                if (curve[i].travelled[k] + most > cap) replays = false;    // unknown, or known too far from here
                used += curve[i].weight[k] * std::fabs(d[k]);
            }
            if (replays && used * most <= 1) { std::copy(point.begin(), point.end(), device.point); quiet.push_back(i); continue; }
            awake.push_back(i);
            points.push_back(point);
        }
        std::vector<Linear> before(awake.size());
        for (size_t j = 0; j < awake.size(); j++) before[j] = lane.device[awake[j]].model;
        run.evaluate_devices(lane, awake, points);
        for (size_t j = 0; j < awake.size(); j++) {
            const Linear& now = lane.device[awake[j]].model;
            Curve& c = curve[awake[j]];
            double d[3];
            move_of(now.at, before[j].at, d);
            const double most = largest(d);
            for (int k = 0; k < 3; k++) c.travelled[k] += most;
            if (!lane.values_only && most >= 1e-6 && most <= 10 * cap) for (int k = 0; k < 3; k++) {
                if (std::fabs(d[k]) < .25 * most) continue;
                c.travelled[k] = 0;
                for (int r = 0; r < 4; r++) {
                    double g = 0, q = 0, g_all = 0, q_all = 0;
                    for (int l = 0; l < 4; l++) { g += std::fabs(now.g[4 * r + l] - before[j].g[4 * r + l]); q += std::fabs(now.c[4 * r + l] - before[j].c[4 * r + l]); g_all += std::fabs(now.g[4 * r + l]); q_all += std::fabs(now.c[4 * r + l]); }
                    c.current[k][r] = .5 * std::max(g / most, g_all / scale);
                    c.charge[k][r] = .5 * std::max(q / most, q_all / scale);
                }
            }
            const Budget b = budget_of(t, now, theta, length);
            for (int k = 0; k < 3; k++) {
                c.weight[k] = 0;
                for (int r = 0; r < 4; r++) {
                    c.weight[k] = std::max(c.weight[k], safety * c.current[k][r] / (b.current[r] + 1e-300));
                    if (length > 0) c.weight[k] = std::max(c.weight[k], safety * c.charge[k][r] / (b.charge[r] + 1e-300));
                }
            }
        }
        run.count.tests += count;
        lane.tested_devices += count;
        run.count.bytes += 96. * count;

        if (!audit) return;
        auto& note = run.count.notes;
        const Circuit& c = run.circuit;
        Vec current(c.nodes), charge(c.nodes), current_budget(c.nodes), charge_budget(c.nodes);
        for (int i : quiet) {
            const DeviceState& device = lane.device[i];
            const Linear& m = device.model;
            double v[40], at[1][4];
            std::copy(device.point, device.point + 4, at[0]);
            evaluate_points(c.cards[c.devices[i].card], 1, at, (double(*)[40])v);
            const Budget b = budget_of(t, m, theta, length);
            for (int r = 0; r < 4; r++) {
                double f = m.f[r] - v[r], q = m.q[r] - v[20 + r];
                for (int k = 0; k < 4; k++) { f += m.g[4 * r + k] * (at[0][k] - m.at[k]); q += m.c[4 * r + k] * (at[0][k] - m.at[k]); }
                const int n = c.devices[i].node[r];
                current[n] += f; charge[n] += q;
                current_budget[n] += b.current[r]; charge_budget[n] += b.charge[r];
                const double over = std::max(std::fabs(f) / (b.current[r] + 1e-22), length > 0 ? std::fabs(q) / (b.charge[r] + 1e-30) : 0);
                note["audit_asked"]++;
                note["audit_over"] += over > 1;
                note["audit_worst"] = std::max(note["audit_worst"], over);
            }
        }
        for (int u = 0; u < c.unknowns; u++) {
            const int n = c.node_of[u];
            note["audit_node"] = std::max({note["audit_node"], std::fabs(current[n]) / (current_budget[n] + 1e-22), length > 0 ? std::fabs(charge[n]) / (charge_budget[n] + 1e-30) : 0});
        }
    });
}
