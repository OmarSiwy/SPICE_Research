// The inner loop of a relaxation in small blocks over a window of steps, on a real deck with the real transistor: what each
// packing and each order costs. Blocks, levels and readers are the deck's; every transistor has its own linear model at
// every step; one sweep, level by level, solves every block once at every step (backward Euler at 1 ps).
//   visit_loop <deck.txt> <steps: 8 or 16> <rounds>
// VISIT: ns a block and step to assemble and solve from kept models. Today's: a record of 384 bytes a transistor and step
//        (branch c-iterations, ci-relax-timed at 79caaf3: its `iterate`, 64 blocks in flight). Against it: one block at a
//        time; one step at a time; tiles (a transistor's field at 8 steps is one line); the block's own equation, kept.
// MODEL: ns a transistor and step to make a model anew: today's way (gather points, copy the old record, evaluate_to,
//        learn the curvature) against eight steps of one transistor as one vector, straight from the waveforms into the tile.
// All ways solve the same equations: the largest difference of the voltages and of the models is printed.
#include "../../testbed/engine/device.hpp"
#include "common.hpp"
#include <cmath>
#include <functional>
#include <numeric>

typedef double Eight __attribute__((vector_size(64), aligned(8)));
typedef const double* const* In;
typedef double* const* Out;
extern "C" {
void transient_8(const double*, In, Out, size_t);
const double* card_table(const double*);
void evaluate_to(const double* card, int kind, size_t count, const double (*points)[4], double* const* out);
}
const int outs = 19, T = 8;
// The kernel's outputs, by rows and columns d g b (0 1 2) against the source.
const int g_at[3][3] = {{2, 3, 4}, {-1, -1, -1}, {5, -1, 6}}, f_at[3] = {0, -1, 1};
const int terminal[3] = {0, 1, 3};                          // of d g b, in d g s b
struct alignas(64) Record { double at[4], v[40]; };         // f, g, q, c in full
struct Curve { double current[3][4] = {}, charge[3][4] = {}, travelled[3] = {1e9, 1e9, 1e9}, weight[3] = {}; };

struct Part { int device, node[4]; int8_t local[4]; };
// One addition to a block's equation: `cell` of tile `device`, times sign, into `into`; kind 1: times the kept point too.
struct Op { int device; short cell, point; int into; double scale; };
struct Couple { int node, row; bool charge; };

struct Net {
    Circuit c;
    int N, D, S, G, B = 0, levels = 0;
    const double alpha = 1e12;
    Ints level_start, node_start{0}, nodes, part_start{0}, order, place;
    std::vector<Part> parts;
    double *by_step, *by_node, *charge0;                    // [step][node], [node][step]; a node's charge before the window
    Record* record; uint8_t* ref;
    double *tile, *point;                                   // [device][outs][S]; [device][3][S]
    // The block's own equation: per block `width` lines a group of eight steps: a[n] qa[n] G[nn] C[nn], then the couplings.
    Ints op_start{0}, couple_start{0}, row_start{0};
    std::vector<Op> ops;
    std::vector<Couple> couples;
    double* rows;

    explicit Net(const char* deck, int steps) : c(Circuit::read(deck)), N(c.nodes), D(c.devices.size()), S(steps), G(steps / T) {
        Ints parent(N);
        std::iota(parent.begin(), parent.end(), 0);
        std::function<int(int)> find = [&](int n) { while (parent[n] != n) n = parent[n] = parent[parent[n]]; return n; };
        auto free = [&](int n) { return c.unknown_of[n] >= 0; };
        for (const auto& r : c.resistors) if (free(r.a) && free(r.b)) parent[find(r.a)] = find(r.b);
        for (const Device& d : c.devices) if (free(d.node[0]) && free(d.node[2])) parent[find(d.node[0])] = find(d.node[2]);
        std::vector<Ints> members(N), reads(N);
        for (int n : c.node_of) members[find(n)].push_back(n);
        for (const Device& d : c.devices) for (int k : {0, 2}) if (free(d.node[k]) && free(d.node[1]) && find(d.node[k]) != find(d.node[1])) reads[find(d.node[k])].push_back(find(d.node[1]));
        Ints level(N, -1), blocks;
        std::function<int(int)> depth = [&](int b) { if (level[b] == -2) return -1; if (level[b] >= 0) return level[b]; level[b] = -2; int l = 0; for (int r : reads[b]) l = std::max(l, depth(r) + 1); return level[b] = l; };
        for (int n = 0; n < N; n++) if (!members[n].empty()) { depth(n); blocks.push_back(n); levels = std::max(levels, level[n] + 1); }
        std::stable_sort(blocks.begin(), blocks.end(), [&](int a, int b) { return level[a] < level[b]; });
        B = blocks.size();
        level_start.assign(levels + 1, 0);
        for (int b : blocks) level_start[level[b] + 1]++;
        for (int l = 0; l < levels; l++) level_start[l + 1] += level_start[l];

        std::vector<Ints> held(N);                          // node -> its transistors
        for (int i = 0; i < D; i++) for (int k = 0; k < 4; k++) if (free(c.devices[i].node[k])) { Ints& h = held[c.devices[i].node[k]]; if (h.empty() || h.back() != i) h.push_back(i); }
        place.assign(D, -1);
        Ints local(N, -1);
        std::vector<double> rail(N, NAN);
        for (const Source& s : c.sources) if (s.is_dc) rail[s.node] = s.value;
        rail[0] = 0;
        for (int root : blocks) {
            const Ints& m = members[root];
            const int n = m.size();
            if (n > 2) { std::fprintf(stderr, "a block of %d unknowns: this loop takes 1 or 2\n", n); std::exit(3); }
            for (int j = 0; j < n; j++) { local[m[j]] = j; nodes.push_back(m[j]); }
            Ints here;
            for (int node : m) here.insert(here.end(), held[node].begin(), held[node].end());
            std::sort(here.begin(), here.end()); here.erase(std::unique(here.begin(), here.end()), here.end());
            const int fixed = 2 * n + 2 * n * n, first = couples.size();
            auto coupling = [&](int node, int row, bool q) {
                for (int k = first; k < (int)couples.size(); k++) if (couples[k].node == node && couples[k].row == row && couples[k].charge == q) return fixed + k - first;
                couples.push_back({node, row, q}); return fixed + (int)couples.size() - 1 - first;
            };
            for (int i : here) {
                const Device& d = c.devices[i];
                if (place[i] < 0 && (local[d.node[0]] >= 0 || local[d.node[2]] >= 0)) { place[i] = order.size(); order.push_back(i); }
                Part p{i, {}, {}};
                for (int k = 0; k < 4; k++) { p.node[k] = d.node[k]; p.local[k] = local[d.node[k]]; }
                parts.push_back(p);
                for (int x = 0; x < 3; x++) for (int side = 0; side < 2; side++) {      // the terminal's own row, and minus it in the source's
                    const int row = local[side ? d.node[2] : d.node[terminal[x]]];
                    if (row < 0 || d.node[2] == d.node[terminal[x]]) continue;
                    const double sign = side ? -1 : 1;
                    auto value = [&](int cell, bool q) { ops.push_back({i, (short)cell, -1, q * n + row, sign}); };
                    auto slope = [&](int cell, int y, bool q) {
                        ops.push_back({i, (short)cell, (short)y, q * n + row, -sign});
                        if (d.node[terminal[y]] == d.node[2]) return;
                        for (int s = 0; s < 2; s++) {
                            const int at = s ? d.node[2] : d.node[terminal[y]];
                            const double u = s ? -sign : sign;
                            if (local[at] >= 0) ops.push_back({i, (short)cell, -1, 2 * n + q * n * n + row * n + local[at], u});
                            else if (!std::isnan(rail[at])) { if (rail[at] != 0) ops.push_back({i, (short)cell, -1, q * n + row, u * rail[at]}); }
                            else ops.push_back({i, (short)cell, -1, coupling(at, row, q), u});
                        }
                    };
                    if (f_at[x] >= 0) value(f_at[x], false);
                    value(7 + x, true);
                    for (int y = 0; y < 3; y++) { if (g_at[x][y] >= 0) slope(g_at[x][y], y, false); slope(10 + 3 * x + y, y, true); }
                }
            }
            node_start.push_back(nodes.size()); part_start.push_back(parts.size()); op_start.push_back(ops.size()); couple_start.push_back(couples.size());
            row_start.push_back(row_start.back() + fixed + couples.size() - first);
            for (int node : m) local[node] = -1;
        }
        for (int i = 0; i < D; i++) if (place[i] < 0) { place[i] = order.size(); order.push_back(i); }
        for (Part& p : parts) p.device = place[p.device];
        for (Op& o : ops) o.device = place[o.device];

        by_step = make<double>((size_t)N * S); by_node = make<double>((size_t)N * S); charge0 = make<double>(N);
        record = make<Record>((size_t)D * S); ref = make<uint8_t>((size_t)D * 16);
        tile = make<double>((size_t)D * outs * S); point = make<double>((size_t)D * 3 * S);
        rows = make<double>((size_t)row_start[B] * S);
        for (int i = 0; i < D; i++) for (int s = 0; s < S; s++) ref[i * 16 + s] = s;
        reset();
        evaluate_across(false);
        spread();
        for (int b = 0; b < B; b++) build(b);
    }
    // Digital waveforms: levels with an edge of 8 steps somewhere, and what sources give.
    void reset() {
        Random random;
        std::vector<int> source(N, -1);
        for (size_t k = 0; k < c.sources.size(); k++) source[c.sources[k].node] = k;
        for (int n = 0; n < N; n++) {
            const double from = random() % 2 ? 1.2 : 0, to = random() % 3 ? from : 1.2 - from, at = random.unit() * S, wobble = .02 * random.unit();
            for (int s = 0; s < S; s++) {
                double v = from + (to - from) * std::min(std::max((s - at) / 8 + .5, 0.), 1.) + wobble * std::sin(.9 * s + n);
                if (n == 0) v = 0; else if (source[n] >= 0) v = c.sources[source[n]].is_dc ? c.sources[source[n]].value : c.sources[source[n]].at(1e-12 * s);
                by_step[(size_t)s * N + n] = by_node[(size_t)n * S + s] = v;
            }
            charge0[n] = 1e-15 * by_node[(size_t)n * S];
        }
    }
    // Records as the testbed's library writes them, from the tiles, so that both hold one model.
    void spread() {
        for (int i = 0; i < D; i++) for (int s = 0; s < S; s++) {
            Record& m = record[(size_t)i * S + s];
            const Device& d = c.devices[order[i]];
            const double* t = tile + (size_t)i * outs * S + s;
            for (int k = 0; k < 4; k++) m.at[k] = by_node[(size_t)d.node[k] * S + s];
            std::memset(m.v, 0, sizeof m.v);
            for (int x = 0; x < 3; x++) {
                const double f = f_at[x] < 0 ? 0 : t[f_at[x] * S], q = t[(7 + x) * S];
                m.v[terminal[x]] = f; m.v[2] -= f; m.v[20 + terminal[x]] = q; m.v[22] -= q;
                for (int y = 0; y < 3; y++) {
                    const double g = g_at[x][y] < 0 ? 0 : t[g_at[x][y] * S], cc = t[(10 + 3 * x + y) * S];
                    double *a = m.v + 4, *b = m.v + 24;
                    a[4 * terminal[x] + terminal[y]] = g; a[4 * terminal[x] + 2] -= g; a[8 + terminal[y]] -= g; a[10] += g;
                    b[4 * terminal[x] + terminal[y]] = cc; b[4 * terminal[x] + 2] -= cc; b[8 + terminal[y]] -= cc; b[10] += cc;
                }
            }
        }
    }

    // ---- a visit ----

    // ci-relax-timed's `iterate`: one block at one step from its records.
    inline void from_records(int b, int s) {
        const int n = node_start[b + 1] - node_start[b];
        const int* node = &nodes[node_start[b]];
        double* x = by_step + (size_t)s * N;
        double f[2] = {}, q[2] = {}, g_[4] = {}, c_[4] = {};
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            const Part& p = parts[e];
            const Record& m = record[(size_t)p.device * S + ref[(size_t)p.device * 16 + s]];
            const double d[4] = {x[p.node[0]] - m.at[0], x[p.node[1]] - m.at[1], x[p.node[2]] - m.at[2], x[p.node[3]] - m.at[3]};
            for (int r = 0; r < 4; r++) {
                const int row = p.local[r];
                if (row < 0) continue;
                const double *g = m.v + 4 + 4 * r, *cc = m.v + 24 + 4 * r;
                f[row] += m.v[r] + g[0] * d[0] + g[1] * d[1] + g[2] * d[2] + g[3] * d[3];
                q[row] += m.v[20 + r] + cc[0] * d[0] + cc[1] * d[1] + cc[2] * d[2] + cc[3] * d[3];
                for (int t = 0; t < 4; t++) if (p.local[t] >= 0) { g_[row * n + p.local[t]] += g[t]; c_[row * n + p.local[t]] += cc[t]; }
            }
        }
        double y[2], a[4];
        for (int j = 0; j < n * n; j++) a[j] = g_[j] + alpha * c_[j];
        double* before = held.data() + 2 * (size_t)b;
        for (int j = 0; j < n; j++) y[j] = -(f[j] + alpha * (q[j] - before[j]));
        if (n == 1) y[0] /= a[0];
        else { const double det = 1 / (a[0] * a[3] - a[1] * a[2]), u = (a[3] * y[0] - a[1] * y[1]) * det; y[1] = (a[0] * y[1] - a[2] * y[0]) * det; y[0] = u; }
        for (int j = 0; j < n; j++) { x[node[j]] += y[j]; before[j] = q[j]; for (int t = 0; t < n; t++) before[j] += c_[j * n + t] * y[t]; }
    }
    std::vector<double> held;                               // by block: the charge at the step before
    void start() { held.assign(2 * (size_t)B, 0); for (int b = 0; b < B; b++) for (int j = node_start[b]; j < node_start[b + 1]; j++) held[2 * b + j - node_start[b]] = charge0[nodes[j]]; }
    void ahead(int b, int s) const { for (int e = part_start[b]; e < part_start[b + 1]; e++) { const char* m = (const char*)&record[(size_t)parts[e].device * S + s]; for (int l = 0; l < 6; l++) __builtin_prefetch(m + 64 * l); } }

    void sweep_flight(int flight) {                         // `flight` blocks of a level at once, each at its own step
        start();
        struct Item { int block, step; };
        std::vector<Item> items;
        for (int l = 0; l < levels; l++) {
            int next = level_start[l];
            auto take = [&](Item& item) { if (next == level_start[l + 1]) return false; item = {next++, 0}; ahead(item.block, 0); return true; };
            items.clear();
            for (Item item; (int)items.size() < flight && take(item);) items.push_back(item);
            while (!items.empty()) for (size_t j = 0; j < items.size();) {
                Item& item = items[j];
                from_records(item.block, item.step);
                if (++item.step < S) { ahead(item.block, item.step); j++; }
                else if (take(item)) j++;
                else { item = items.back(); items.pop_back(); }
            }
        }
    }
    void sweep_steps() { start(); for (int s = 0; s < S; s++) for (int b = 0; b < B; b++) from_records(b, s); }

    // The block's equation at eight steps from its transistors' tiles.
    void sum(int b, int g, Eight* to) const {
        for (int k = 0; k < row_start[b + 1] - row_start[b]; k++) to[k] = Eight{};
        for (int j = op_start[b]; j < op_start[b + 1]; j++) {
            const Op& o = ops[j];
            const Eight v = *(const Eight*)(tile + (size_t)o.device * outs * S + o.cell * S + T * g);
            to[o.into] += o.point < 0 ? o.scale * v : o.scale * v * *(const Eight*)(point + (size_t)o.device * 3 * S + o.point * S + T * g);
        }
    }
    void build(int b) { for (int g = 0; g < G; g++) { Eight to[64]; sum(b, g, to); std::memcpy(rows + (size_t)row_start[b] * S + (size_t)(row_start[b + 1] - row_start[b]) * T * g, to, (row_start[b + 1] - row_start[b]) * 64); } }
    // ... and its solution, all that a step does not owe the step before in vectors.
    void solve(int b, int g, const Eight* r, double* before) {
        const int n = node_start[b + 1] - node_start[b], fixed = 2 * n + 2 * n * n;
        Eight a[2] = {r[0], r[1]}, q[2] = {r[n], r[n + 1]};
        for (int k = couple_start[b]; k < couple_start[b + 1]; k++) {
            const Couple& e = couples[k];
            (e.charge ? q : a)[e.row] += r[fixed + k - couple_start[b]] * *(const Eight*)(by_node + (size_t)e.node * S + T * g);
        }
        double* x0 = by_node + (size_t)nodes[node_start[b]] * S + T * g;
        if (n == 1) {
            const Eight over = 1 / (r[2] + alpha * r[3]), base = -(a[0] + alpha * q[0]) * over, gain = alpha * over, keep = q[0] + r[3] * base, pass = r[3] * gain;
            Eight was;
            double h = before[0];
            for (int s = 0; s < T; s++) { was[s] = h; h = keep[s] + pass[s] * h; }
            before[0] = h;
            *(Eight*)x0 = base + gain * was;
        } else {
            const Eight *g_ = r + 4, *c_ = r + 8;
            const Eight m0 = g_[0] + alpha * c_[0], m1 = g_[1] + alpha * c_[1], m2 = g_[2] + alpha * c_[2], m3 = g_[3] + alpha * c_[3], det = 1 / (m0 * m3 - m1 * m2);
            const Eight i0 = m3 * det, i1 = -m1 * det, i2 = -m2 * det, i3 = m0 * det, b0 = -(a[0] + alpha * q[0]), b1 = -(a[1] + alpha * q[1]);
            const Eight y0 = i0 * b0 + i1 * b1, y1 = i2 * b0 + i3 * b1, k0 = q[0] + c_[0] * y0 + c_[1] * y1, k1 = q[1] + c_[2] * y0 + c_[3] * y1;
            const Eight p0 = alpha * (c_[0] * i0 + c_[1] * i2), p1 = alpha * (c_[0] * i1 + c_[1] * i3), p2 = alpha * (c_[2] * i0 + c_[3] * i2), p3 = alpha * (c_[2] * i1 + c_[3] * i3);
            Eight w0, w1;
            double h0 = before[0], h1 = before[1];
            for (int s = 0; s < T; s++) { w0[s] = h0; w1[s] = h1; const double u = k0[s] + p0[s] * h0 + p1[s] * h1; h1 = k1[s] + p2[s] * h0 + p3[s] * h1; h0 = u; }
            before[0] = h0; before[1] = h1;
            *(Eight*)x0 = y0 + alpha * (i0 * w0 + i1 * w1);
            *(Eight*)(by_node + (size_t)nodes[node_start[b] + 1] * S + T * g) = y1 + alpha * (i2 * w0 + i3 * w1);
        }
    }
    void sweep_tiles() { start(); for (int b = 0; b < B; b++) for (int g = 0; g < G; g++) { Eight to[64]; sum(b, g, to); solve(b, g, to, &held[2 * (size_t)b]); } }
    void sweep_rows() { start(); for (int b = 0; b < B; b++) { const int w = row_start[b + 1] - row_start[b]; for (int g = 0; g < G; g++) solve(b, g, (const Eight*)(rows + (size_t)row_start[b] * S + (size_t)w * T * g), &held[2 * (size_t)b]); } }

    // ---- a model made anew ----

    static double learn(Curve& c, const Record& now, const Record& before, double length) {     // budget.hpp's rule, as it stands
        const double* g1 = now.v + 4; const double* g0 = before.v + 4; const double* c1 = now.v + 24; const double* c0 = before.v + 24;
        double d[3], most = 0;
        for (int k = 0; k < 3; k++) { d[k] = (now.at[terminal[k]] - now.at[2]) - (before.at[terminal[k]] - before.at[2]); most = std::max(most, std::fabs(d[k])); }
        for (double& t : c.travelled) t += most;
        if (most >= 1e-6 && most <= .2) for (int k = 0; k < 3; k++) {
            if (std::fabs(d[k]) < .25 * most) continue;
            c.travelled[k] = 0;
            for (int r = 0; r < 4; r++) {
                double g = 0, q = 0, ga = 0, qa = 0;
                for (int l = 4 * r; l < 4 * r + 4; l++) { g += std::fabs(g1[l] - g0[l]); q += std::fabs(c1[l] - c0[l]); ga += std::fabs(g1[l]); qa += std::fabs(c1[l]); }
                c.current[k][r] = .5 * std::max(g / most, ga / .3); c.charge[k][r] = .5 * std::max(q / most, qa / .3);
            }
        }
        double si[4], sq[4];
        for (int r = 0; r < 4; r++) { const double volt = .03 * (1e-3 * std::fabs(now.at[r]) + 1e-6), g = std::fabs(g1[5 * r]), q = std::fabs(c1[5 * r]); si[r] = volt * (g + q / length); sq[r] = volt * q; }
        for (int k = 0; k < 3; k++) { c.weight[k] = 0; for (int r = 0; r < 4; r++) { c.weight[k] = std::max(c.weight[k], 2 * c.current[k][r] / (si[r] + 1e-300)); c.weight[k] = std::max(c.weight[k], 2 * c.charge[k][r] / (sq[r] + 1e-300)); } }
        return most;
    }
    std::vector<Curve> curve;
    // Today's way for the transistors of 64 blocks at one step each, sorted by card; each written once a sweep.
    void evaluate_records(bool learning) {
        curve.resize(D);
        const int cards = c.cards.size();
        static std::vector<std::vector<std::array<double, 4>>> points; static std::vector<std::vector<Record>> old;
        static std::vector<std::vector<int>> device; static std::vector<std::vector<double*>> out;
        points.resize(cards); old.resize(cards); device.resize(cards); out.resize(cards);
        std::vector<char> done((size_t)D * S, 0);
        for (int from = 0; from < B; from += 64) for (int s = 0; s < S; s++) {
            const double* x = by_step + (size_t)s * N;
            for (int b = from; b < std::min(B, from + 64); b++) for (int e = part_start[b]; e < part_start[b + 1]; e++) {
                const Part& p = parts[e];
                if (p.local[0] < 0 && p.local[2] < 0) continue;     // a transistor belongs to the block at its channel
                char& mark = done[(size_t)p.device * S + s];
                if (mark) continue;
                mark = 1;
                Record& m = record[(size_t)p.device * S + ref[(size_t)p.device * 16 + s]];
                const int card = c.devices[order[p.device]].card;
                if (learning) { old[card].push_back(m); device[card].push_back(p.device); }
                points[card].push_back({x[p.node[0]], x[p.node[1]], x[p.node[2]], x[p.node[3]]});
                std::memcpy(m.at, points[card].back().data(), 32);
                out[card].push_back(m.v);
            }
            for (int k = 0; k < cards; k++) {
                if (points[k].empty()) continue;
                evaluate_to(c.cards[k].words, c.cards[k].kernel, points[k].size(), (const double(*)[4])points[k].data(), out[k].data());
                if (learning) for (size_t j = 0; j < device[k].size(); j++) learn(curve[device[k][j]], *(const Record*)(out[k][j] - 4), old[k][j], 1e-9);
                points[k].clear(); old[k].clear(); device[k].clear(); out[k].clear();
            }
        }
    }
    // Eight steps of one transistor at once. The curvature: the same rule on eight steps, the worst of them kept.
    struct Curve8 { double travelled[3], weight[3], gain[3]; };
    std::vector<Curve8> curve8;
    void evaluate_across(bool learning) {
        curve8.resize(D);
        alignas(64) static double one[T], zero[T];
        for (double& v : one) v = 1;
        for (int i = 0; i < D; i++) {
            const Device& d = c.devices[order[i]];
            const double* k = card_table(c.cards[d.card].words);
            for (int g = 0; g < G; g++) {
                const double* in[16];
                for (int t = 0; t < 4; t++) in[t] = by_node + (size_t)d.node[t] * S + T * g;
                in[4] = one;
                for (int j = 5; j < 16; j++) in[j] = zero;
                double* to[outs];
                double* t = tile + (size_t)i * outs * S + T * g;
                Eight old[outs], was[3];
                if (learning) for (int j = 0; j < outs; j++) old[j] = *(const Eight*)(t + j * S);
                for (int j = 0; j < outs; j++) to[j] = t + j * S;
                transient_8(k, in, to, 0);
                Eight most{}, move[3];
                for (int y = 0; y < 3; y++) {
                    Eight& p = *(Eight*)(point + (size_t)i * 3 * S + y * S + T * g);
                    was[y] = p; p = *(const Eight*)in[terminal[y]] - *(const Eight*)in[2];
                    move[y] = p - was[y]; move[y] = move[y] < 0 ? -move[y] : move[y]; most = most > move[y] ? most : move[y];
                }
                if (!learning) continue;
                auto size = [](Eight v) { return v < 0 ? -v : v; };
                const Eight tiny = 1e-300 + Eight{}, over = 1 / (most + 1e-9);
                Eight worst{};
                for (int x = 0; x < 3; x++) {                 // by row: the slopes' change over what the node can bear
                    Eight dg{}, dc{}, ga{}, ca{};
                    for (int y = 0; y < 3; y++) {
                        if (g_at[x][y] >= 0) { const Eight now = *(const Eight*)to[g_at[x][y]]; dg += size(now - old[g_at[x][y]]); ga += size(now); }
                        const Eight now = *(const Eight*)to[10 + 3 * x + y]; dc += size(now - old[10 + 3 * x + y]); ca += size(now);
                    }
                    const Eight volt = .03 * (1e-3 * size(*(const Eight*)in[terminal[x]]) + 1e-6), gd = g_at[x][x] < 0 ? Eight{} : size(*(const Eight*)to[g_at[x][x]]), cd = size(*(const Eight*)to[10 + 4 * x]);
                    auto bigger = [](Eight u, Eight v) { return u > v ? u : v; };
                    const Eight bi = bigger(dg * over, ga * (1 / .3)) / (volt * (gd + 1e9 * cd) + tiny), bq = bigger(dc * over, ca * (1 / .3)) / (volt * cd + tiny);
                    worst = bigger(worst, bigger(bi, bq));
                }
                Curve8& c8 = curve8[i];
                for (int y = 0; y < 3; y++) { double w = 0, m = 0; for (int s = 0; s < T; s++) { if (move[y][s] >= .25 * most[s]) w = std::max(w, worst[s]); m = std::max(m, most[s]); } c8.weight[y] = w; c8.travelled[y] = m; }
            }
        }
    }
};

int main(int argc, char** argv) {
    if (argc < 4) return 2;
    Net net(argv[1], std::atoi(argv[2]));
    const int rounds = std::atoi(argv[3]);
    if (net.S != 8 && net.S != 16) return 2;
    const double visits = (double)net.B * net.S, models = (double)net.D * net.S;
    double reads = 0, own = 0;
    for (const Part& p : net.parts) { reads++; own += p.local[0] >= 0 || p.local[2] >= 0; }
    std::printf("%s: %d transistors, %d unknowns, %d blocks in %d levels; a block reads %.1f transistors (%.1f its own); its equation is %.0f bytes a step; %d steps: records %.0f MB, tiles %.0f MB, equations %.1f MB\n",
        argv[1], net.D, net.c.unknowns, net.B, net.levels, reads / net.B, own / net.B, 8. * net.row_start[net.B] / net.B, net.S, models * sizeof(Record) / 1e6, models * 22 * 8 / 1e6, 8e-6 * net.row_start[net.B] * net.S);
    Table visit, model;
    std::vector<double> answer;
    double apart = 0;
    auto time = [&](const char* name, bool node_major, auto sweep) {
        net.reset();
        const double t = now_ns();
        sweep();
        visit.add(name, (now_ns() - t) / visits);
        std::vector<double> got;
        for (int j : net.nodes) for (int s = 0; s < net.S; s++) got.push_back(node_major ? net.by_node[(size_t)j * net.S + s] : net.by_step[(size_t)s * net.N + j]);
        if (answer.empty()) answer = got;
        for (size_t j = 0; j < got.size(); j++) apart = std::max(apart, std::fabs(got[j] - answer[j]));
    };
    for (int r = 0; r < rounds; r++) {
        time("records, 64 blocks in flight (today)", false, [&] { net.sweep_flight(64); });
        time("records, 8 blocks in flight", false, [&] { net.sweep_flight(8); });
        time("records, one block at a time", false, [&] { net.sweep_flight(1); });
        time("records, one step over all blocks", false, [&] { net.sweep_steps(); });
        time("tiles, eight steps at once", true, [&] { net.sweep_tiles(); });
        time("its own equation, eight steps at once", true, [&] { net.sweep_rows(); });
        const double t = now_ns();
        for (int b = 0; b < net.B; b++) net.build(b);
        visit.add("(to make that equation anew)", (now_ns() - t) / visits);
    }
    char title[200];
    std::snprintf(title, sizeof title, "VISIT, %d steps: ns a block and step; answers apart by %.1e V", net.S, apart);
    visit.print(title);
    for (int r = 0; r < rounds; r++) for (bool learning : {false, true}) {
        net.reset();
        double t = now_ns();
        net.evaluate_records(learning);
        model.add(learning ? "records, with old copy and learning (today)" : "records, evaluation alone", (now_ns() - t) / models);
        t = now_ns();
        net.evaluate_across(learning);
        model.add(learning ? "eight steps a vector, with learning" : "eight steps a vector", (now_ns() - t) / models);
    }
    double off = 0;
    for (int i = 0; i < net.D; i++) for (int s = 0; s < net.S; s++) for (int x = 0; x < 3; x++) for (int y = 0; y < 3; y++) {
        const double a = net.record[(size_t)i * net.S + s].v[24 + 4 * terminal[x] + terminal[y]], b = net.tile[(size_t)i * outs * net.S + (10 + 3 * x + y) * net.S + s];
        off = std::max(off, std::fabs(a - b) / (std::fabs(a) + 1e-18));
    }
    std::snprintf(title, sizeof title, "MODEL, %d steps: ns a transistor and step; capacitances apart by %.1e of their size", net.S, off);
    model.print(title);
}
