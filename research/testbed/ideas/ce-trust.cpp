// idea: ce-trust
// name: Replay inside a region of trust taken from the model's own curvature
// changes: as r5t-R1, but a device replays while the second-order remainder of its linear model stays under a share
//          `theta` of what ngspice's own tolerances allow, not while its terminals stay within vntol. The curvature is
//          half the change of the slopes between the device's last two evaluations over the distance between them: no
//          extra evaluation and nothing asked of the model
// class: worse (recorded 2026-12-22: at 40a2e5f up to 1.16x of ngspice's rms on an open-loop amplifier, 1.044x of its worst error on a latch
//        let go near its balance, 1.015x rms on ring_10k). For the iterates before the accepted one: ce-confirm. The rule to
//        accept on: ce-budget
// bench: tran, dc
// hooks: evaluate
// term: evaluations
// options: theta=0.01; cap=0.03: never replay a move over this many volts, since curvature grows e-fold in 35 mV;
//          keep=0.5: how much of the last curvature survives a smaller new one; kink=1e-4: Vds may change its sign
//          within this many volts of zero; share=1, floor=1: what part of the current tolerance and of the
//          charge a step the static current's remainder may take (the first run had floor=1; amplifiers with gain asked
//          for 0.1); distinct=0: over 0, devices of one card to be evaluated within this many volts of each other share
//          one evaluation (r3-dedup; its line: under 2x fewer among the devices replay leaves awake on sram_10k)
// kill: at equal error under twice the saving of r5t-R1 in evaluations on the busy group (1.37x there, so under 2.7x)
//       or on logic_1k (1.86x, so under 3.7x)
// kill-if: at_equal_error("busy", "evaluations") < 2.7 or at_equal_error("logic_1k", "evaluations") < 3.7
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

namespace {

struct Curvature { double current = 1e30, charge = 1e30, largest_current = 0, largest_charge = 0; };  // per volt squared; 1e30: not known yet

// Half the largest change of a row of slopes over the largest move: the remainder of the row is at most this times the
// square of the next move, if the curvature stays.
double curvature(const double* now, const double* before, double distance) {
    double worst = 0;
    for (int r = 0; r < 4; r++) { double row = 0; for (int k = 0; k < 4; k++) row += std::fabs(now[4 * r + k] - before[4 * r + k]); worst = std::max(worst, row); }
    return .5 * worst / distance;
}

double distance(const double* a, const double* b) {      // of the voltages from the source: the common level changes nothing
    double d = 0;
    for (int k : {0, 1, 3}) d = std::max(d, std::fabs((a[k] - a[2]) - (b[k] - b[2])));
    return d;
}

} // namespace

IDEA(trust, "ce-trust") {
    auto known = std::make_shared<std::vector<Curvature>>();
    const double theta = run.option("theta", .01), cap = run.option("cap", .03), keep = run.option("keep", .5), kink = run.option("kink", 1e-4);
    const double share = run.option("share", 1), floor = run.option("floor", .1), distinct = run.option("distinct", 0);
    run.hooks.evaluate.replace(idea, [=](Run& run, Lane& lane) {
        known->resize(lane.device.size());
        const Tolerances& t = run.tolerance;
        const double per_step = lane.formula.a > 0 ? t.rel * t.charge / lane.h : 0;
        Ints awake;
        std::vector<std::array<double, 4>> points;
        for (size_t i = 0; i < lane.device.size(); i++) {
            std::array<double, 4> point;
            const bool limited = run.device_point(lane, i, point);
            DeviceState& device = lane.device[i];
            const double* at = device.model.at;
            const Curvature& c = (*known)[i];
            const double move = distance(point.data(), at), square = move * move, vds = point[0] - point[2];
            const bool crossed = (vds >= 0) != (at[0] >= at[2]) && std::fabs(vds) > kink;
            const bool near = move <= t.volt || (move <= cap && square * c.current <= theta * std::max(share * (t.rel * c.largest_current + t.current), floor * per_step)
                                                 && square * c.charge <= theta * t.rel * std::max(c.largest_charge, t.charge));
            if (!limited && !crossed && near) { std::copy(point.begin(), point.end(), device.point); continue; }
            awake.push_back(i);
            points.push_back(point);
        }
        std::vector<Linear> before(awake.size());
        for (size_t j = 0; j < awake.size(); j++) before[j] = lane.device[awake[j]].model;
        if (distinct > 0) {
            std::map<std::array<long, 4>, int> first;       // state -> the device evaluated for it
            Ints chosen;
            std::vector<int> from(awake.size());
            std::vector<std::array<double, 4>> at;
            for (size_t j = 0; j < awake.size(); j++) {
                const auto& v = points[j];
                std::array<long, 4> state{run.circuit.devices[awake[j]].card, std::lround((v[0] - v[2]) / distinct), std::lround((v[1] - v[2]) / distinct), std::lround((v[3] - v[2]) / distinct)};
                auto [entry, fresh] = first.insert({state, j});
                if (fresh) { chosen.push_back(awake[j]); at.push_back(v); }
                from[j] = entry->second;
            }
            run.evaluate_devices(lane, chosen, at);
            for (size_t j = 0; j < awake.size(); j++) {
                if (from[j] == (int)j) continue;
                DeviceState& mine = lane.device[awake[j]];
                mine.model = lane.device[awake[from[j]]].model;
                for (double& v : mine.model.at) v += points[j][2] - points[from[j]][2];   // nothing depends on the common level
                std::copy(points[j].begin(), points[j].end(), mine.point);
            }
            run.count.notes["shared"] += awake.size() - chosen.size();
        } else run.evaluate_devices(lane, awake, points);
        if (!lane.values_only) for (size_t j = 0; j < awake.size(); j++) {
            const Linear& now = lane.device[awake[j]].model;
            Curvature& c = (*known)[awake[j]];
            const double d = distance(now.at, before[j].at);
            c.largest_current = c.largest_charge = 0;
            for (int r = 0; r < 4; r++) { c.largest_current = std::max(c.largest_current, std::fabs(now.f[r])); c.largest_charge = std::max(c.largest_charge, std::fabs(now.q[r])); }
            if (d < 1e-7) continue;
            const double current = curvature(now.g, before[j].g, d), charge = curvature(now.c, before[j].c, d);
            c.current = c.current >= 1e30 ? current : std::max(current, keep * c.current);
            c.charge = c.charge >= 1e30 ? charge : std::max(charge, keep * c.charge);
        }
        run.count.tests += lane.device.size();
        lane.tested_devices += lane.device.size();
        run.count.bytes += 96. * lane.device.size();
    });
}
