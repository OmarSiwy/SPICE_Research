// Wire ladders eliminated exactly: chains of nodes with two resistors each and capacitance to ground alone, so that nothing
// but the chain's two ends touches a device. For a step of coefficient a an inner voltage is
//
//     x = p + alpha v_left + beta v_right
//
// alpha and beta depend on a, p on the step's history; only the ends stay in the system of an iteration. Not an
// approximation: it is Gauss's elimination of the inner nodes, done once where they are linear. Eight ladders of one length
// go through together.
#pragma once
#include "circuit.hpp"
#include <algorithm>
#include <array>
#include <vector>

namespace wires {

struct Ladders {
    static const int W = 8;
    typedef double Eight __attribute__((vector_size(64)));
    struct Group {
        int length;                             // inner nodes
        size_t at;                              // its first place in the arrays by node, `length` places
        std::array<int, W> left, right;
        std::array<std::array<int, W>, 4> slot; // of the matrix: left-left, left-right, right-left, right-right
        Eight real;                             // 1; 0 for a lane that only fills up
        Eight g_last;                           // of the last resistor; the others by node, each towards the left
        Eight y[4];
    };
    std::vector<Group> groups;
    std::vector<std::array<int, W>> node;
    std::vector<Eight> g, c, pivot, alpha, beta, p;
    std::vector<char> inner;                    // by node
    Ints resistors, capacitors;                 // what stays outside the ladders
    int count = 0;                              // inner nodes
    double made_for = -1;

    void find(const Circuit& circuit) {
        const int n = circuit.nodes;
        struct Chain { std::vector<int> nodes; std::vector<double> g, c; };
        std::vector<std::array<int, 2>> two(n, {-1, -1});
        Ints met(n, 0);
        Vec to_ground(n, 0);
        inner.assign(n, 1);
        inner[0] = 0;
        for (const Device& d : circuit.devices) for (int k : d.node) inner[k] = 0;
        for (const auto& s : circuit.sources) inner[s.node] = 0;
        for (size_t k = 0; k < circuit.resistors.size(); k++) for (int e : {circuit.resistors[k].a, circuit.resistors[k].b}) { if (met[e] < 2) two[e][met[e]] = k; met[e]++; }
        for (const TwoTerminal& e : circuit.capacitors) {
            if (e.a && e.b) inner[e.a] = inner[e.b] = 0;
            to_ground[e.a] += e.value; to_ground[e.b] += e.value;
        }
        for (int k = 0; k < n; k++) if (met[k] != 2) inner[k] = 0;
        auto other = [&](int r, int from) { const TwoTerminal& e = circuit.resistors[r]; return e.a == from ? e.b : e.a; };
        std::vector<Chain> chains;
        std::vector<char> seen(n, 0), taken(circuit.resistors.size(), 0);
        for (size_t r0 = 0; r0 < circuit.resistors.size(); r0++) for (int end : {circuit.resistors[r0].a, circuit.resistors[r0].b}) {
            int at = other(r0, end), r = r0;
            if (inner[end] || !inner[at] || seen[at]) continue;
            Chain chain{{end}, {}, {}};
            while (inner[at]) { seen[at] = 1; chain.nodes.push_back(at); chain.g.push_back(1 / circuit.resistors[r].value); chain.c.push_back(to_ground[at]); r = two[at][two[at][0] == r]; at = other(r, at); }
            chain.nodes.push_back(at); chain.g.push_back(1 / circuit.resistors[r].value);
            if (at == end) { for (size_t k = 1; k + 1 < chain.nodes.size(); k++) seen[chain.nodes[k]] = 2; continue; }
            chains.push_back(std::move(chain));
        }
        for (int k = 0; k < n; k++) if (seen[k] != 1) inner[k] = 0;      // rings, and chains back to where they began, stay
        for (int k = 0; k < n; k++) count += inner[k];
        for (size_t k = 0; k < circuit.resistors.size(); k++) if (!inner[circuit.resistors[k].a] && !inner[circuit.resistors[k].b]) resistors.push_back(k);
        for (size_t k = 0; k < circuit.capacitors.size(); k++) if (!inner[circuit.capacitors[k].a] && !inner[circuit.capacitors[k].b]) capacitors.push_back(k);
        std::stable_sort(chains.begin(), chains.end(), [](const Chain& a, const Chain& b) { return a.nodes.size() < b.nodes.size(); });
        for (size_t k = 0; k < chains.size();) {
            size_t to = k;
            while (to < chains.size() && to < k + W && chains[to].nodes.size() == chains[k].nodes.size()) to++;
            Group q{(int)chains[k].nodes.size() - 2, node.size(), {}, {}, {}, {}, {}, {}};
            node.resize(q.at + q.length); g.resize(node.size()); c.resize(node.size());
            for (int l = 0; l < W; l++) {
                const Chain& from = chains[std::min(k + l, to - 1)];
                q.real[l] = k + l < to;
                q.left[l] = from.nodes.front(); q.right[l] = from.nodes.back();
                q.g_last[l] = from.g.back();
                for (int j = 0; j < q.length; j++) { node[q.at + j][l] = from.nodes[j + 1]; g[q.at + j][l] = from.g[j]; c[q.at + j][l] = from.c[j]; }
            }
            groups.push_back(q);
            k = to;
        }
        pivot.resize(node.size()); alpha.resize(node.size()); beta.resize(node.size()); p.resize(node.size());
    }

    // Once for each length of step.
    void prepare(double a) {
        if (a == made_for) return;
        made_for = a;
        for (Group& q : groups) {
            const int m = q.length;
            Eight *d = &pivot[q.at], *al = &alpha[q.at], *be = &beta[q.at];
            const Eight *gs = &g[q.at], *cs = &c[q.at];
            const Eight nought = {}, one = nought + 1;
            auto right = [&](int j) -> const Eight& { return j + 1 < m ? gs[j + 1] : q.g_last; };
            for (int j = 0; j < m; j++) {                       // pivots inverted; alpha and beta forwards
                Eight v = gs[j] + right(j) + a * cs[j];
                if (j) v -= gs[j] * gs[j] * d[j - 1];
                d[j] = one / v;
                al[j] = j ? gs[j] * d[j - 1] * al[j - 1] : gs[0];
                be[j] = j == m - 1 ? q.g_last : nought;
            }
            for (int j = m - 1; j >= 0; j--) {
                al[j] = d[j] * (j + 1 < m ? al[j] + gs[j + 1] * al[j + 1] : al[j]);
                be[j] = d[j] * (j + 1 < m ? be[j] + gs[j + 1] * be[j + 1] : be[j]);
            }
            q.y[0] = gs[0] * (one - al[0]); q.y[1] = -gs[0] * be[0];
            q.y[2] = -q.g_last * al[m - 1]; q.y[3] = q.g_last * (one - be[m - 1]);
        }
    }
    // Once a step: what the inner nodes' history (the current into each capacitor at zero volts) does alone.
    void remember(const Vec& history, int first, int last) {
        for (int k = first; k < last; k++) {
            const Group& q = groups[k];
            const int m = q.length;
            Eight* x = &p[q.at];
            const Eight *d = &pivot[q.at], *gs = &g[q.at];
            for (int j = 0; j < m; j++) {
                const std::array<int, W>& at = node[q.at + j];
                Eight h;
                for (int l = 0; l < W; l++) h[l] = -history[at[l]];
                x[j] = j ? h + gs[j] * d[j - 1] * x[j - 1] : h;
            }
            for (int j = m - 1; j >= 0; j--) x[j] = d[j] * (j + 1 < m ? x[j] + gs[j + 1] * x[j + 1] : x[j]);
        }
    }
    // The inner voltages that belong to the ends' in `at`: out[n] = x - from[n], or x itself where `from` is null.
    void inside(const double* left, const double* from, double* out, int first, int last) const {
        for (int k = first; k < last; k++) {
            const Group& q = groups[k];
            Eight v, u;
            for (int l = 0; l < W; l++) { v[l] = left[q.left[l]]; u[l] = left[q.right[l]]; }
            for (int j = 0; j < q.length; j++) {
                const Eight x = p[q.at + j] + alpha[q.at + j] * v + beta[q.at + j] * u;
                const std::array<int, W>& at = node[q.at + j];
                if (from) for (int l = 0; l < W; l++) out[at[l]] = x[l] - from[at[l]];
                else for (int l = 0; l < W; l++) out[at[l]] = x[l];
            }
        }
    }
    // What the ladders add to the matrix, and to the currents out of their ends at `at` (inner voltages in place there).
    void assemble(const double* at, double* into, double* nodes, int first, int last) const {
        for (int k = first; k < last; k++) {
            const Group& q = groups[k];
            const std::array<int, W>&l_ = node[q.at], &r_ = node[q.at + q.length - 1];
            for (int l = 0; l < W; l++) if (q.real[l] != 0) {
                nodes[q.left[l]] += g[q.at][l] * (at[q.left[l]] - at[l_[l]]);
                nodes[q.right[l]] += q.g_last[l] * (at[q.right[l]] - at[r_[l]]);
                for (int e = 0; e < 4; e++) if (q.slot[e][l] >= 0) into[q.slot[e][l]] += q.y[e][l];
            }
        }
    }
};

} // namespace wires
