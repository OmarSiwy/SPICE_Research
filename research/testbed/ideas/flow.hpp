// The circuit as blocks in signal-flow order: nodes joined by a resistor or a channel form a block; a block reads the
// nodes at the gates of its transistors. Gates and capacitors do not join. For relaxation ideas.
#pragma once
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <functional>
#include <numeric>

struct Block {
    Ints nodes;                     // its unknown nodes
    Ints devices;                   // every device with a terminal here
    Ints resistors, capacitors;     // likewise
    Ints reads;                     // nodes of other blocks that its equations hold (sources left out)
    bool mesh = false;              // a wire mesh that feeds many transistors: linear, cut from their channels
    int level = 0;                  // longest path of blocks before it, loops cut
};

struct Flow {
    std::vector<Block> blocks;      // inputs first, as far as loops allow
    int largest = 0, levels = 0, mesh = 0;
    long backward = 0;              // gate edges that point against the order
};

// Loops of blocks of up to `merge` unknowns together become one block: a latch is one thing. Wires of over `rail` nodes in
// one piece are a mesh: transistors on it are not joined by it, it does not count in the order, and it comes last.
inline Flow signal_flow(const Circuit& c, int merge, int rail = 1 << 30) {
    Ints parent(c.nodes);
    std::iota(parent.begin(), parent.end(), 0);
    std::function<int(int)> find = [&](int n) { while (parent[n] != n) n = parent[n] = parent[parent[n]]; return n; };
    auto free = [&](int n) { return c.unknown_of[n] >= 0; };
    auto join = [&](int a, int b) { if (free(a) && free(b)) parent[find(a)] = find(b); };
    for (const auto& r : c.resistors) join(r.a, r.b);
    std::vector<char> on_mesh(c.nodes, 0);
    {
        Ints size(c.nodes, 0);
        for (int n : c.node_of) size[find(n)]++;
        for (int n : c.node_of) on_mesh[n] = size[find(n)] > rail;
    }
    for (const Device& d : c.devices) if (!on_mesh[d.node[0]] && !on_mesh[d.node[2]]) join(d.node[0], d.node[2]);

    std::vector<std::pair<int, int>> gates;                     // reader's node, gate node
    for (const Device& d : c.devices) for (int k : {0, 2}) if (free(d.node[k]) && free(d.node[1]) && !on_mesh[d.node[k]] && !on_mesh[d.node[1]]) gates.push_back({d.node[k], d.node[1]});

    // Two rounds: components, then loops of them merged, then the order.
    Flow flow;
    for (int round = 0; round < 2; round++) {
        Ints id(c.nodes, -1), members;
        int count = 0;
        for (int n : c.node_of) { const int root = find(n); if (id[root] < 0) { id[root] = count++; members.push_back(root); } id[n] = id[root]; }
        std::vector<Ints> reads(count);
        for (auto [to, from] : gates) if (id[to] != id[from]) reads[id[to]].push_back(id[from]);
        for (Ints& r : reads) { std::sort(r.begin(), r.end()); r.erase(std::unique(r.begin(), r.end()), r.end()); }
        Ints size(count, 0);
        for (int n : c.node_of) size[id[n]]++;
        Ints number(count, 0), low(count, 0), stack, finished;
        std::vector<char> open(count, 0);
        int next = 0;
        struct Visit { int block; size_t edge; };
        for (int root = 0; root < count; root++) {
            if (number[root]) continue;
            std::vector<Visit> path{{root, 0}};
            number[root] = low[root] = ++next; stack.push_back(root); open[root] = 1;
            while (!path.empty()) {
                const int b = path.back().block;
                if (path.back().edge < reads[b].size()) {
                    const int m = reads[b][path.back().edge++];
                    if (!number[m]) { number[m] = low[m] = ++next; stack.push_back(m); open[m] = 1; path.push_back({m, 0}); }
                    else if (open[m]) low[b] = std::min(low[b], number[m]);
                    continue;
                }
                finished.push_back(b);                          // after everything it reads, but for loops
                if (low[b] == number[b]) {
                    Ints loop;
                    int m;
                    do { m = stack.back(); stack.pop_back(); open[m] = 0; loop.push_back(m); } while (m != b);
                    int unknowns = 0;
                    for (int l : loop) unknowns += size[l];
                    if (round == 0 && loop.size() > 1 && unknowns <= merge) for (int l : loop) parent[find(members[l])] = find(members[loop[0]]);
                }
                path.pop_back();
                if (!path.empty()) low[path.back().block] = std::min(low[path.back().block], low[b]);
            }
        }
        if (round == 0) continue;
        std::stable_partition(finished.begin(), finished.end(), [&](int b) { return !on_mesh[members[b]]; });
        Ints place(count);
        for (int k = 0; k < count; k++) place[finished[k]] = k;
        flow.blocks.resize(count);
        for (int n : c.node_of) flow.blocks[place[id[n]]].nodes.push_back(n);
        auto touch = [&](Ints Block::*list, int element, std::initializer_list<int> nodes) {
            Ints seen;
            for (int n : nodes) if (free(n)) { const int b = place[id[n]]; if (std::find(seen.begin(), seen.end(), b) == seen.end()) { seen.push_back(b); (flow.blocks[b].*list).push_back(element); } }
        };
        for (size_t i = 0; i < c.devices.size(); i++) touch(&Block::devices, i, {c.devices[i].node[0], c.devices[i].node[1], c.devices[i].node[2], c.devices[i].node[3]});
        for (size_t i = 0; i < c.resistors.size(); i++) touch(&Block::resistors, i, {c.resistors[i].a, c.resistors[i].b});
        for (size_t i = 0; i < c.capacitors.size(); i++) touch(&Block::capacitors, i, {c.capacitors[i].a, c.capacitors[i].b});
        for (int k = 0; k < count; k++) {
            Block& b = flow.blocks[k];
            auto read = [&](int n) { if (free(n) && place[id[n]] != k) b.reads.push_back(n); };
            for (int i : b.devices) for (int n : c.devices[i].node) read(n);
            for (int i : b.capacitors) { read(c.capacitors[i].a); read(c.capacitors[i].b); }
            std::sort(b.reads.begin(), b.reads.end());
            b.reads.erase(std::unique(b.reads.begin(), b.reads.end()), b.reads.end());
            for (int from : reads[finished[k]]) { if (place[from] < k) b.level = std::max(b.level, flow.blocks[place[from]].level + 1); else flow.backward++; }
            b.mesh = on_mesh[b.nodes[0]];
            if (!b.mesh) { flow.largest = std::max(flow.largest, (int)b.nodes.size()); flow.levels = std::max(flow.levels, b.level + 1); }
            else flow.mesh = std::max(flow.mesh, (int)b.nodes.size());
        }
        for (Block& b : flow.blocks) if (b.mesh) b.level = flow.levels;
        if (flow.mesh) flow.levels++;
    }
    return flow;
}

// a x = y, dense, rows exchanged; `a` is lost. False where a pivot is nothing.
inline bool solve_dense(int n, Vec& a, Vec& y) {
    for (int k = 0; k < n; k++) {
        int pivot = k;
        for (int r = k + 1; r < n; r++) if (std::fabs(a[r * n + k]) > std::fabs(a[pivot * n + k])) pivot = r;
        if (!(std::fabs(a[pivot * n + k]) > 0)) return false;
        if (pivot != k) { for (int j = k; j < n; j++) std::swap(a[k * n + j], a[pivot * n + j]); std::swap(y[k], y[pivot]); }
        for (int r = k + 1; r < n; r++) {
            const double l = a[r * n + k] / a[k * n + k];
            if (l == 0) continue;
            for (int j = k + 1; j < n; j++) a[r * n + j] -= l * a[k * n + j];
            y[r] -= l * y[k];
        }
    }
    for (int k = n - 1; k >= 0; k--) { for (int j = k + 1; j < n; j++) y[k] -= a[k * n + j] * y[j]; y[k] /= a[k * n + k]; }
    return true;
}

// One time step (or operating point) of one block, everything outside it held at `x`: Newton with full local slopes.
// `past`: by node, the part of the charge current that the earlier points fix; empty at an operating point.
struct LocalSolver {
    Ints column;
    std::vector<std::array<double, 4>> points;
    Vec a, y, charge;

    // Returns the iterations taken. `clamp` volts bound a move.
    int solve(Run& run, Lane& lane, const Block& block, Vec& x, double alpha, const Vec& past, int most, double clamp, double enough = .1) {
        const Circuit& c = run.circuit;
        const Tolerances& t = run.tolerance;
        const int n = block.nodes.size();
        column.resize(c.nodes, -1);
        for (int j = 0; j < n; j++) column[block.nodes[j]] = j;
        points.resize(block.devices.size());
        int iteration = 0;
        while (iteration < most) {
            iteration++;
            for (size_t j = 0; j < block.devices.size(); j++) for (int q = 0; q < 4; q++) points[j][q] = x[c.devices[block.devices[j]].node[q]];
            run.evaluate_devices(lane, block.devices, points);
            a.assign(n * n, 0); y.assign(n, 0);
            for (int i : block.devices) {
                const Linear& m = lane.device[i].model;
                const int* node = c.devices[i].node;
                for (int r = 0; r < 4; r++) {
                    const int row = column[node[r]];
                    if (row < 0) continue;
                    y[row] -= m.f[r] + alpha * m.q[r];
                    for (int q = 0; q < 4; q++) if (column[node[q]] >= 0) a[row * n + column[node[q]]] += m.g[4 * r + q] + alpha * m.c[4 * r + q];
                }
            }
            auto two = [&](const TwoTerminal& e, double g) {
                const double i = g * (x[e.a] - x[e.b]);
                const int p = column[e.a], q = column[e.b];
                if (p >= 0) { y[p] -= i; a[p * n + p] += g; if (q >= 0) a[p * n + q] -= g; }
                if (q >= 0) { y[q] += i; a[q * n + q] += g; if (p >= 0) a[q * n + p] -= g; }
            };
            for (int i : block.resistors) two(c.resistors[i], 1 / c.resistors[i].value);
            if (alpha > 0) for (int i : block.capacitors) two(c.capacitors[i], alpha * c.capacitors[i].value);
            for (int j = 0; j < n; j++) { if (!past.empty()) y[j] -= past[block.nodes[j]]; a[j * n + j] += 1e-12; }
            if (!solve_dense(n, a, y)) break;
            const long pairs = (long)n * n * n / 3 + 1, entries = (long)n * n + n;
            run.count.factor_pairs += pairs; run.count.solve_entries += entries;
            lane.pairs += pairs; lane.solved += entries;
            double worst = 0;
            for (int j = 0; j < n; j++) {
                const int m = block.nodes[j];
                if (!std::isfinite(y[j])) { for (int k = 0; k < n; k++) column[block.nodes[k]] = -1; return -iteration; }
                worst = std::max(worst, std::fabs(y[j]) / (t.rel * std::max(std::fabs(x[m] + y[j]), std::fabs(x[m])) + t.volt));
                x[m] += std::min(std::max(y[j], -clamp), clamp);
            }
            if (worst <= enough) break;
        }
        for (int m : block.nodes) column[m] = -1;
        return iteration;
    }
};
