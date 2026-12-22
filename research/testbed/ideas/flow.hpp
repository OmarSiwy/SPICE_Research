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
    int level = 0;                  // longest path of blocks before it, loops cut
};

struct Flow {
    std::vector<Block> blocks;      // inputs first, as far as loops allow
    int largest = 0, levels = 0;
    long backward = 0;              // gate edges that point against the order
};

// Loops of blocks of up to `merge` unknowns together become one block: a latch is one thing.
inline Flow signal_flow(const Circuit& c, int merge) {
    Ints parent(c.nodes);
    std::iota(parent.begin(), parent.end(), 0);
    std::function<int(int)> find = [&](int n) { while (parent[n] != n) n = parent[n] = parent[parent[n]]; return n; };
    auto free = [&](int n) { return c.unknown_of[n] >= 0; };
    auto join = [&](int a, int b) { if (free(a) && free(b)) parent[find(a)] = find(b); };
    for (const auto& r : c.resistors) join(r.a, r.b);
    for (const Device& d : c.devices) join(d.node[0], d.node[2]);

    std::vector<std::pair<int, int>> gates;                     // reader's node, gate node
    for (const Device& d : c.devices) for (int k : {0, 2}) if (free(d.node[k]) && free(d.node[1])) gates.push_back({d.node[k], d.node[1]});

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
            flow.largest = std::max(flow.largest, (int)b.nodes.size());
            flow.levels = std::max(flow.levels, b.level + 1);
        }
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
