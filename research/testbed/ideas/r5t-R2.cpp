// idea: r5t-R2
// name: Torn-rail start (with the wave-order start, r3-P4)
// changes: every node a source holds through resistors takes the voltage of its nearest source; the rest is solved block
//          by block in signal-flow order; ngspice's Newton then starts from that point under its own test
// class: tolerance (a start only)
// bench: op
// hooks: start
// term: iterations
// kill: over 5 Newton iterations on op_mesh_1k
// kill-if: iterations("op_mesh_1k") > 5
// record: 2 iterations on op_mesh_1k against ngspice's 26; 2 on op_chain_100 against 30 (r5 timeloop 2.2, BENCH 24)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <functional>
#include <queue>

namespace {

struct Edge { int to; double siemens; };

// Per node, the source node whose value it takes through resistors, or -1. Ground is node 0 and holds like a source.
Ints held_nodes(Run& run, Lane& probe, const std::vector<std::vector<Edge>>& wires) {
    const Circuit& c = run.circuit;
    Ints origin(c.nodes, -1);
    Vec distance(c.nodes, 1e300);
    using Entry = std::pair<double, int>;
    std::priority_queue<Entry, std::vector<Entry>, std::greater<Entry>> queue;
    for (int n = 0; n < c.nodes; n++) if (c.source_of[n] >= 0 || n == 0) { origin[n] = n; distance[n] = 0; queue.push({0, n}); }
    while (!queue.empty()) {
        auto [d, n] = queue.top();
        queue.pop();
        if (d > distance[n]) continue;
        for (const Edge& e : wires[n]) if (d + 1 / e.siemens < distance[e.to]) { distance[e.to] = d + 1 / e.siemens; origin[e.to] = origin[n]; queue.push({distance[e.to], e.to}); }
    }
    // A node stays held while its wires to nodes held at the same source outweigh everything else on it, devices included
    // (at the cold start's point). One freed node may free its neighbours.
    Vec others(c.nodes, 0);
    for (size_t i = 0; i < c.devices.size(); i++)
        for (int r = 0; r < 4; r++) others[c.devices[i].node[r]] += std::fabs(probe.device[i].model.g[5 * r]);
    for (bool again = true; again;) {
        again = false;
        for (int n = 1; n < c.nodes; n++) {
            if (origin[n] < 0 || origin[n] == n) continue;
            double same = 0, rest = others[n];
            for (const Edge& e : wires[n]) (origin[e.to] == origin[n] ? same : rest) += e.siemens;
            if (same <= rest) { origin[n] = -1; again = true; }
        }
    }
    return origin;
}

// The free nodes in blocks, every block after those it reads (Tarjan's algorithm gives them in that order).
std::vector<Ints> blocks_in_order(const Circuit& c, const std::vector<char>& free, const std::vector<std::vector<Edge>>& wires) {
    std::vector<Ints> reads(c.nodes);
    for (const Device& d : c.devices)
        for (int row : {d.node[0], d.node[2]}) for (int column : d.node) if (free[row] && free[column] && row != column) reads[row].push_back(column);
    for (int n = 0; n < c.nodes; n++) if (free[n]) for (const Edge& e : wires[n]) if (free[e.to]) reads[n].push_back(e.to);
    std::vector<Ints> blocks;
    Ints number(c.nodes, 0), low(c.nodes, 0), stack;
    std::vector<char> open(c.nodes, 0);
    int next = 0;
    struct Visit { int node; size_t edge; };
    for (int root = 0; root < c.nodes; root++) {
        if (!free[root] || number[root]) continue;
        std::vector<Visit> path{{root, 0}};
        while (!path.empty()) {
            Visit& v = path.back();
            const int n = v.node;
            if (v.edge == 0 && !number[n]) { number[n] = low[n] = ++next; stack.push_back(n); open[n] = 1; }
            if (v.edge < reads[n].size()) {
                const int m = reads[n][v.edge++];
                if (!number[m]) path.push_back({m, 0});
                else if (open[m]) low[n] = std::min(low[n], number[m]);
                continue;
            }
            if (low[n] == number[n]) {
                Ints block;
                int m;
                do { m = stack.back(); stack.pop_back(); open[m] = 0; block.push_back(m); } while (m != n);
                blocks.push_back(block);
            }
            path.pop_back();
            if (!path.empty()) low[path.back().node] = std::min(low[path.back().node], low[n]);
        }
    }
    return blocks;
}

// Newton on one block with everything it reads fixed; a dense solve with row pivoting, updates clamped.
void solve_block(Run& run, Lane& lane, const Ints& block, const std::vector<std::vector<Edge>>& wires) {
    const Circuit& c = run.circuit;
    const int n = block.size();
    Ints devices, column(c.nodes, -1);
    for (int k = 0; k < n; k++) { column[block[k]] = k; for (int i : c.devices_at[block[k]]) devices.push_back(i); }
    std::sort(devices.begin(), devices.end());
    devices.erase(std::unique(devices.begin(), devices.end()), devices.end());
    std::vector<std::array<double, 4>> points(devices.size());
    Vec a(n * n), y(n);
    for (int iteration = 0; iteration < 60; iteration++) {
        for (size_t j = 0; j < devices.size(); j++) for (int k = 0; k < 4; k++) points[j][k] = lane.x[c.devices[devices[j]].node[k]];
        run.evaluate_devices(lane, devices, points);
        std::fill(a.begin(), a.end(), 0);
        std::fill(y.begin(), y.end(), 0);
        for (int i : devices)
            for (int r = 0; r < 4; r++) {
                const int row = column[c.devices[i].node[r]];
                if (row < 0) continue;
                y[row] -= lane.device[i].model.f[r];
                for (int k = 0; k < 4; k++) { const int col = column[c.devices[i].node[k]]; if (col >= 0) a[row * n + col] += lane.device[i].model.g[4 * r + k]; }
            }
        for (int row = 0; row < n; row++) {
            a[row * n + row] += 1e-12;
            for (const Edge& e : wires[block[row]]) {
                y[row] -= e.siemens * (lane.x[block[row]] - lane.x[e.to]);
                a[row * n + row] += e.siemens;
                if (column[e.to] >= 0) a[row * n + column[e.to]] -= e.siemens;
            }
        }
        for (int k = 0; k < n; k++) {
            int pivot = k;
            for (int r = k + 1; r < n; r++) if (std::fabs(a[r * n + k]) > std::fabs(a[pivot * n + k])) pivot = r;
            if (pivot != k) { for (int j = 0; j < n; j++) std::swap(a[k * n + j], a[pivot * n + j]); std::swap(y[k], y[pivot]); }
            for (int r = k + 1; r < n; r++) {
                const double l = a[r * n + k] / a[k * n + k];
                if (l == 0) continue;
                for (int j = k; j < n; j++) a[r * n + j] -= l * a[k * n + j];
                y[r] -= l * y[k];
            }
        }
        for (int k = n - 1; k >= 0; k--) { for (int j = k + 1; j < n; j++) y[k] -= a[k * n + j] * y[j]; y[k] /= a[k * n + k]; }
        run.count.factor_pairs += (long)n * n * n / 3;
        run.count.solve_entries += (long)n * n;
        lane.pairs += (long)n * n * n / 3;
        lane.solved += (long)n * n;
        run.end_round_of(lane);                            // block after block: exact for a chain, too dear for a wide circuit
        run.count.notes["block_iterations"]++;
        double worst = 0;
        for (int k = 0; k < n; k++) {
            if (!std::isfinite(y[k])) return;
            const double x = lane.x[block[k]], step = std::min(std::max(y[k], -.3), .3);
            worst = std::max(worst, std::fabs(y[k]) / (run.tolerance.rel * std::max(std::fabs(x), std::fabs(x + step)) + run.tolerance.volt));
            lane.x[block[k]] += step;
        }
        if (worst <= 1) return;
    }
    run.count.notes["blocks_unsettled"]++;
}

} // namespace

IDEA(torn_start, "r5t-R2") {
    run.hooks.start.replace(idea, [](Run& run, Lane& lane) {
        const Circuit& c = run.circuit;
        std::vector<std::vector<Edge>> wires(c.nodes);
        for (const TwoTerminal& r : c.resistors) { wires[r.a].push_back({r.b, 1 / r.value}); wires[r.b].push_back({r.a, 1 / r.value}); }
        std::fill(lane.x.begin(), lane.x.end(), 0);
        for (size_t s = 0; s < c.sources.size(); s++) lane.x[c.sources[s].node] = run.source_at(s, 0);

        // One probe of every device, half on: enough to weigh a device against a wire.
        Ints all(c.devices.size());
        std::vector<std::array<double, 4>> points(all.size());
        for (size_t i = 0; i < all.size(); i++) { all[i] = i; const double s = c.devices[i].sign; points[i] = {s * .1, s * .6, 0, 0}; }
        run.evaluate_devices(lane, all, points);

        run.end_round_of(lane);
        const Ints origin = held_nodes(run, lane, wires);
        std::vector<char> free(c.nodes, 0);
        for (int n = 1; n < c.nodes; n++) { if (origin[n] >= 0) lane.x[n] = lane.x[origin[n]]; else free[n] = 1; }
        for (const Nodeset& set : c.nodesets) if (free[set.node]) lane.x[set.node] = set.volts;
        const std::vector<Ints> blocks = blocks_in_order(c, free, wires);
        size_t widest = 0;
        for (const Ints& block : blocks) { widest = std::max(widest, block.size()); solve_block(run, lane, block, wires); }
        run.count.notes["blocks"] = blocks.size();
        run.count.notes["widest_block"] = widest;
        return true;
    });
}
