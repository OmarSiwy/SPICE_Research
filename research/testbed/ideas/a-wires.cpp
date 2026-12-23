// idea: a-wires
// name: Candidate A as a program, with wire ladders, the whole matrix's own factor on long steps, and a census of wakings
// changes: ngspice's steps, one at a time: every device tested (engine/budget.hpp), those that moved evaluated by eights, all
//          devices' own linear models summed into the matrix and the right side, the system solved on a held sparse L in f32
//          with GCR on the exact matrix (mx-incomplete), the point after the last update published (ce-publish). The same
//          arithmetic as ce-budget, ce-publish and mx-incomplete in the testbed's loop, on arrays laid out for it; partials
//          are kept in f32. where the last system was solved exactly and every device keeps its model at the new point, the step is accepted without
//          another system (ce-certify)
//          This is a-timed as it stood in branch `matrix-held`, with what the matrix batch then added; a-timed itself went on for
//          several cores. Kept so that the numbers of campaign/matrix/REPORT.md (23 Dec) can be repeated.
// class: no worse
// bench: tran
// hooks: transient
// term: time_1
// options, to leave a part out: replay=budget (vntol: r5t-R1's rule; none: every device evaluated), publish=1, certify=1.
//          factor=auto (chosen as `Choice` says), held, exact; exact= the first word of a kind in engine/wires/exact.hpp, or none: the
//          soonest; share=1e-5, loose=1e-3 (0: every solve to `share`), near=2.1 (1: a factor for every length at once), price=40, incomplete=1e-3, reach_each=0, plain=0 (engine/wires/held_linear.hpp); those of engine/budget.hpp; threads=1; census=<file>: every waking noted; models=1 (2, 4: older models kept a device); ladders=auto (engine/wires/ladders.hpp: from a tenth of the unknowns on; 0, 1);
//          whole_matrix=1 (a thinned L U of the matrix itself where steps are long, held_linear.hpp; 0: never), renew=25, many=12; whole=0 (1: no budget at ground, which has no equation; 2: the wires' part of a node's diagonal is shared out too),
//          low=0 (volts that the tolerance of a node is read at, at least);
//          profile=0: 1 notes the seconds of each part
// kill: on one core under 15x stock ngspice 45.2 with KLU on logic_10k: the seconds of this loop against ngspice's transient
//       analysis time, one thread, same machine, same turn (the line ci-relax-timed was given); or over the accuracy limit there; or
//       a number of iterations or evaluations more than 1% from the testbed's own with the three ideas
// line for the choice of the factor, written before its first run (22 Dec, 16:30): on every timed case (logic_1k, the four
//       10,000-transistor circuits, tran_post_2k, digital_pll, caravel_clocking) and every machine timed, the loop with the
//       choice is at most 10% slower than the better of the two forced ones, the trial's own cost included; where the two are more
//       than 10% apart it must end on the better one
// kill-if: accuracy("logic_10k") > 1
// record: priced at some 280 ms on one core (campaign combined, 22 Dec)
//
// Owner's rule O-BA: nothing is summed ahead over the devices that keep their model; every round reads each device's own cells.
#include "../engine/budget.hpp"
#include "../engine/wires/exact.hpp"
#include "../engine/wires/held_linear.hpp"
#include "../engine/wires/ladders.hpp"
#include <chrono>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <numeric>

extern "C" void evaluate_to(const double* card, int kind, size_t count, const double (*points)[4], double* const* out);   // model/lib.zig

namespace {

using namespace wires;

double seconds_now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

const int W = 8;
// Terminals: drain, gate, bulk, each against the source; the source's row and column are minus the sums of the others.
struct alignas(64) Asked { double at[3][W]; float weight[3][W], travelled[3][W]; int node[4][W]; };     // node: d, g, b, s
struct alignas(64) Cells { double f[3][W], q[3][W]; float g[9][W], c[9][W]; };                         // f, q: at zero volts of the line

// Held or exact? First from counts, before the first step: what an iteration costs either way, in us on one thread.
//   exact   products x 0.25 ns (tiles) + 2 entries x 1.4 ns; vector operations x 0.8 ns + unknowns x 9 ns (lanes)
//   held    6 directions x (2 entries of L x 1.7 ns + entries of A x 1.4 ns + 20 n x 0.35 ns)
// One over four times the other: the cheaper, for the whole run. Else by the clock, for each length of step on its own, since
// a held solve takes more directions the longer the step while an exact one costs the same always: the exact one is timed on
// the first matrix (the least of three), and by the mean of those made in the run once there are three (colder, so dearer);
// the first three held solves at a length are timed in their place in the run, and while their mean is over the exact one's
// time, that length is solved exactly. A new length starts as its nearest
// neighbour ended if that is a shorter one that ended exact, and held otherwise.
struct Choice {
    double exact_us = 0, held_us = 0, exact_timed_us = 0;
    bool held = true, open = false;
    struct Band { double a; int tried = 0; double us = 0; bool exact = false, whole = false; };      // exact without a trial: from its neighbour; whole: held factors of the matrix itself are in use at it
    int exact_tried = 0;
    double exact_run_us = 0;
    double exact_now() const { return exact_tried >= 3 ? exact_run_us : exact_timed_us; }
    std::vector<Band> bands;
    long by_held = 0, by_exact = 0;
    Band& band(double a) {
        size_t best = 0;
        double off = 1e300;
        for (size_t k = 0; k < bands.size(); k++) { const double d = std::fabs(std::log(a / bands[k].a)); if (d < off) { off = d; best = k; } }
        if (off <= std::log(1.1)) return bands[best];
        const bool exact = !bands.empty() && bands[best].exact && a <= bands[best].a;
        bands.push_back({a, 0, 0, exact});
        return bands.back();
    }
};

struct Program {
    Run& run;
    const Circuit& c;
    const int N;
    int U;                                      // of the system solved: without the inner nodes of ladders
    const int D, blocks;
    Ladders ladders;
    bool laddered = false;
    std::vector<TwoTerminal> plain_r, plain_c;  // the resistors and capacitors outside the ladders
    ReplayBudget rule;
    const bool profile, publish, certify;
    int replay = 0;                             // 0 by budget, 1 within vntol, 2 never
    Team team;
    HeldLinear linear;
    std::unique_ptr<ExactFactor> exact;
    std::string data, exact_kind, wanted;
    Choice choice;
    std::vector<Asked> asked;
    std::vector<Cells> cells;
    std::vector<Curve> curve;
    Ints device_at;                             // lane of the blocks -> device, devices of one card together
    Ints step_of, node_at;                      // unknown -> its place in the elimination order; place -> node
    Rows rows;                                  // the matrix in that order
    std::vector<int> stamp_start, stamp_slot, stamp_from;       // by block: where each value of its eight 4 x 4 goes
    int entries = 0;                            // slots under this are the matrix; the rest the source nodes' rows
    Ints source_row, source_column;             // of those: the source and the unknown's place
    Ints pair_slot, held_slot;                  // of a resistor or capacitor; of a device's 4 x 4 (d g b s), 16 each, by place
    Vec A;
    std::vector<Vec> own_a, own_sum;            // a thread's part of the assembly
    struct Past_ { double h = 0; Vec x, Q, I, charge, current; };
    std::vector<Past_> past;                    // newest first, four
    Vec x, target, dx, sum, charge, node_charge, previous, y, tolerance_of;
    std::vector<std::array<double, 4>> limited_at;              // points of devices that did not stand at the iterate
    std::vector<char> was_limited;
    Ints limited_now;
    bool junction = false;
    struct Chunk { int card, from, to; };
    struct Worker { std::vector<Ints> wake; Ints limited; std::vector<std::array<double, 4>> point, limited_point; std::vector<std::array<double, 40>> made; std::vector<double*> out; bool junction = false; Vec node; double first[W], second[W]; };
    std::vector<Worker> workers;
    std::vector<Ints> wake;                     // by card: places
    std::vector<Chunk> chunks;
    std::vector<std::array<double, 4>> point_of;                // by place: the point to be evaluated at
    std::atomic<int> next_chunk{0};
    double spent[8] = {};                       // test, evaluate, assemble, held, exact, publish, bound, factors
    double held_factor_s = 0;
    // What a device may leave at a node is a part of the node's diagonal: its own, and with `whole=2` an even share of what the
    // wires there add (conductance, capacitance), so that the parts of all devices add up to the whole diagonal and no more.
    // Ground has no equation: whatever is left there moves nothing. By place and row (d g b s).
    int whole = 0;                              // 1: ground is free; 2: and the wires' part of a node's diagonal shared out
    double low = 0;                             // volts that a node's tolerance is read at, at least
    std::vector<std::array<float, 4>> wire_g, wire_c;
    void share_wires() {
        Vec g(N, 0), q(N, 0), met(N, 0);
        for (const TwoTerminal& e : c.resistors) { g[e.a] += 1 / e.value; g[e.b] += 1 / e.value; }
        for (const TwoTerminal& e : c.capacitors) { q[e.a] += e.value; q[e.b] += e.value; }
        for (const Device& d : c.devices) for (int n : d.node) met[n]++;
        wire_g.assign(D, {}); wire_c.assign(D, {});
        if (whole) for (int p = 0; p < D; p++) for (int k = 0; k < 4; k++) {
            static const int terminal[4] = {0, 1, 3, 2};
            const int n = c.devices[device_at[p]].node[terminal[k]];
            wire_g[p][k] = n == 0 ? 1e30f : whole < 2 ? 0 : float(g[n] / met[n]);
            // A charge that is off by dq is a current off by a dq: the conductance bears dq = g dV / a. At a = 2 / 1 ps, a tenth of
            // the decks' longest step.
            wire_c[p][k] = n == 0 ? 1e30f : whole < 2 ? 0 : float((q[n] + g[n] / 2e12) / met[n]);
        }
    }
    // models=K: a device keeps the K - 1 models before its present one. One that wakes looks first whether one of them serves by
    // the same budget (its own weights, and how far its curvature was measured from it); the nearest by that test takes the
    // present one's place. The assembly reads the device's own cells as ever.
    struct Older { double f[3], q[3], at[3]; float g[9], c[9], weight[3], travelled[3]; Curve curve; long last = -1; };
    int models = 1;
    std::vector<Older> older;                   // K - 1 a place
    std::vector<long> served;                   // by thread
    std::atomic<long> turn_{0};
    void trade(int p, Older& o) {               // the present model and `o` change places
        Asked& a = asked[p / W];
        Cells& e = cells[p / W];
        const int l = p % W;
        for (int k = 0; k < 3; k++) { std::swap(o.f[k], e.f[k][l]); std::swap(o.q[k], e.q[k][l]); std::swap(o.weight[k], a.weight[k][l]); std::swap(o.travelled[k], a.travelled[k][l]); const double at = a.at[k][l]; a.at[k][l] = o.at[k]; o.at[k] = at; }
        for (int k = 0; k < 9; k++) { std::swap(o.g[k], e.g[k][l]); std::swap(o.c[k], e.c[k][l]); }
        std::swap(o.curve, curve[p]);
        o.last = turn_.load(std::memory_order_relaxed);
    }
    bool older_serves(int p, const double now[3]) {
        Older* best = nullptr;
        double least = 1;
        const double cap = rule.cap, volt = run.tolerance.volt;
        for (int j = 0; j < models - 1; j++) {
            Older& o = older[(size_t)p * (models - 1) + j];
            if (o.last < 0 || (now[0] >= 0) != (o.at[0] >= 0)) continue;
            double m[3], most = 0, used = 0;
            for (int k = 0; k < 3; k++) { m[k] = std::fabs(now[k] - o.at[k]); most = std::max(most, m[k]); }
            bool good = most <= cap;
            for (int k = 0; k < 3 && good; k++) if (m[k] > volt) { good = o.travelled[k] + most <= cap; used += o.weight[k] * m[k]; }
            if (good && used * most <= least) { least = used * most; best = &o; }
        }
        if (best) trade(p, *best);
        return best;
    }
    void put_by(int p) {                        // before an evaluation: the present model takes the place of the one longest unused
        Older* o = &older[(size_t)p * (models - 1)];
        for (int j = 1; j < models - 1; j++) if (older[(size_t)p * (models - 1) + j].last < o->last) o = &older[(size_t)p * (models - 1) + j];
        const Asked& a = asked[p / W];
        const Cells& e = cells[p / W];
        const int l = p % W;
        for (int k = 0; k < 3; k++) { o->f[k] = e.f[k][l]; o->q[k] = e.q[k][l]; o->at[k] = a.at[k][l]; o->weight[k] = a.weight[k][l]; o->travelled[k] = a.travelled[k][l]; }
        for (int k = 0; k < 9; k++) { o->g[k] = e.g[k][l]; o->c[k] = e.c[k][l]; }
        o->curve = curve[p];
        o->last = turn_.load(std::memory_order_relaxed);
    }
    // census=<file>: every waking, one record (one thread only; campaign/matrix/wakings.py reads them).
    struct Waking { double time; int iteration, device; float moved[3], used[3], travelled; int reason; };     // reason, bits: 1 Vds changed sign, 2 over cap, 4 curvature unknown or too old, 8 over the budget; from bit 4, three bits a direction: the worst row, charges from 4
    FILE* census = nullptr;
    double census_time = 0;
    int census_iteration = 0;
    std::vector<std::array<char, 3>> worst_row;
    int held_iterations = 0;

    Program(Run& r) : run(r), c(r.circuit), N(c.nodes), U(c.unknowns), D(c.devices.size()), blocks((D + W - 1) / W), rule(ReplayBudget::of(r)), profile(r.option("profile", 0)), publish(r.option("publish", 1)), certify(r.option("certify", 1)), team(r.option("threads", 1)), linear(team),
        asked(blocks), cells(blocks), curve(D), past(4), x(N), target(N), dx(N), sum(N), charge(3 * (size_t)blocks * W + c.capacitors.size()), node_charge(N), previous(N), y(U), tolerance_of(U), limited_at(D), was_limited(D), workers(team.size), wake(c.cards.size()), point_of(D) {
        auto text = [&](const char* name, const char* otherwise) { const auto at = r.options.find(name); return at == r.options.end() ? std::string(otherwise) : at->second; };
        wanted = text("factor", "auto"); exact_kind = text("exact", "");
        const std::string rule_ = text("replay", "budget");
        replay = rule_ == "vntol" ? 1 : rule_ == "none" ? 2 : 0;
        if (r.options.count("census")) { census = std::fopen(r.options.at("census").c_str(), "wb"); worst_row.assign(D, {}); if (!census || team.size > 1) refuse("census: a file, and one thread"); }
        data = text("data", ".");
        rule.length = r.end;
        for (Worker& w : workers) { w.wake.resize(c.cards.size()); w.node.resize(N); }
        for (size_t k = 0; k < c.cards.size(); k++) for (int i = 0; i < D; i++) if (c.devices[i].card == (int)k) device_at.push_back(i);
        for (int b = 0; b < blocks; b++) for (int l = 0; l < W; l++) {
            const int p = b * W + l;
            const int* node = c.devices[device_at[std::min(p, D - 1)]].node;
            const int order[4] = {node[0], node[1], node[3], node[2]};
            for (int k = 0; k < 4; k++) asked[b].node[k][l] = p < D ? order[k] : 0;
        }
        // The matrix in the order in which the held factor eliminates; behind it the rows of the source nodes.
        Rows given = run.unknown_rows;
        Ints unknown(U);                        // of the rows of `given`
        std::iota(unknown.begin(), unknown.end(), 0);
        const std::string use = text("ladders", "auto");
        if (use != "0") ladders.find(c);
        laddered = ladders.count > 0 && (use == "1" || (use == "auto" && ladders.count >= .1 * U));
        if (laddered) {
            // The ladders' ends are joined, their inner nodes leave.
            Ints row_of(U, -1);
            unknown.clear();
            for (int u = 0; u < U; u++) if (!ladders.inner[c.node_of[u]]) { row_of[u] = unknown.size(); unknown.push_back(u); }
            std::vector<Ints> joined(unknown.size());
            for (const Ladders::Group& q : ladders.groups) for (int l = 0; l < W; l++) {
                const int i = q.left[l] ? c.unknown_of[q.left[l]] : -1, k = q.right[l] ? c.unknown_of[q.right[l]] : -1;
                if (i >= 0 && k >= 0) { joined[row_of[i]].push_back(row_of[k]); joined[row_of[k]].push_back(row_of[i]); }
            }
            Rows small;
            small.n = unknown.size();
            small.start.assign(1, 0);
            for (int k = 0; k < small.n; k++) {
                Ints& line = joined[k];
                for (int q = given.start[unknown[k]]; q < given.start[unknown[k] + 1]; q++) if (row_of[given.column[q]] >= 0) line.push_back(row_of[given.column[q]]);
                std::sort(line.begin(), line.end());
                line.erase(std::unique(line.begin(), line.end()), line.end());
                small.column.insert(small.column.end(), line.begin(), line.end());
                small.start.push_back(small.column.size());
            }
            given = std::move(small);
            U = given.n;
            for (int k : ladders.resistors) plain_r.push_back(c.resistors[k]);
            for (int k : ladders.capacitors) plain_c.push_back(c.capacitors[k]);
            r.count.notes["ladder_nodes"] = ladders.count;
        } else { plain_r = c.resistors; plain_c = c.capacitors; }
        const Ints order = least_degree(given);
        step_of.assign(c.unknowns, -1); node_at.resize(U);
        for (int k = 0; k < U; k++) { step_of[unknown[order[k]]] = k; node_at[k] = c.node_of[unknown[order[k]]]; }
        Ints step_of_row(U);
        for (int k = 0; k < U; k++) step_of_row[order[k]] = k;
        rows.n = U;
        rows.start.assign(1, 0);
        for (int k = 0; k < U; k++) {
            const int u = order[k], from = rows.column.size();
            for (int p = given.start[u]; p < given.start[u + 1]; p++) rows.column.push_back(step_of_row[given.column[p]]);
            std::sort(rows.column.begin() + from, rows.column.end());
            rows.start.push_back(rows.column.size());
        }
        entries = rows.column.size();
        std::map<std::pair<int, int>, int> extra;
        auto slot = [&](int row, int column) {
            if (row == 0 || column == 0 || c.unknown_of[column] < 0) return -1;
            const int v = step_of[c.unknown_of[column]];
            if (v < 0 || (c.unknown_of[row] >= 0 && step_of[c.unknown_of[row]] < 0)) return -1;     // inside a ladder
            if (c.unknown_of[row] >= 0) { const int u = step_of[c.unknown_of[row]]; return int(std::lower_bound(rows.column.begin() + rows.start[u], rows.column.begin() + rows.start[u + 1], v) - rows.column.begin()); }
            auto [at, fresh] = extra.insert({{c.source_of[row], v}, entries + (int)extra.size()});
            if (fresh) { source_row.push_back(c.source_of[row]); source_column.push_back(v); }
            return at->second;
        };
        stamp_start = {0};
        for (int b = 0; b < blocks; b++) {
            for (int l = 0; l < W; l++) for (int i = 0; i < 4; i++) for (int k = 0; k < 4; k++) {
                const int s = slot(asked[b].node[i][l], asked[b].node[k][l]);
                held_slot.push_back(s < entries ? s : -1);
                if (s >= 0) { stamp_slot.push_back(s); stamp_from.push_back((4 * i + k) * W + l); }
            }
            stamp_start.push_back(stamp_slot.size());
        }
        pair_slot.resize(4 * (plain_r.size() + plain_c.size()));
        size_t at = 0;
        if (laddered) for (Ladders::Group& q : ladders.groups) for (int l = 0; l < W; l++) for (int e = 0; e < 4; e++) q.slot[e][l] = slot(e < 2 ? q.left[l] : q.right[l], e % 2 ? q.right[l] : q.left[l]);
        for (const auto* list : {&plain_r, &plain_c}) for (const TwoTerminal& e : *list) for (auto [i, k] : {std::pair<int, int>{e.a, e.a}, {e.a, e.b}, {e.b, e.a}, {e.b, e.b}}) pair_slot[at++] = slot(i, k);
        A.assign(entries + extra.size(), 0);
        own_a.assign(team.size, A); own_sum.assign(team.size, sum);
        const Point& first = run.history.front();
        whole = r.option("whole", 0); low = r.option("low", 0);
        models = std::max(1, (int)r.option("models", 1));
        older.resize((size_t)D * (models - 1)); served.assign(team.size, 0);
        share_wires();
        for (int p = 0; p < D; p++) keep(p, first.device[device_at[p]].model);
        for (Past_& q : past) {
            q.h = first.h; q.x = first.x; q.I.assign(N, 0); q.current.assign(charge.size(), 0);
            q.charge.resize(charge.size()); q.Q.resize(N);
            team.run([&](int t) { sum_charges(first.x, q.charge, q.Q, t); });
        }
        previous = first.x;
        linear.cut = r.option("incomplete", 1e-3); linear.share = r.option("share", 1e-5); linear.loose = r.option("loose", 1e-3); linear.near = r.option("near", 2.1); linear.price = r.option("price", 40); linear.whole = r.option("whole_matrix", 1); linear.renew = r.option("renew", 25); linear.many = r.option("many", 12); linear.reach_each = r.option("reach_each", 0); linear.plain = r.option("plain", 0);
        linear.analyse(rows);
        linear.device_free = [this](double a, Vec& held) { device_free(a, held); };
        // The counts that the choice starts from: a held factor and an exact one for steps of a tenth of the longest.
        const double a = 2 / (.1 * run.longest_step);
        const HeldLinear::Kept* l = wanted == "exact" ? nullptr : linear.factor_for(a);
        if (wanted != "held") {
            for (int n = 0; n < N; n++) target[n] = first.x[n];
            team.run([&](int t) { assemble(a, t); });
            double timed = 0;
            exact = best_exact(rows, Vec(A.begin(), A.begin() + entries), data, exact_kind, &timed);
            choice.exact_timed_us = 1e6 * timed;
            const double e = exact->entries;
            choice.exact_us = exact->name == "lanes" ? .8e-3 * exact->products + 9e-3 * U : exact->name == "plain LU" ? 1e-3 * exact->products + 2e-3 * e : 2.5e-4 * exact->products + 1.4e-3 * 2 * e;
        }
        if (l) choice.held_us = 6 * (2 * l->factor.row.size() * 1.7e-3 + entries * 1.4e-3 + 20 * U * .35e-3);
        choice.held = wanted == "held" || (wanted == "auto" && l && choice.held_us <= choice.exact_us);
        choice.open = wanted == "auto" && l && std::max(choice.exact_us, choice.held_us) <= 4 * std::min(choice.exact_us, choice.held_us);
        if (wanted == "auto" && !l) choice.held = false;
    }

    // A device's model in and out of its place.
    void keep(int p, const Linear& m) {
        Asked& a = asked[p / W];
        Cells& e = cells[p / W];
        const int l = p % W, t[3] = {0, 1, 3};
        for (int k = 0; k < 3; k++) a.at[k][l] = m.at[t[k]] - m.at[2];
        for (int r = 0; r < 3; r++) {
            double f = m.f[t[r]], q = m.q[t[r]];
            for (int k = 0; k < 3; k++) {
                const float g = m.g[4 * t[r] + t[k]], cc = m.c[4 * t[r] + t[k]];
                e.g[3 * r + k][l] = g; e.c[3 * r + k][l] = cc;
                f -= g * a.at[k][l]; q -= cc * a.at[k][l];
            }
            e.f[r][l] = f; e.q[r][l] = q;
        }
        for (int k = 0; k < 3; k++) { a.weight[k][l] = curve[p].weight[k]; a.travelled[k][l] = curve[p].travelled[k]; }
    }
    // An evaluation into its place, `out` as the kernel writes it (f, g, q, c; d g s b), and what it shows of the device's
    // curvature: ReplayBudget::learn on the nine partials of each kind that are kept, each row summed once.
    void learn(int p, const double* point, const double* out) {
        static const int t[3] = {0, 1, 3};
        Asked& a = asked[p / W];
        Cells& e = cells[p / W];
        const int l = p % W;
        double at[3], d[3], most = 0;
        for (int k = 0; k < 3; k++) { at[k] = point[t[k]] - point[2]; d[k] = at[k] - a.at[k][l]; most = std::max(most, std::fabs(d[k])); a.at[k][l] = at[k]; }
        double whole[2][4], change[2][4], own[2][4];            // by kind (currents, charges) and row (d g b s): sums of magnitudes, and the diagonal's
        for (int kind = 0; kind < 2; kind++) {
            const double *f = out + (kind ? 20 : 0), *m = out + (kind ? 24 : 4);
            auto& cell = kind ? e.c : e.g;
            auto& zero = kind ? e.q : e.f;
            double now_s[4] = {}, moved_s[4] = {};              // the source's row, column by column
            for (int r = 0; r < 3; r++) {
                double base = f[t[r]], sum = 0, moved = 0, all = 0, by = 0;
                for (int k = 0; k < 3; k++) {
                    const float v = m[4 * t[r] + t[k]];
                    const double w = v, step = w - cell[3 * r + k][l];
                    cell[3 * r + k][l] = v;
                    base -= w * at[k];
                    sum += w; moved += step; all += std::fabs(w); by += std::fabs(step);
                    now_s[k] += w; moved_s[k] += step;
                }
                zero[r][l] = base;
                now_s[3] += sum; moved_s[3] += moved;
                whole[kind][r] = all + std::fabs(sum); change[kind][r] = by + std::fabs(moved);
                own[kind][r] = std::fabs(cell[4 * r][l]);
            }
            whole[kind][3] = change[kind][3] = 0;
            for (int k = 0; k < 4; k++) { whole[kind][3] += std::fabs(now_s[k]); change[kind][3] += std::fabs(moved_s[k]); }
            own[kind][3] = std::fabs(now_s[3]);
        }
        Curve& known = curve[p];
        for (double& v : known.travelled) v += most;
        if (most >= 1e-6 && most <= 10 * rule.cap) for (int k = 0; k < 3; k++) {
            if (std::fabs(d[k]) < .25 * most) continue;
            known.travelled[k] = 0;
            for (int r = 0; r < 4; r++) {
                known.current[k][r] = .5 * std::max(change[0][r] / most, whole[0][r] / rule.scale);
                known.charge[k][r] = .5 * std::max(change[1][r] / most, whole[1][r] / rule.scale);
            }
        }
        double turn[2][4];
        for (int r = 0; r < 4; r++) {
            const double volt = rule.theta * (rule.tolerance.rel * std::max(low, std::fabs(point[r == 3 ? 2 : t[r]])) + rule.tolerance.volt);
            const double g = own[0][r] + wire_g[p][r], q = own[1][r] + wire_c[p][r];
            turn[0][r] = rule.safety / (volt * (g + (rule.length > 0 ? q / rule.length : 0)) + 1e-300);
            turn[1][r] = rule.length > 0 ? rule.safety / (volt * q + 1e-300) : 0;
        }
        for (int k = 0; k < 3; k++) {
            double w = 0;
            for (int r = 0; r < 4; r++) w = std::max(w, std::max(known.current[k][r] * turn[0][r], known.charge[k][r] * turn[1][r]));
            if (census) for (int r = 0; r < 8; r++) if (w == (r < 4 ? known.current[k][r] * turn[0][r] : known.charge[k][r - 4] * turn[1][r - 4])) worst_row[p][k] = char(r);
            known.weight[k] = w;
            a.weight[k][l] = w; a.travelled[k][l] = known.travelled[k];
        }
    }

    // The matrix the held factor is of (engine/device_free.hpp): wires, the devices' capacitances as branches, a mean conductance
    // of each card between drain and source.
    void device_free(double a, Vec& held) {
        held.assign(entries, 0);
        size_t at = 0;
        auto pair = [&](double v) { for (double s : {v, -v, -v, v}) { const int k = pair_slot[at++]; if (k >= 0 && k < entries) held[k] += s; } };
        for (const TwoTerminal& e : plain_r) pair(1 / e.value);
        for (const TwoTerminal& e : plain_c) pair(a * e.value);
        if (laddered) {
            ladders.prepare(a);
            for (const Ladders::Group& q : ladders.groups) for (int l = 0; l < W; l++) if (q.real[l] != 0) for (int e = 0; e < 4; e++) if (q.slot[e][l] >= 0 && q.slot[e][l] < entries) held[q.slot[e][l]] += q.y[e][l];
        }
        Vec all(c.cards.size(), 0), met(c.cards.size(), 0);
        for (int p = 0; p < D; p++) { const int card = c.devices[device_at[p]].card; all[card] += std::fabs(cells[p / W].g[0][p % W]); met[card]++; }
        for (int p = 0; p < D; p++) {
            const Cells& e = cells[p / W];
            const int l = p % W, *s = &held_slot[16 * (size_t)p];
            double m[16] = {};                                  // d g b s
            for (int i = 0; i < 3; i++) for (int k = 0; k < 3; k++) { const double v = e.c[3 * i + k][l]; m[4 * i + k] = v; m[4 * i + 3] -= v; m[12 + k] -= v; m[15] += v; }
            auto branch = [&](int i, int k, double g) { for (auto [slot_, v] : {std::pair<int, double>{4 * i + i, g}, {4 * i + k, -g}, {4 * k + i, -g}, {4 * k + k, g}}) if (s[slot_] >= 0) held[s[slot_]] += v; };
            for (int i = 0; i < 4; i++) for (int k = i + 1; k < 4; k++) branch(i, k, std::max(0.0, -a * (m[4 * i + k] + m[4 * k + i]) / 2));
            const int card = c.devices[device_at[p]].card;
            branch(0, 3, all[card] / met[card] + 1e-9);
        }
    }

    // Which devices must be evaluated at x. Every thread its share of the blocks; then one lays the chunks out by card.
    void test(int t) {
        Worker& me = workers[t];
        for (auto& list : me.wake) list.clear();
        me.limited.clear(); me.limited_point.clear();
        me.junction = false;
        const float cap = rule.cap;
        const float volt = run.tolerance.volt;
        for (int b = team.from(blocks, t); b < team.to(blocks, t); b++) {
            const Asked& a = asked[b];
            double d[3][W];
            for (int l = 0; l < W; l++) { const double s = x[a.node[3][l]]; for (int k = 0; k < 3; k++) d[k][l] = x[a.node[k][l]] - s; }
            // Moves in f32, and one 32-bit word a lane, so that eight devices go through together.
            float m0[W], m1[W], m2[W], most[W];
            int awake[W], any = 0;
            for (int l = 0; l < W; l++) { m0[l] = std::fabs(float(d[0][l] - a.at[0][l])); m1[l] = std::fabs(float(d[1][l] - a.at[1][l])); m2[l] = std::fabs(float(d[2][l] - a.at[2][l])); }
            for (int l = 0; l < W; l++) { const float two = m1[l] > m2[l] ? m1[l] : m2[l]; most[l] = m0[l] > two ? m0[l] : two; }
            for (int l = 0; l < W; l++) awake[l] = (d[0][l] >= 0) != (a.at[0][l] >= 0);
            if (replay) { for (int l = 0; l < W; l++) awake[l] |= (replay == 2) | !(most[l] <= volt); }
            else for (int l = 0; l < W; l++) {
                const float f0 = m0[l] > volt ? 1.f : 0.f, f1 = m1[l] > volt ? 1.f : 0.f, f2 = m2[l] > volt ? 1.f : 0.f;
                const float used = f0 * a.weight[0][l] * m0[l] + f1 * a.weight[1][l] * m1[l] + f2 * a.weight[2][l] * m2[l];
                const float t0 = f0 * (a.travelled[0][l] + most[l]), t1 = f1 * (a.travelled[1][l] + most[l]), t2 = f2 * (a.travelled[2][l] + most[l]);
                awake[l] |= (t0 > cap) | (t1 > cap) | (t2 > cap) | !(most[l] <= cap) | !(used * most[l] <= 1);
            }
            for (int l = 0; l < W; l++) any |= awake[l];
            if (!any) continue;
            for (int l = 0; l < W; l++) if (awake[l] && b * W + l < D) {
                const int p = b * W + l, i = device_at[p];
                const Device& device = c.devices[i];
                if (census) {
                    const float moved[3] = {m0[l], m1[l], m2[l]}, widest = std::max({m0[l], m1[l], m2[l]});
                    Waking w{census_time, census_iteration, i, {}, {}, 0, (d[0][l] >= 0) != (a.at[0][l] >= 0) ? 1 : 0};
                    float all = 0;
                    if (!(widest <= cap)) w.reason |= 2;
                    for (int k = 0; k < 3; k++) {
                        w.moved[k] = moved[k];
                        w.used[k] = moved[k] > volt ? a.weight[k][l] * moved[k] * widest : 0;
                        all += w.used[k];
                        if (moved[k] > volt) { w.travelled = std::max(w.travelled, a.travelled[k][l]); if (a.travelled[k][l] + widest > cap) w.reason |= 4; }
                        w.reason |= worst_row[p][k] << (4 + 3 * k);
                    }
                    if (!(all <= 1)) w.reason |= 8;
                    std::fwrite(&w, sizeof w, 1, census);
                }
                std::array<double, 4> before, now, point;
                for (int k = 0; k < 4; k++) { now[k] = x[device.node[k]]; before[k] = was_limited[p] ? limited_at[p][k] : previous[device.node[k]]; }
                double gate = 0;
                for (int k : {0, 2}) gate = std::max(gate, std::fabs((now[1] - now[k]) - (before[1] - before[k])));
                const Limited limited = limit_point(device.sign, gate > .5 ? threshold_at(c.cards[device.card], before.data()) : 0, now.data(), before.data(), point.data());
                if (models > 1 && !replay && !limited.moved && !limited.junction) {
                    const double at_now[3] = {d[0][l], d[1][l], d[2][l]};
                    if (older_serves(p, at_now)) { served[t]++; continue; }
                }
                me.junction |= limited.junction;
                if (limited.moved) { me.limited.push_back(p); me.limited_point.push_back(point); }
                me.wake[device.card].push_back(p);
                point_of[p] = point;
            }
        }
        team.wait(t);
        if (t == 0) {
            chunks.clear(); limited_now.clear(); junction = false;
            std::fill(was_limited.begin(), was_limited.end(), 0);
            for (Worker& w : workers) { junction |= w.junction; for (size_t j = 0; j < w.limited.size(); j++) { const int p = w.limited[j]; limited_now.push_back(p); limited_at[p] = w.limited_point[j]; was_limited[p] = 1; } }
            for (size_t card = 0; card < wake.size(); card++) {
                wake[card].clear();
                for (Worker& w : workers) wake[card].insert(wake[card].end(), w.wake[card].begin(), w.wake[card].end());
                const int count = wake[card].size(), by = team.size == 1 ? 512 : 64;
                for (int from = 0; from < count; from += by) chunks.push_back({(int)card, from, std::min(count, from + by)});
                run.count.evaluations += count;
            }
            run.count.limited += limited_now.size();
            run.count.tests += D;
            next_chunk.store(0, std::memory_order_relaxed);
        }
        team.wait(t);
    }

    void evaluate(int t) {
        Worker& me = workers[t];
        for (int at; (at = next_chunk.fetch_add(1, std::memory_order_relaxed)) < (int)chunks.size();) {
            const Chunk& chunk = chunks[at];
            const int count = chunk.to - chunk.from, *place = &wake[chunk.card][chunk.from];
            if ((int)me.made.size() < count) { me.made.resize(count); me.out.resize(count); me.point.resize(count); for (int j = 0; j < count; j++) me.out[j] = me.made[j].data(); }
            for (int j = 0; j < count; j++) me.point[j] = point_of[place[j]];
            evaluate_to(c.cards[chunk.card].words, c.cards[chunk.card].kernel, count, (const double(*)[4])me.point.data(), me.out.data());
            for (int j = 0; j < count; j++) {
                if (models > 1) put_by(place[j]);
                learn(place[j], me.point[j].data(), me.made[j].data());
            }
        }
        team.wait(t);
    }

    // A = G + a C, and into each node the devices' currents and `a` times their charges at `target`, along their own lines.
    // Each thread sums its devices into arrays of its own; then each adds up a share of the places.
    void assemble(double a, int t) {
        const bool alone = team.size == 1;
        Vec &into = alone ? A : own_a[t], &nodes = alone ? sum : own_sum[t];
        std::fill(into.begin(), into.end(), 0);
        std::fill(nodes.begin(), nodes.end(), 0);
        for (int b = team.from(blocks, t); b < team.to(blocks, t); b++) {
            const Asked& q = asked[b];
            const Cells& e = cells[b];
            alignas(64) double d[3][W], m[16][W], flow[4][W];
            for (int l = 0; l < W; l++) { const double s = target[q.node[3][l]]; for (int k = 0; k < 3; k++) d[k][l] = target[q.node[k][l]] - s; }
            for (int l = 0; l < W; l++) { flow[3][l] = 0; m[12][l] = m[13][l] = m[14][l] = m[15][l] = 0; }
            for (int r = 0; r < 3; r++) {
                for (int l = 0; l < W; l++) { flow[r][l] = e.f[r][l] + a * e.q[r][l]; m[4 * r + 3][l] = 0; }
                for (int k = 0; k < 3; k++) for (int l = 0; l < W; l++) {
                    const double v = e.g[3 * r + k][l] + a * e.c[3 * r + k][l];
                    m[4 * r + k][l] = v; m[4 * r + 3][l] -= v; m[12 + k][l] -= v; m[15][l] += v;
                    flow[r][l] += v * d[k][l];
                }
                for (int l = 0; l < W; l++) flow[3][l] -= flow[r][l];
            }
            for (int k = 0; k < 4; k++) for (int l = 0; l < W; l++) nodes[q.node[k][l]] += flow[k][l];
            const double* from = &m[0][0];
            for (int s = stamp_start[b]; s < stamp_start[b + 1]; s++) into[stamp_slot[s]] += from[stamp_from[s]];
        }
        if (laddered) ladders.assemble(target.data(), into.data(), nodes.data(), team.from(ladders.groups.size(), t), team.to(ladders.groups.size(), t));
        const int two = plain_r.size() + plain_c.size(), split = plain_r.size();
        for (int k = team.from(two, t); k < team.to(two, t); k++) {
            const TwoTerminal& e = k < split ? plain_r[k] : plain_c[k - split];
            const double v = k < split ? 1 / e.value : a * e.value, u = v * (target[e.a] - target[e.b]);
            nodes[e.a] += u; nodes[e.b] -= u;
            const int* s = &pair_slot[4 * (size_t)k];
            if (s[0] >= 0) into[s[0]] += v;
            if (s[1] >= 0) into[s[1]] -= v;
            if (s[2] >= 0) into[s[2]] -= v;
            if (s[3] >= 0) into[s[3]] += v;
        }
        if (alone) return;
        team.wait(t);
        const int n = A.size();
        for (int k = team.from(n, t, 8); k < team.to(n, t, 8); k++) { double v = 0; for (const Vec& o : own_a) v += o[k]; A[k] = v; }
        for (int k = team.from(N, t, 8); k < team.to(N, t, 8); k++) { double v = 0; for (const Vec& o : own_sum) v += o[k]; sum[k] = v; }
        team.wait(t);
    }

    // The charges of every site at `at`, along the devices' lines, and their sums into the nodes.
    void sum_charges(const Vec& at, Vec& site, Vec& node, int t) {
        Vec& mine = workers[t].node;
        std::fill(mine.begin(), mine.end(), 0);
        for (int b = team.from(blocks, t); b < team.to(blocks, t); b++) {
            const Asked& q = asked[b];
            const Cells& e = cells[b];
            double* s = &site[3 * W * (size_t)b];
            double d[3][W], rest[W] = {};
            for (int l = 0; l < W; l++) { const double v = at[q.node[3][l]]; for (int k = 0; k < 3; k++) d[k][l] = at[q.node[k][l]] - v; }
            for (int r = 0; r < 3; r++) {
                for (int l = 0; l < W; l++) { double v = e.q[r][l]; for (int k = 0; k < 3; k++) v += e.c[3 * r + k][l] * d[k][l]; s[r * W + l] = v; rest[l] -= v; }
                for (int l = 0; l < W; l++) mine[q.node[r][l]] += s[r * W + l];
            }
            for (int l = 0; l < W; l++) mine[q.node[3][l]] += rest[l];
        }
        const size_t first = 3 * W * (size_t)blocks;
        const int two = c.capacitors.size();
        for (int k = team.from(two, t); k < team.to(two, t); k++) { const TwoTerminal& e = c.capacitors[k]; const double v = e.value * (at[e.a] - at[e.b]); site[first + k] = v; mine[e.a] += v; mine[e.b] -= v; }
        team.wait(t);
        for (int k = team.from(N, t, 8); k < team.to(N, t, 8); k++) { double v = 0; for (const Worker& w : workers) v += w.node[k]; node[k] = v; }
        team.wait(t);
    }

    // The sites' currents, and ngspice's truncation bound (cktterr.c) over them: a thread's least, by eights.
    void bound(Vec& current, double a, double q1f, double i1f, double h, int order, int t) {
        const Tolerances& tolerances = run.tolerance;
        const double current_least = tolerances.current, rel = tolerances.rel, charge_least = tolerances.charge, factor = tolerances.truncation;
        const double h1 = past[0].h, h2 = past[1].h;
        const double *now = charge.data(), *q1 = past[0].charge.data(), *q2 = past[1].charge.data(), *q3 = past[2].charge.data(), *i1 = past[0].current.data();
        double *first = workers[t].first, *second = workers[t].second, *i0 = current.data();
        std::fill(first, first + W, 1e300); std::fill(second, second + W, 1e300);
        auto site = [&](size_t s, int l) {
            i0[s] = a * now[s] + q1f * q1[s] + i1f * i1[s];
            const double limit = current_least + rel * std::max(std::fabs(i0[s]), std::fabs(i1[s]));
            const double held = rel * std::max(std::max(std::fabs(now[s]), std::fabs(q1[s])), charge_least) / h;
            const double tolerance = factor * std::max(limit, held);
            const double e0 = (now[s] - q1[s]) / h, e1 = (q1[s] - q2[s]) / h1, e2 = (q2[s] - q3[s]) / h2;
            const double e01 = (e0 - e1) / (h + h1), e12 = (e1 - e2) / (h1 + h2);
            const double two = tolerance / std::max(current_least, .08333333333 * std::fabs((e01 - e12) / (h + h1 + h2)));
            second[l] = two < second[l] ? two : second[l];
            if (order == 1) { const double one = tolerance / std::max(current_least, .5 * std::fabs(e01)); first[l] = one < first[l] ? one : first[l]; }
        };
        const int n = charge.size(), to = team.to(n, t, W);
        int s = team.from(n, t, W);
        for (; s + W <= to; s += W) for (int l = 0; l < W; l++) site(s + l, l);
        for (; s < to; s++) site(s, 0);
        team.wait(t);
    }

    // b4cvtest.c for the devices that do not stand at the iterate.
    bool stand(const Vec& at) const {
        const Tolerances& t = run.tolerance;
        for (int p : limited_now) {
            const Cells& e = cells[p / W];
            const Asked& a = asked[p / W];
            const int l = p % W, place[4] = {0, 1, 3, 2};
            double away = 0;
            for (int k = 0; k < 4; k++) away = std::max(away, std::fabs(at[a.node[k][l]] - limited_at[p][place[k]]));
            if (away <= 1e-12) continue;
            for (int r : {0, 2}) {
                double here = e.f[r][l], there = here;
                for (int k = 0; k < 3; k++) { here += e.g[3 * r + k][l] * (limited_at[p][place[k]] - limited_at[p][2]); there += e.g[3 * r + k][l] * (at[a.node[k][l]] - at[a.node[3][l]]); }
                if (std::fabs(there - here) > t.rel * std::max(std::fabs(there), std::fabs(here)) + t.current) return false;
            }
        }
        return true;
    }

    bool by_held(double a, const Vec& b, Vec& answer) {
        const double from = seconds_now();
        const long made = linear.factors;
        const HeldLinear::Kept* f = linear.factor_for(a, A.data());
        if (linear.factors != made) held_factor_s += seconds_now() - from;
        if (!f) return false;
        for (int k = 0; k < U; k++) tolerance_of[k] = run.tolerance.rel * std::fabs(x[node_at[k]]) + run.tolerance.volt;
        team.run([&](int t) { linear.solve(*f, A.data(), b.data(), tolerance_of.data(), t); });
        held_iterations++;
        answer = linear.x;
        run.count.solves += linear.used;
        return linear.converged;
    }
    bool by_exact(const Vec& b, Vec& answer) {
        if (!exact) exact = best_exact(rows, Vec(A.begin(), A.begin() + entries), data, exact_kind);    // the held solve did not converge
        answer = b;
        run.count.factors++;
        run.count.solves++;
        if (!exact->factor(A)) {                                // a frozen pivot failed: once by the testbed's own fronts
            run.count.notes["pivot_failed"]++;
            FrontFactor other(rows);
            if (!other.factor(A)) refuse("singular matrix");
            other.solve(answer.data());
            return true;
        }
        exact->solve(answer.data());
        return true;
    }
    void solve_system(double a, const Vec& b, Vec& answer) {
        if (choice.open) {
            Choice::Band& band = choice.band(a);
            // A thinned factor of the matrix itself serves some eight solves, and the first of them pays for it.
            if (band.tried >= (band.whole ? 12 : 3)) band.exact = band.us > choice.exact_now();
            if (!band.exact) {
                const double from = seconds_now(), made = held_factor_s;
                if (by_held(a, b, answer)) {
                    const double us = 1e6 * (seconds_now() - from - (held_factor_s - made));
                    band.us = band.tried ? band.us + (us - band.us) / std::min(band.tried + 1, band.whole ? 24 : 10) : us;
                    band.tried++;
                    band.whole |= linear.whole_on >= 0;
                    choice.by_held++;
                    return;
                }
                band.exact = true;                              // it did not converge: never again at this length
                band.us = 1e300; band.tried = 12;
            }
            choice.by_exact++;
            const double from = seconds_now();
            by_exact(b, answer);
            const double us = 1e6 * (seconds_now() - from);
            choice.exact_run_us = choice.exact_tried ? choice.exact_run_us + (us - choice.exact_run_us) / std::min(choice.exact_tried + 1, 10) : us;
            choice.exact_tried++;
            return;
        }
        if (choice.held && by_held(a, b, answer)) return;
        if (choice.held) run.count.notes["fell_back"]++;
        by_exact(b, answer);
    }

    void go() {
        const Tolerances& t = run.tolerance;
        Vec b(U), history(N), source_current(c.sources.size()), site_current(charge.size()), next_x(N), into(c.sources.size());
        double clock = 0;
        auto lap = [&](int part) { if (profile) { const double now = seconds_now(); spent[part] += now - clock; clock = now; } };
        while (true) {
            Clock before = run.clock;
            const Step step = run.hooks.propose(run, before);
            const double h = step.h, time = before.time + h, a = step.order == 1 ? 1 / h : 2 / h, q1 = -a, i1 = step.order == 1 ? 0 : -1;
            const Past_ &one = past[0], &two = past[1];
            const double slope = h / one.h;
            for (int n = 0; n < N; n++) x[n] = one.x[n] + slope * (one.x[n] - two.x[n]);
            for (int n = 0; n < N; n++) history[n] = q1 * one.Q[n] + i1 * one.I[n];
            const int groups = laddered ? ladders.groups.size() : 0;
            if (laddered) {
                ladders.prepare(a);
                team.run([&](int who) { ladders.remember(history, team.from(groups, who), team.to(groups, who)); team.wait(who); });
            }
            int iterations = 0;
            bool good = false, solved_exactly = false;
            census_time = time;
            if (profile) clock = seconds_now();
            while (true) {
                census_iteration = iterations;
                turn_.fetch_add(1, std::memory_order_relaxed);
                target = x;
                for (size_t s = 0; s < c.sources.size(); s++) target[c.sources[s].node] = run.source_at(s, time);
                // The inner nodes of ladders begin where their ends put them; what they are predicted at enters nothing linear.
                if (laddered && iterations == 0) {
                    ladders.inside(target.data(), nullptr, x.data(), 0, groups);
                    ladders.inside(target.data(), nullptr, target.data(), 0, groups);
                }
                // The last system, solved exactly, is this one's too when no device moves off its model: nothing is left to do.
                auto empty = [&] { return certify && solved_exactly && chunks.empty() && limited_now.empty() && !junction; };
                if (profile) {
                    team.run([&](int who) { test(who); }); lap(0);
                    if (!empty()) {
                        team.run([&](int who) { evaluate(who); }); lap(1);
                        team.run([&](int who) { assemble(a, who); });
                    }
                } else team.run([&](int who) { test(who); if (empty()) return; evaluate(who); assemble(a, who); });
                if (empty()) { run.count.notes["certified"]++; previous = x; good = true; break; }
                for (int k = 0; k < U; k++) { const int n = node_at[k]; b[k] = -(sum[n] + history[n]); }
                lap(2);
                const long exact_ones = run.count.factors;
                solve_system(a, b, y);
                solved_exactly = run.count.factors != exact_ones;
                iterations++;
                run.count.iterations++;
                run.count.rounds++;
                lap(choice.held || choice.open ? 3 : 4);
                std::fill(dx.begin(), dx.end(), 0);
                for (size_t s = 0; s < c.sources.size(); s++) { const int n = c.sources[s].node; dx[n] = target[n] - x[n]; }
                for (int k = 0; k < U; k++) dx[node_at[k]] = y[k];
                if (laddered) {
                    for (int n = 0; n < N; n++) next_x[n] = x[n] + dx[n];
                    team.run([&](int who) { ladders.inside(next_x.data(), x.data(), dx.data(), team.from(groups, who), team.to(groups, who)); team.wait(who); });
                }
                double worst = 0;
                for (int n = 1; n < N; n++) {
                    next_x[n] = x[n] + dx[n];
                    const double over = std::fabs(dx[n]) / (t.rel * std::max(std::fabs(next_x[n]), std::fabs(x[n])) + t.volt);
                    if (!(over <= worst)) worst = over;
                }
                for (size_t s = 0; s < c.sources.size(); s++) into[s] = sum[c.sources[s].node] + history[c.sources[s].node];
                for (size_t k = 0; k < source_row.size(); k++) into[source_row[k]] += A[entries + k] * y[source_column[k]];
                bool settled = true;
                for (size_t s = 0; s < c.sources.size(); s++) {
                    if (!(std::fabs(into[s] - source_current[s]) <= t.rel * std::max(std::fabs(into[s]), std::fabs(source_current[s])) + t.current)) settled = false;
                    source_current[s] = into[s];
                }
                good = iterations >= 2 && !junction && worst <= 1 && settled && stand(x);
                previous = x;                                   // where the devices stood
                std::swap(x, next_x);
                if (good || iterations > 100) break;
            }
            if (!good) {
                run.count.rejected++;
                run.count.not_converged++;
                run.clock = before;
                run.clock.next_step = h / 8;
                run.clock.order = 1;
                if (run.clock.next_step <= run.least_step) refuse("time step too small");
                previous = past[0].x;
                continue;
            }
            if (profile) clock = seconds_now();
            if (!publish) x = previous;                         // ngspice keeps the point before the last update
            team.run([&](int who) { sum_charges(x, charge, node_charge, who); });
            lap(5);
            team.run([&](int who) { bound(site_current, a, q1, i1, h, before.order, who); });
            Bound limit;
            for (const Worker& w : workers) for (int l = 0; l < W; l++) { limit.first = std::min(limit.first, w.first[l]); limit.second = std::min(limit.second, w.second[l]); }
            limit.second = std::sqrt(limit.second);
            run.count.step_charges += charge.size();
            Clock after = before;
            const bool kept = run.hooks.judge(run, after, step, limit);
            lap(6);
            run.clock = after;
            previous = kept ? x : past[0].x;
            std::fill(was_limited.begin(), was_limited.end(), 0);
            if (!kept) {
                run.count.rejected++;
                if (after.next_step <= run.least_step) refuse("time step too small");
                continue;
            }
            std::rotate(past.begin(), past.begin() + 3, past.end());
            Past_& now = past[0];
            now.h = h;
            now.x = x;
            for (int n = 0; n < N; n++) now.I[n] = a * node_charge[n] + history[n];
            std::swap(now.Q, node_charge);
            std::swap(now.charge, charge);
            std::swap(now.current, site_current);
            run.count.steps++;
            Point point;
            point.time = time; point.h = h; point.x = x; point.order = step.order;
            run.published.push_back(std::move(point));
            if (after.time >= run.end * (1 - 1e-12) || nearly_equal(after.time, run.end)) break;
        }
        run.count.factors += linear.factors;
    }
};

} // namespace

IDEA(program, "a-wires") {
    run.hooks.transient.replace(idea, [](Run& run) {
        static std::function<void(Run&)> kept;  // its formulas are ngspice's: the converged judge may follow it
        kept = std::move(run.hooks.transient.call);
        run.hooks.transient.call = nullptr;
        const double from = seconds_now();
        Program program(run);
        const double begun = seconds_now();
        program.go();
        if (program.census) std::fclose(program.census);
        auto& notes = run.count.notes;
        notes["loop_s"] = seconds_now() - begun;
        notes["setup_s"] = begun - from;
        if (program.models > 1) notes["served_by_older"] = std::accumulate(program.served.begin(), program.served.end(), 0l);
        const Choice& choice = program.choice;
        notes["held"] = choice.open ? double(choice.by_held) / std::max(1l, choice.by_held + choice.by_exact) : choice.held;    // the share of the systems
        notes["exact_counted_us"] = choice.exact_us; notes["held_counted_us"] = choice.held_us;
        notes["exact_timed_us"] = choice.exact_timed_us;
        notes["exact_run_us"] = choice.exact_run_us;
        notes["lengths"] = choice.bands.size();
        if (program.exact) notes["exact " + program.exact->name] = program.exact->products;
        notes["held_factor_s"] = program.held_factor_s;
        const char* inside[5] = {"in_start", "in_sweeps", "in_products", "in_orthogonal", "in_tests"};
        if (program.profile) { const double all = std::max(1., double(std::accumulate(program.linear.ticks, program.linear.ticks + 5, 0ull))); for (int k = 0; k < 5; k++) notes[inside[k]] = program.linear.ticks[k] / all; }
        const char* making[4] = {"making_matrix", "making_L", "making_cut", "making_slices"};
        if (program.profile) { const double all = std::max(1., double(std::accumulate(program.linear.making, program.linear.making + 4, 0ull))); for (int k = 0; k < 4; k++) notes[making[k]] = program.linear.making[k] / all; }
        if (program.linear.whole_factors) { notes["whole_factors"] = program.linear.whole_factors; notes["whole_solves"] = program.linear.whole_solves; notes["renewed"] = program.linear.renewed; notes["whole_gticks"] = 1e-9 * program.linear.whole_ticks; }
        if (program.linear.again) notes["f64_again"] = program.linear.again;
        const char* names[7] = {"test_s", "evaluate_s", "assemble_s", "held_s", "exact_s", "publish_s", "bound_s"};
        if (program.profile) for (int k = 0; k < 7; k++) notes[names[k]] = program.spent[k];
    });
}
