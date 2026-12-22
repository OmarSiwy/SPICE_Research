// idea: cA11-latency
// name: Devices woken by the nodes they read
// changes: every node keeps the range of voltages inside which all devices at it may replay. One comparison a node finds
//          the nodes that left their range; only their devices are tested. The devices evaluated are those of r5t-R1
//          (trust=0) or of ce-trust with its radius fixed when a device is evaluated (trust=1). Rows with no device
//          evaluated keep their assembled values, each read from its devices' own cells when it is assembled (O-BA)
// class: tolerance
// bench: tran
// hooks: evaluate, assemble (wraps), predict (wraps)
// term: evaluations
// options: trust=1, theta, floor, cap, keep, kink as in ce-trust; node_price=0.05: a node's comparison in units of a device's
//          test (10 ns); trace=<file>: what wake_time.cpp replays; check=0: 1 tests every device as well and counts disagreements
// kill: under 3x less time in the test at 10,000 devices (nodes compared and devices visited, at the times that
//       research/campaign/evaluations/wake_time.cpp measures), or with trust=0 any change of steps or iterations
// kill-if: note("tran_chain_10k", "test_saving") < 3 or note("logic_10k", "test_saving") < 3
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

namespace {

struct Range { double low, high; };

struct Radius {                 // of one device
    double current = 1e30, charge = 1e30;   // curvature per volt squared; 1e30: not known
    double move = 0;            // it may replay a move of this many volts
};

struct State {
    std::vector<Radius> radius;
    std::map<long, std::vector<Range>> range;   // lane -> node ranges
    std::vector<char> fixed;                    // node held by a source that never moves, or ground
    FILE* trace = nullptr;
    std::map<long, std::vector<char>> touched;  // lane -> rows to assemble
};

double slopes(const double* now, const double* before) {
    double worst = 0;
    for (int r = 0; r < 4; r++) { double row = 0; for (int k = 0; k < 4; k++) row += std::fabs(now[4 * r + k] - before[4 * r + k]); worst = std::max(worst, row); }
    return .5 * worst;
}

double distance(const double* a, const double* b) {
    double d = 0;
    for (int k : {0, 1, 3}) d = std::max(d, std::fabs((a[k] - a[2]) - (b[k] - b[2])));
    return d;
}

} // namespace

IDEA(latency, "cA11-latency") {
    auto s = std::make_shared<State>();
    if (run.options.count("trace")) s->trace = std::fopen(run.options["trace"].c_str(), "wb");
    const bool trust = run.option("trust", 1), check = run.option("check", 0);
    const double theta = run.option("theta", .01), cap = run.option("cap", .03), keep = run.option("keep", .5), floor = run.option("floor", .1);
    const double kink = trust ? run.option("kink", 1e-4) : 0, node_price = run.option("node_price", .05);

    // May device i replay at `point`? The rule both the visit and the ranges below are made from.
    auto replays = [=](const Run& run, const Lane& lane, size_t i, const double* point) {
        const double* at = lane.device[i].model.at;
        double move = 0;
        if (trust) move = distance(point, at);
        else for (int k = 0; k < 4; k++) move = std::max(move, std::fabs(point[k] - at[k]));
        const double vds = point[0] - point[2];
        const bool crossed = (vds >= 0) != (at[0] >= at[2]) && std::fabs(vds) > kink;
        return !crossed && move <= std::max(run.tolerance.volt, s->radius[i].move);
    };
    // Tightens the ranges of a device's nodes to its own box.
    auto tighten = [=](const Run& run, const Lane& lane, std::vector<Range>& range, size_t i, int only) {
        const int* node = run.circuit.devices[i].node;
        const double* at = lane.device[i].model.at;
        const bool still = s->fixed[node[2]] || !trust;
        const double r = std::max(run.tolerance.volt, s->radius[i].move) * (still ? 1 : .5);
        for (int k = 0; k < 4; k++) {
            if (only >= 0 && node[k] != only) continue;
            Range& n = range[node[k]];
            n.low = std::max(n.low, at[k] - r);
            n.high = std::min(n.high, at[k] + r);
        }
        // Vds may not change its sign by more than `kink`. With the source still that is a limit on the drain.
        if (only >= 0 && node[0] != only && node[2] != only) return;
        const bool forward = at[0] >= at[2];
        if (s->fixed[node[2]] && node[0] != node[2]) {
            Range& n = range[node[0]];
            if (forward) n.low = std::max(n.low, at[2] - kink); else n.high = std::min(n.high, kink > 0 ? at[2] + kink : std::nextafter(at[2], -1e9));
        } else if (node[0] != node[2]) {
            const double middle = .5 * (at[0] + at[2]), half = .5 * kink;    // each side keeps to its half
            Range &d = range[node[0]], &o = range[node[2]];
            if (forward) { d.low = std::max(d.low, middle - half); o.high = std::min(o.high, middle + half); }
            else { d.high = std::min(d.high, std::nextafter(middle + half, -1e9)); o.low = std::max(o.low, std::nextafter(middle - half, 1e9)); }
        }
    };

    run.hooks.predict.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            s->range.erase(lane.id);                    // the devices came from the lane before: so do their ranges
            while (!s->range.empty() && s->range.begin()->first < lane.id - 64) s->range.erase(s->range.begin());
            while (!s->touched.empty() && s->touched.begin()->first < lane.id - 64) s->touched.erase(s->touched.begin());
        };
    });
    run.hooks.evaluate.replace(idea, [=](Run& run, Lane& lane) {
        const Circuit& c = run.circuit;
        const size_t count = lane.device.size();
        const Tolerances& t = run.tolerance;
        auto& note = run.count.notes;
        if (s->fixed.empty()) {
            s->fixed.assign(c.nodes, 0);
            s->fixed[0] = 1;
            for (const Source& source : c.sources) if (source.is_dc) s->fixed[source.node] = 1;
            s->radius.resize(count);
        }
        const bool fresh = !s->range.count(lane.id);
        std::vector<Range>& range = s->range[lane.id];
        if (fresh) {                                    // a copy of the lane before in a real loop: rebuilt here, not counted
            range.assign(c.nodes, {-1e9, 1e9});
            for (size_t i = 0; i < count; i++) tighten(run, lane, range, i, -1);
        }
        Ints visit, awake;
        static std::vector<long> mark;
        static long stamp = 0;
        mark.resize(count, -1);
        stamp++;
        long nodes = 0, left = 0;
        Ints rebuild;
        for (int n = 0; n < c.nodes; n++) {
            if (s->fixed[n]) continue;
            nodes++;
            if (lane.x[n] >= range[n].low && lane.x[n] <= range[n].high) continue;
            left++;
            rebuild.push_back(n);
            for (int i : c.devices_at[n]) if (mark[i] != stamp) { mark[i] = stamp; visit.push_back(i); }
        }
        std::sort(visit.begin(), visit.end());
        std::vector<std::array<double, 4>> points;
        std::array<double, 4> point;
        for (int i : visit) {
            const bool limited = run.device_point(lane, i, point);
            if (!limited && replays(run, lane, i, point.data())) continue;
            awake.push_back(i);
            points.push_back(point);
        }
        if (check) {
            long missed = 0;
            for (size_t i = 0; i < count; i++) {
                const bool limited = run.device_point(lane, i, point);
                if ((limited || !replays(run, lane, i, point.data())) && !std::binary_search(awake.begin(), awake.end(), (int)i)) missed++;
            }
            note["missed"] += missed;
        }
        // What replays stands at the iterate; the loop is the testbed's bookkeeping, a stamp in the matrix form needs none.
        for (size_t i = 0; i < count; i++) for (int k = 0; k < 4; k++) lane.device[i].point[k] = lane.x[c.devices[i].node[k]];
        std::vector<Linear> before(awake.size());
        for (size_t j = 0; j < awake.size(); j++) before[j] = lane.device[awake[j]].model;
        run.evaluate_devices(lane, awake, points);

        std::vector<char>& touched = s->touched[lane.id];
        if (fresh) touched.assign(c.nodes, 0);
        std::fill(touched.begin(), touched.end(), 0);
        const double per_step = t.rel * t.charge / run.longest_step;
        for (size_t j = 0; j < awake.size(); j++) {
            const int i = awake[j];
            const Linear& now = lane.device[i].model;
            for (int k = 0; k < 4; k++) touched[c.devices[i].node[k]] = 1;
            const double d = distance(now.at, before[j].at);
            Radius& r = s->radius[i];
            if (trust && d >= 1e-7) {
                const double current = slopes(now.g, before[j].g) / d, charge = slopes(now.c, before[j].c) / d;
                r.current = r.current >= 1e30 ? current : std::max(current, keep * r.current);
                r.charge = r.charge >= 1e30 ? charge : std::max(charge, keep * r.charge);
            }
            if (trust) {
                double current = 0, charge = 0;
                for (int q = 0; q < 4; q++) { current = std::max(current, std::fabs(now.f[q])); charge = std::max(charge, std::fabs(now.q[q])); }
                r.move = std::min({cap, std::sqrt(theta * std::max(t.rel * current + t.current, floor * per_step) / (r.current + 1e-300)),
                                   std::sqrt(theta * t.rel * std::max(charge, t.charge) / (r.charge + 1e-300))});
            }
        }
        // Ranges: rebuilt at the nodes that left theirs, tightened at the other nodes of the devices evaluated.
        long rebuilt = 0;
        for (int n : rebuild) {
            range[n] = {-1e9, 1e9};
            rebuilt += c.devices_at[n].size();
            for (int i : c.devices_at[n]) tighten(run, lane, range, i, n);
        }
        for (int i : awake) tighten(run, lane, range, i, -1);

        const long tests = std::lround(nodes * node_price) + visit.size() + (rebuilt + 4 * awake.size()) / 8;
        run.count.tests += tests;
        lane.tested_devices += tests;
        run.count.bytes += 24. * nodes + 96. * visit.size();
        if (FILE* f = s->trace) {                       // for wake_time.cpp: the iterate, and what was evaluated with which radius
            std::fwrite(&lane.x[0], 8, c.nodes, f);
            const int n = awake.size();
            std::fwrite(&n, 4, 1, f);
            for (int i : awake) { std::fwrite(&i, 4, 1, f); const double r = std::max(t.volt, s->radius[i].move); std::fwrite(&r, 8, 1, f); }
        }
        note["nodes_compared"] += nodes;
        note["nodes_left"] += left;
        note["visited"] += visit.size();
        note["rebuilt"] += rebuilt;
        note["devices"] += count;
        note["test_saving"] = note["devices"] / (note["nodes_compared"] * node_price + note["visited"] + (note["rebuilt"] + 4. * run.count.evaluations) / 8);
        note["quiet_rounds"] += awake.empty();
    });
    run.hooks.assemble.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            const long before = run.count.assembled;
            inner(run, lane);
            const long all = run.count.assembled - before;
            auto found = s->touched.find(lane.id);
            if (found == s->touched.end()) return;
            const Circuit& c = run.circuit;
            long stamped = 0, rows = 0;
            for (int u = 0; u < c.unknowns; u++) if (found->second[c.node_of[u]]) { rows++; stamped += 10 * c.devices_at[c.node_of[u]].size(); }
            // The right side of every row still moves with the iterate and the history: one product with the pattern.
            stamped += c.pattern.entries() / 2;
            if (stamped > all) stamped = all;
            run.count.assembled += stamped - all;
            run.count.bytes += 16. * (stamped - all);
            lane.stamped += stamped - all;
            run.count.notes["rows_touched"] += rows;
            run.count.notes["rows"] += c.unknowns;
        };
    });
}
