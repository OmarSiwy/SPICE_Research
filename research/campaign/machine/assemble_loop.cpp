// The Newton matrix and the residual pulled from the staged outputs, one lane, on a real deck:
//   assemble_loop <rounds> <deck.txt>...
//   as the core    src/device/kernel/pull.zig at one lane, line for line: each slot walks its own list of terms
//   groups         the slots sorted by how many terms they have; eight of one group at a time, their terms side by side, so
//                  that no loop's length depends on the slot. Every sum keeps its order of terms: the bits are the same
// each with the ideal sources' rows and columns in the matrix, as the core has them, and with them left out (r5s-S3).
#include "../../testbed/engine/circuit.hpp"
#include "common.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <numeric>
#include <set>
Card make_card(const std::string&) { return {nullptr, 1, 0}; }

const uint32_t minus = 1u << 31;                            // a term: a cell, and whether negated
struct Lists { std::vector<uint32_t> start{0}, terms; void add(const std::vector<uint32_t>& l) { terms.insert(terms.end(), l.begin(), l.end()); start.push_back(terms.size()); } };
inline double term(const double* stage, uint32_t t) { uint64_t b; std::memcpy(&b, stage + (t & ~minus), 8); b ^= (uint64_t)(t >> 31) << 63; double v; std::memcpy(&v, &b, 8); return v; }

// Two lists a slot, `a` and `b`: out = (base + a) + w * b. `also`, where given: b alone with its own base, the row's charge.
struct Pull {
    std::vector<uint32_t> slots;
    Lists a, b;
    // Groups: slots with one pair of lengths; whole vectors first (terms by eight slots), then the rest one at a time.
    struct Group { int na, nb; uint32_t first, vectors, end; size_t term; };
    std::vector<Group> groups;
    std::vector<uint32_t> order, wide;
    void group() {
        order.resize(slots.size());
        std::iota(order.begin(), order.end(), 0);
        auto key = [&](uint32_t k) { return std::pair<uint32_t, uint32_t>(a.start[k + 1] - a.start[k], b.start[k + 1] - b.start[k]); };
        std::stable_sort(order.begin(), order.end(), [&](uint32_t x, uint32_t y) { return key(x) < key(y); });
        for (uint32_t i = 0; i < order.size();) {
            uint32_t j = i;
            while (j < order.size() && key(order[j]) == key(order[i])) j++;
            Group g{(int)key(order[i]).first, (int)key(order[i]).second, i, (j - i) / 8, j, wide.size()};
            for (uint32_t v = 0; v < g.vectors; v++) {
                for (int t = 0; t < g.na; t++) for (int l = 0; l < 8; l++) wide.push_back(a.terms[a.start[order[i + 8 * v + l]] + t]);
                for (int t = 0; t < g.nb; t++) for (int l = 0; l < 8; l++) wide.push_back(b.terms[b.start[order[i + 8 * v + l]] + t]);
            }
            groups.push_back(g);
            i = j;
        }
    }
    void one(uint32_t k, const double* stage, const double* base, double w, double* out, const double* base_b, double* also, const double* history) const {
        double u = 0, v = 0;
        for (uint32_t j = a.start[k]; j < a.start[k + 1]; j++) u += term(stage, a.terms[j]);
        for (uint32_t j = b.start[k]; j < b.start[k + 1]; j++) v += term(stage, b.terms[j]);
        const uint32_t s = slots[k];
        if (also) { const double q = base_b[s] + v; also[s] = q; out[s] = (base[s] + u) + (w * q + history[s]); }
        else out[s] = (base[s] + u) + w * v;
    }
    void as_core(const double* stage, const double* base, double w, double* out, const double* base_b = nullptr, double* also = nullptr, const double* history = nullptr) const {
        for (uint32_t k = 0; k < slots.size(); k++) one(k, stage, base, w, out, base_b, also, history);
    }
    void by_group(const double* stage, const double* base, double w, double* out, const double* base_b = nullptr, double* also = nullptr, const double* history = nullptr) const {
        typedef double Eight __attribute__((vector_size(64)));
        for (const Group& g : groups) {
            const uint32_t* t = wide.data() + g.term;
            for (uint32_t v = 0; v < g.vectors; v++) {
                Eight u{}, q{}, z;
                for (int j = 0; j < g.na; j++, t += 8) { for (int l = 0; l < 8; l++) z[l] = term(stage, t[l]); u += z; }
                for (int j = 0; j < g.nb; j++, t += 8) { for (int l = 0; l < 8; l++) z[l] = term(stage, t[l]); q += z; }
                const uint32_t* k = &order[g.first + 8 * v];
                if (also) for (int l = 0; l < 8; l++) { const uint32_t s = slots[k[l]]; const double c = base_b[s] + q[l]; also[s] = c; out[s] = (base[s] + u[l]) + (w * c + history[s]); }
                else for (int l = 0; l < 8; l++) { const uint32_t s = slots[k[l]]; out[s] = (base[s] + u[l]) + w * q[l]; }
            }
            for (uint32_t k = g.first + 8 * g.vectors; k < g.end; k++) one(order[k], stage, base, w, out, base_b, also, history);
        }
    }
};

struct System {
    Pull matrix, rows;
    size_t entries = 0, terms = 0, longest = 0;
    std::vector<double> stage, base, out, product, offset, history, right, charge;
    System(const Circuit& c, bool sources) {
        // Terminals d g s b; the kernel's outputs: f d b, g dd dg db bd bb, q d g b, c 3 x 3, a column an output and a card.
        const int g_at[3][3] = {{2, 3, 4}, {-1, -1, -1}, {5, -1, 6}}, f_at[3] = {0, -1, 1}, terminal[3] = {0, 1, 3};
        std::vector<uint32_t> count(c.cards.size()), first(c.cards.size()), number(c.devices.size());
        for (size_t i = 0; i < c.devices.size(); i++) number[i] = count[c.devices[i].card]++;
        uint32_t cells = 0;
        for (size_t k = 0; k < count.size(); k++) { first[k] = cells; cells += 19 * count[k]; }
        std::map<std::pair<int, int>, std::pair<std::vector<uint32_t>, std::vector<uint32_t>>> slot;
        std::vector<std::pair<std::vector<uint32_t>, std::vector<uint32_t>>> row(c.nodes);
        auto kept = [&](int n) { return n != 0 && (sources || c.unknown_of[n] >= 0); };
        for (size_t i = 0; i < c.devices.size(); i++) {
            const Device& d = c.devices[i];
            auto cell = [&](int o) { return first[d.card] + o * count[d.card] + number[i]; };
            for (int x = 0; x < 3; x++) for (int side = 0; side < 2; side++) {
                const int r = side ? d.node[2] : d.node[terminal[x]];
                if (!kept(r)) continue;
                const uint32_t sign = side ? minus : 0;
                if (f_at[x] >= 0) row[r].first.push_back(cell(f_at[x]) | sign);
                row[r].second.push_back(cell(7 + x) | sign);
                for (int y = 0; y < 3; y++) for (int s = 0; s < 2; s++) {
                    const int k = s ? d.node[2] : d.node[terminal[y]];
                    if (!kept(k)) continue;
                    const uint32_t both = sign ^ (s ? minus : 0);
                    if (g_at[x][y] >= 0) slot[{r, k}].first.push_back(cell(g_at[x][y]) | both);
                    slot[{r, k}].second.push_back(cell(10 + 3 * x + y) | both);
                }
            }
        }
        for (auto& [at, lists] : slot) { matrix.slots.push_back(entries++); matrix.a.add(lists.first); matrix.b.add(lists.second); longest = std::max(longest, lists.second.size()); }
        uint32_t r = 0;
        for (int n = 0; n < c.nodes; n++) if (kept(n)) { rows.slots.push_back(r++); rows.a.add(row[n].first); rows.b.add(row[n].second); }
        matrix.group(); rows.group();
        terms = matrix.a.terms.size() + matrix.b.terms.size() + rows.a.terms.size() + rows.b.terms.size();
        Random random;
        stage.resize(cells); base.resize(entries); out.resize(entries);
        for (auto* v : {&product, &offset, &history, &right, &charge}) v->resize(r);
        for (auto* v : {&stage, &base, &product, &offset, &history}) for (double& e : *v) e = 1e-6 * (random.unit() - .5);
    }
    void run(bool grouped) {
        const double w = 1e11;
        if (grouped) { matrix.by_group(stage.data(), base.data(), w, out.data()); rows.by_group(stage.data(), product.data(), w, right.data(), offset.data(), charge.data(), history.data()); }
        else { matrix.as_core(stage.data(), base.data(), w, out.data()); rows.as_core(stage.data(), product.data(), w, right.data(), offset.data(), charge.data(), history.data()); }
    }
};

int main(int argc, char** argv) {
    for (int a = 2; a < argc; a++) {
        const Circuit c = Circuit::read(argv[a]);
        System all(c, true), inner(c, false);
        const size_t slots = all.matrix.slots.size() + all.rows.slots.size(), few = inner.matrix.slots.size() + inner.rows.slots.size();
        std::vector<double> want[2], got[2];
        for (System* s : {&all, &inner}) for (int k = 0; k < 2; k++) { s->run(k); auto& to = (k ? got : want)[s == &inner]; to = s->out; to.insert(to.end(), s->right.begin(), s->right.end()); to.insert(to.end(), s->charge.begin(), s->charge.end()); }
        const bool same = !std::memcmp(want[0].data(), got[0].data(), 8 * want[0].size()) && !std::memcmp(want[1].data(), got[1].data(), 8 * want[1].size());
        std::printf("ASSEMBLE %s: %zu transistors; with sources %zu slots and rows, %zu terms, the longest list %zu; without %zu, %zu, %zu; %zu groups; bits %s\n",
            argv[a], c.devices.size(), slots, all.terms, all.longest, few, inner.terms, inner.longest, inner.matrix.groups.size(), same ? "equal" : "DIFFER");
        const int inside = std::max<size_t>(1, 2000000 / all.terms);
        Table t;
        for (int r = 0; r < std::atoi(argv[1]); r++) for (System* s : {&all, &inner}) for (int k = 0; k < 2; k++) {
            const double began = now_ns();
            for (int q = 0; q < inside; q++) { s->stage[q % s->stage.size()] += 1e-9; s->run(k); }
            t.add(std::string(k ? "groups" : "as the core") + (s == &all ? ", sources in" : ", sources out"), (now_ns() - began) / inside / c.devices.size());
        }
        char title[100]; std::snprintf(title, sizeof title, "  ns a transistor; divide the first by %.2f for ns a slot", (double)slots / c.devices.size()); t.print(title);
    }
}
