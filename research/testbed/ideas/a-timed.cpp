// idea: a-timed
// name: Candidate A as a program to be timed
// changes: ngspice's steps, one at a time: every device tested (engine/budget.hpp), those that moved evaluated by eights, all
//          devices' own linear models summed into the matrix and the right side, the system solved on a held sparse L in f32
//          with GCR on the exact matrix (mx-incomplete), the point after the last update published (ce-publish). The same
//          arithmetic as ce-budget, ce-publish and mx-incomplete in the testbed's loop, on arrays laid out for it; partials
//          are kept in f32. where the last system was solved exactly and every device keeps its model at the new point, the step is accepted without
//          another system (ce-certify)
// class: no worse
// bench: tran
// hooks: transient
// term: time_1
// options, to leave a part out: replay=budget (vntol: r5t-R1's rule; none: every device evaluated), publish=1, certify=1.
//          factor=auto (chosen as `Choice` says), held, exact; exact= the first word of a kind in engine/exact.hpp, thin (engine/thin.hpp), or none: thin where it is, else the
//          soonest; share=1e-5, loose=1e-3 (0: every solve to `share`), near=2.1 (1: a factor for every length at once), price=40, probe=<file> (every held solve beside an exact one), whole_matrix=1 (a thinned L U of the matrix itself where steps are long; 0: never), renew=25, incomplete=1e-3, reach_each=0 (engine/held_linear.hpp); those of engine/budget.hpp; threads=1;
//          order=auto (minimum degree, or the core's nested dissection where the sweeps' longest path is a fifth shorter for at most 5% more entries (a thin exact factor: whatever it adds, since its steps go by eights only where there are branches); amd, nd);
//          parts=0: into how many parts the circuit is cut (engine/parts.hpp), a power of two; 0: one for 200 unknowns, at most 16.
//          More threads than parts only evaluate. The bits depend on it,
//          and not on the threads; profile=0: 1 notes the seconds of each part; trace=0: 1, or a number of cores (one thread) notes what the run would
//          take on so many cores, 1: one for each part (engine/team.hpp), in ms: of each phase the parts' sum, the path, what one does alone, the meetings
//          third=0: 3, a transistor's current is integrated to third order from its last three values wherever its nets' stiffness
//          allows (campaign/third/REPORT.md); soft=1: behind a corner the trapezoid up to this stiffness; only=0: 1 or 2, a probe, third order in the steps under the longest length alone or in those of it alone; stretch=1: ngspice's own longest step times this, points between written by a cubic
// kill: on one core under 15x stock ngspice 45.2 with KLU on logic_10k: the seconds of this loop against ngspice's transient
//       analysis time, one thread, same machine, same turn (the line ci-relax-timed was given); or over the accuracy limit there; or
//       a number of iterations or evaluations more than 1% from the testbed's own with the three ideas
// line for the choice of the factor, written before its first run (22 Dec, 16:30): on every timed case (logic_1k, the four
//       10,000-transistor circuits, tran_post_2k, digital_pll, caravel_clocking) and every machine timed, the loop with the
//       choice is at most 10% slower than the better of the two forced ones, the trial's own cost included; where the two are more
//       than 10% apart it must end on the better one
// line for two real cores, written before the parts were made for it (22 Dec, 19:28; given by the lead): the loop on two threads,
//       each on a core of its own, at least 1.7 times as fast as on one on logic_10k and digital_pll, and 1.6 times on sram_10k;
//       the same bits on one and two threads for a fixed choice of the factor. Added by us: on one thread no more than 5% slower
//       than the program before (82c330f) on the same machine in the same turn, or the ratio is worth nothing
//       result (campaign/combined/logs/own_final_ba0ac25.txt; three EPYC 9V74, one Xeon 6975P-C): bits equal everywhere; on one
//       thread 3 to 18% faster than before. sram_10k 1.90 to 1.95: met. digital_pll 1.76 and 1.77 on EPYC, 1.62 on the Xeon: met on
//       one maker's only. logic_10k 1.68 to 1.69 and 1.55: NOT met. (b41201d met all three ratios, 1.71 to 1.99, on three machines, but
//       was 7 to 9% slower than before on one thread of a fourth kind, a Xeon 8370C, so it failed our own addition.)
// line for the tree of tops (given by the lead), committed before it was written, 22 Dec, 22:24: the top that all parts lead to is itself
//       cut into a tree, on the core's nested dissection order where that shortens the path. Against ba0ac25 in the same job: the
//       trace at 16 parts (the loop's longest path and what one thread does alone, the whole loop, not the solve only) at most 0.65
//       of today's on digital_pll and caravel_clocking and no worse on logic_10k; one thread within 3% of today's; the same bits for
//       any number of threads, the program's own number of parts being fixed by the circuit's size; on two real cores no slower.
//       What the order adds to L is counted
//       result (campaign/combined/logs: last_1286b02, last_00f7eb9, tree_*): bits equal at 1 and 2 threads on every case and machine for a fixed
//       choice (1 to 4 on logic_1k, digital_pll, opamp_loop): met. Trace, the program's own order: logic_10k 0.83 to 0.90: met;
//       caravel_clocking 0.59 to 0.72 over seven traces, the middle one 0.62: met in the middle, not in each; digital_pll 0.68 to
//       0.80, the middle one 0.72: NOT met. One thread -1 to +3%: met but for its edge. Two cores: digital_pll 2 to 6% and
//       logic_10k 1 to 5% slower, the others -2 to +3%: NOT met. L grows by 1% with the dissection on caravel_clocking; on logic_10k
//       it would by 18%, so minimum degree stays there. Nodes by the inverse of their own triangle (96a35e9): no shorter path, dropped
// kill-if: accuracy("logic_10k") > 1
// record: priced at some 280 ms on one core (campaign combined, 22 Dec)
//
// Owner's rule O-BA: nothing is summed ahead over the devices that keep their model; every round reads each device's own cells.
//
// Who does what. The unknowns are cut into a tree of parts (engine/parts.hpp); a thread owns whole parts, together a unit: their rows of the
// matrix, their nodes, and the devices that hang mostly on them. It writes nothing but its own, so nothing is summed twice and no line of
// memory goes back and forth, but for what one part must know of another. A device's model at the point of the round
// goes into a staging place, and every row pulls its terms from there (engine/pulls.hpp).
#include "../engine/budget.hpp"
#include "../engine/exact.hpp"
#include "../engine/held_linear.hpp"
#include "../engine/pulls.hpp"
#include "../engine/thin.hpp"
#include <chrono>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>

extern "C" void evaluate_to(const double* card, int kind, size_t count, const double (*points)[4], double* const* out);   // model/lib.zig

namespace {

double seconds_now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

const int W = 8;
// Terminals: drain, gate, bulk, each against the source; the source's row and column are minus the sums of the others.
struct alignas(64) Asked { double at[3][W]; float weight[3][W], travelled[3][W]; int node[4][W]; };     // node: d, g, b, s
struct alignas(64) Cells { double f[3][W], q[3][W]; float g[9][W], c[9][W]; };                         // f, q: at zero volts of the line
// What a round pulls of a device: its 4 x 4 of the matrix (d g b s).
struct alignas(64) Stamp { float m[16][W]; };

// Eight devices side by side, written as vectors: left to the compiler, the short loops stayed scalar.
typedef double D8 __attribute__((vector_size(64), may_alias));
typedef float F8 __attribute__((vector_size(32), may_alias));
typedef int I8 __attribute__((vector_size(32), may_alias));
inline D8 at_nodes(const double* x, const int* n) { return D8{x[n[0]], x[n[1]], x[n[2]], x[n[3]], x[n[4]], x[n[5]], x[n[6]], x[n[7]]}; }
inline F8 narrow(D8 v) { return __builtin_convertvector(v, F8); }
inline D8 wide(F8 v) { return __builtin_convertvector(v, D8); }
inline F8 size_of(F8 v) { return (F8)((I8)v & 0x7fffffff); }
inline F8 larger(F8 a, F8 b) { return a > b ? a : b; }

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
    struct Band { double a; int tried = 0; double us = 0; bool exact = false, whole = false; };      // exact without a trial: from its neighbour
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
    const int N, U, D;
    ReplayBudget rule;
    const bool profile, publish, certify;
    int replay = 0;                             // 0 by budget, 1 within vntol, 2 never
    Team team;
    Parts parts;
    Shares shares;
    HeldLinear linear;
    std::unique_ptr<ExactFactor> exact;
    std::unique_ptr<ThinFactor> thin;           // in its place where the exact factor is thin
    bool is_thin = false;
    std::string data, exact_kind, wanted;
    Choice choice;
    // Nodes in the program's order: the unknowns by their place in the elimination, ground (U), the sources (U + 1 + s).
    Ints place, node_at;                        // node -> place and back
    Rows rows;                                  // the matrix in that order
    // Devices by part, in a part by card; a part has whole blocks, its last places empty.
    Ints block_from, device_at;                 // by part; place -> device or -1
    int blocks = 0;
    Lines<Asked> asked;
    Lines<Cells> cells;
    Lines<Curve> curve;
    Lines<Stamp> stamp;
    // Currents (or charges) into nodes: the devices' Flow, then each wire's and capacitor's twice, once with each sign.
    Lines<double> flow, charge_flow;
    struct Wire { int a, b; double value; };    // conductance or capacitance
    std::vector<Wire> wires, capacitors;        // by part
    Ints wire_from, capacitor_from;
    size_t wire_at = 0, capacitor_at = 0, capacitor_site = 0;   // where they begin in `flow`; in the sites
    // The matrix, then behind `entries` the rows of the source nodes, by column, then a zero.
    int entries = 0;
    Ints source_row, source_column, extra_from; // source, unknown's place; by part
    Lines<double> A, wire_g, wire_c;            // wire_g, wire_c: the wires' own part of a slot, the same all run
    struct Pulled { Pulls matrix, nodes; };
    std::vector<Pulled> pulled;                 // by unit
    // What is summed over many devices, part by part, so that the order does not depend on the units: of a part the terms of each
    // source's node, its slots of the source rows, and its sums: by source, and by card for the held matrix.
    struct alignas(64) Summed { std::vector<Ints> terms; Ints extras; Vec into, charge, met, mean; };
    std::vector<Summed> summed;
    struct Past_ { double h = 0; Lines<double> x, Q, I, charge, current; };
    std::vector<Past_> past;                    // newest first, four
    Lines<double> x, target, next_x, history, b, y, charge, current, node_charge, previous, tolerance_of;
    Lines<std::array<double, 4>> limited_at;    // points of devices that did not stand at the iterate
    Lines<int> limited_in;                      // the round in which that was
    int round = 1;
    struct Chunk { int card, from, to; };
    struct alignas(64) Part {
        std::vector<Ints> wake;                 // by card: places
        std::vector<Chunk> chunks;
        long awake = 0;
        double worst = 0, first[W], second[W];
        alignas(64) std::atomic<int> next{0};
    };
    std::vector<Part> part;                     // by unit
    struct alignas(64) Worker { Ints limited; bool junction = false; std::vector<std::array<double, 4>> point; std::vector<std::array<double, 40>> made; std::vector<double*> out; };
    std::vector<Worker> workers;
    double spent[8] = {};                       // test, evaluate, assemble, held, exact, publish, bound
    double held_factor_s = 0;

    // Third order (campaign/third): of each transistor the static currents into d, g, b at the last two accepted points, the factor on its
    // lines in this step (1: the trapezoid), what it adds to the step's known part, and the stiffness of its nets over h.
    // The longest step from `time` on: ngspice's own while a source moves, and no more than so many to a ramp; stretched at rest.
    double longest_from(double time) const {
        const double d = 1e-3 * natural;
        double longest = stretched;
        for (size_t i = 0; i < c.sources.size(); i++) {
            const Source& s = c.sources[i];
            if (s.is_dc) continue;
            const double now = run.source_at(i, time + d), then = run.source_at(i, time + 2 * d);
            if (now == then) continue;
            const double ramp = (then > now) == (s.high > s.low) ? s.rise : s.fall;
            longest = std::min({longest, natural, per_ramp > 0 ? ramp / per_ramp : natural});
        }
        return longest;
    }
    double stretched = 0, per_ramp = 0;
    double ahead = 0;                           // of the parabola's term beyond the line in the first iterate
    int smooth = 0;                             // accepted steps since the last corner
    double third = 0, natural = 0, corner_soft = 0;
    bool scaled = false;                        // some transistor's factor is not 1 in this step
    struct alignas(64) Eight3 { double v[3][W]; };
    struct alignas(64) Eight1 { double v[W]; };
    Lines<Eight3> still, still_before, still_now;
    Lines<Eight1> scale, loose;
    Lines<double> known_flow;
    Ints net_of;                                // node (place) -> net, -1: held by a source
    struct Tied { int p, i, k; };               // two terminals of one transistor on one net
    std::vector<Tied> tied;
    Vec net_g, net_c, net_wired;                // by net, from 1
    struct alignas(64) Own_ { float v[6][W]; };  // conductance of drain and source to themselves, capacitance of d, g, b, s
    struct alignas(64) Nets { int at[4][W]; };   // the nets of d, g, b, s; 0: held
    Lines<Own_> own;
    Lines<Nets> nets_at;
    long by[2][2] = {};                         // transistors by step (0: at the longest length, 1: shorter) and rule (0: the trapezoid, 1: third order)
    int only = 0;                               // a probe: third order in the shorter steps alone (1), in the longest alone (2)
    int shorter() const { return now_.h < .999 * natural; }

    void lay_third() {
        still.assign(blocks, Eight3{}); still_before = still; still_now = still;
        scale.assign(blocks, Eight1{}); loose = scale;
        known_flow.assign(flow.size(), 0);
        for (auto& e : scale) for (double& v : e.v) v = 1;
        Ints root(N);
        std::iota(root.begin(), root.end(), 0);
        const auto find = [&](int n) { while (root[n] != n) n = root[n] = root[root[n]]; return n; };
        for (const Wire& w : wires) root[find(w.a)] = find(w.b);
        std::vector<char> held(N, 0);
        for (int n = U; n < N; n++) held[find(n)] = 1;
        net_of.assign(N, -1);
        Ints made(N, -1);
        int nets = 1;
        for (int n = 0; n < U; n++) { const int f = find(n); if (held[f]) continue; if (made[f] < 0) made[f] = nets++; net_of[n] = made[f]; }
        net_wired.assign(nets, 0);
        own.assign(blocks, Own_{}); nets_at.assign(blocks, Nets{});
        for (int b_ = 0; b_ < blocks; b_++) for (int k = 0; k < 4; k++) for (int l = 0; l < W; l++) nets_at[b_].at[k][l] = std::max(0, net_of[asked[b_].node[k][l]]);
        for (const Wire& w : capacitors) { const int i = net_of[w.a], k = net_of[w.b]; if (i == k) continue; if (i >= 0) net_wired[i] += w.value; if (k >= 0) net_wired[k] += w.value; }
        for (int p = 0; p < (int)device_at.size(); p++) if (device_at[p] >= 0) for (int i = 0; i < 4; i++) for (int k = 0; k < 4; k++) {
            const int n = net_of[asked[p / W].node[i][p % W]];
            if (i != k && n >= 0 && n == net_of[asked[p / W].node[k][p % W]]) tied.push_back({p, i, k});
        }
    }
    // The stiffness of every transistor's channel nets, for a step of one second: at an accepted point, by one thread.
    void weigh_nets() {
        std::fill(net_g.begin(), net_g.end(), 0); net_g.resize(net_wired.size(), 0);
        net_c = net_wired;
        const auto cell = [](const float (&m)[9][W], int i, int k, int l) {      // d g b s; the source's row and column from the others
            if (i < 3 && k < 3) return double(m[3 * i + k][l]);
            double v = 0;
            if (i < 3) for (int j = 0; j < 3; j++) v -= m[3 * i + j][l];
            else if (k < 3) for (int j = 0; j < 3; j++) v -= m[3 * j + k][l];
            else for (int j = 0; j < 9; j++) v += m[j][l];
            return v;
        };
        // Every net has a place for what hangs on none (0): nothing is asked.
        double *g_ = net_g.data(), *c_ = net_c.data();
        for (int b_ = 0; b_ < blocks; b_++) {
            const Nets& n = nets_at[b_];
            const Own_& o = own[b_];
            for (int l = 0; l < W; l++) { g_[n.at[0][l]] += o.v[0][l]; c_[n.at[0][l]] += o.v[2][l]; c_[n.at[1][l]] += o.v[3][l]; c_[n.at[2][l]] += o.v[4][l]; g_[n.at[3][l]] += o.v[1][l]; c_[n.at[3][l]] += o.v[5][l]; }
        }
        for (const Tied& e : tied) {
            const Cells& m = cells[e.p / W];
            const int n = net_of[asked[e.p / W].node[e.i][e.p % W]];
            net_g[n] += cell(m.g, e.i, e.k, e.p % W); net_c[n] += cell(m.c, e.i, e.k, e.p % W);
        }
        for (size_t n = 1; n < net_g.size(); n++) net_g[n] = net_g[n] / std::max(net_c[n], 1e-19);
        g_[0] = 0;
        for (int b_ = 0; b_ < blocks; b_++) for (int l = 0; l < W; l++) loose[b_].v[l] = std::max(g_[nets_at[b_].at[0][l]], g_[nets_at[b_].at[3][l]]);
    }
    // The weights of this step, and into `history` what is known of it: the currents of the points behind.
    void look_back(int t) {
        const double r = now_.h / past[0].h, w = .5 - r / (6 * (1 + r)), o = .5 + r / 6, v = -r * r / (6 * (1 + r)), most = only == 0 || (only == 1) == shorter() ? third / std::max(1., r) / now_.h : -1;
        const bool second = now_.step.order == 2;
        mine(t, [&](int p) {
            for (int b_ = block_from[low(p)]; b_ < block_from[high(p)]; b_++) {
                double* into = &known_flow[4 * W * (size_t)b_];
                if (!second) {
                    // Behind a corner: the trapezoid for a transistor whose nets are soft, for its current does not jump; first order for the rest.
                    const auto soft = *(const D8*)loose[b_].v <= corner_soft / now_.h;
                    const D8 none{}, half = none + .5, of_now = soft ? half : none;
                    *(D8*)scale[b_].v = soft ? half : none + 1;
                    D8 left{};
                    for (int k = 0; k < 3; k++) { const D8 u = of_now * *(const D8*)still[b_].v[k]; ((D8*)into)[k] = u; left -= u; }
                    ((D8*)into)[3] = left;
                    continue;
                }
                const auto by = *(const D8*)loose[b_].v <= most;
                const D8 one = D8{} + 1, of_now = by ? one * (2 * o) : one, of_before = by ? one * (2 * v) : D8{};
                *(D8*)scale[b_].v = by ? one * (2 * w) : one;
                D8 left{};
                for (int k = 0; k < 3; k++) { const D8 u = of_now * *(const D8*)still[b_].v[k] + of_before * *(const D8*)still_before[b_].v[k]; ((D8*)into)[k] = u; left -= u; }
                ((D8*)into)[3] = left;
            }
            pairs(wires, wire_from, wire_at, second ? 1 : 0, p, past[0].x.data(), known_flow.data(), nullptr);
        });
        team.wait(t);
        mine(t, [&](int p) {
            pulled[p].nodes.run(known_flow.data(), [&](int n, double u) { history[n] = now_.q1 * past[0].Q[n] + u; });
            for (int k = low(p); k < high(p); k++) for (size_t s = 0; s < c.sources.size(); s++) summed[k].into[s] = sum_of(known_flow.data(), summed[k].terms[s].data(), summed[k].terms[s].size());
        });
        team.alone(t, 0, [&] {
            scaled = second || corner_soft > 0;
            history[U] = 0;
            for (size_t s = 0; s < c.sources.size(); s++) { double u = now_.q1 * past[0].Q[U + 1 + s]; for (const Summed& p : summed) u += p.into[s]; history[U + 1 + s] = u; }
            if (profile && second) for (int p = 0; p < (int)device_at.size(); p++) if (device_at[p] >= 0) by[shorter()][scale[p / W].v[p % W] != 1]++;
        });
    }

    template <class F> void mine(int t, F&& f) const { linear.mine(t, f); }
    // A unit's parts, for what is laid out by part: from low to high.
    int low(int u) const { return shares.set[u].lo; }
    int high(int u) const { return shares.set[u].hi; }
    // The nodes a unit keeps: its unknowns; ground and the sources go with the last one.
    template <class F> void my_nodes(int t, F&& f) const { mine(t, [&](int u) { linear.rows_of(u, f); if (u == shares.units - 1) f(U, N); }); }
    template <class F> void my_unknowns(int t, F&& f) const { linear.my_rows(t, f); }

    static constexpr double thin_most = 30;     // products of the exact factor for an unknown; over that lanes and tiles are sooner

    static int parts_wanted(Run& r) {           // by the circuit alone, so that the bits do not depend on the threads
        const int given = r.option("parts", 0), wanted = given > 0 ? given : std::min(16, r.circuit.unknowns / 200);
        int p = 1;
        while (2 * p <= wanted) p *= 2;
        return p;
    }

    Program(Run& r) : run(r), c(r.circuit), N(c.nodes), U(c.unknowns), D(c.devices.size()), rule(ReplayBudget::of(r)), profile(r.option("profile", 0)), publish(r.option("publish", 1)), certify(r.option("certify", 1)), team(r.option("threads", 1)), linear(team, parts, shares), past(4), workers(team.size) {
        auto text = [&](const char* name, const char* otherwise) { const auto at = r.options.find(name); return at == r.options.end() ? std::string(otherwise) : at->second; };
        wanted = text("factor", "auto"); exact_kind = text("exact", "");
        const std::string rule_ = text("replay", "budget");
        replay = rule_ == "vntol" ? 1 : rule_ == "none" ? 2 : 0;
        data = text("data", ".");
        if (const std::string to = text("probe", ""); !to.empty()) probe = std::fopen(to.c_str(), "w");
        rule.length = r.end;
        third = r.option("third", 0); ahead = r.option("ahead", .8); corner_soft = r.option("soft", 1); only = r.option("only", 0); natural = r.longest_step; stretched = natural * r.option("stretch", 1); per_ramp = r.option("per_ramp", 0);
        linear.cut = r.option("incomplete", 1e-3); linear.share = r.option("share", 1e-5); linear.loose = r.option("loose", 1e-3); linear.near = r.option("near", 2.1); linear.price = r.option("price", 40); linear.whole = r.option("whole_matrix", 1) != 0; linear.renew = r.option("renew", 25); linear.reach_each = r.option("reach_each", 0);
        const Point& first = run.history.front();
        const double a = 2 / (.1 * run.longest_step);           // of a step of a tenth of the longest
        lay_out(first, a);
        const auto by_node = [&](const Vec& v, Lines<double>& to) { to.assign(N, 0); for (int n = 0; n < N; n++) to[place[n]] = v[n]; };
        by_node(first.x, x);
        for (auto* v : {&target, &next_x, &previous}) *v = x;
        for (auto* v : {&history, &node_charge}) v->assign(N, 0);
        for (auto* v : {&b, &y, &tolerance_of}) v->assign(U, 0);
        charge.assign(capacitor_site + capacitors.size(), 0); current = charge;
        for (int p = 0; p < (int)device_at.size(); p++) if (device_at[p] >= 0) keep(p, first.device[device_at[p]].model);
        for (Past_& q : past) { q.h = first.h; q.x = x; q.I.assign(N, 0); q.current.assign(charge.size(), 0); q.charge = charge; q.Q.assign(N, 0); }
        if (third > 0) lay_third();
        team.run([&](int t) { sum_charges(x, t); });
        if (third > 0) { still = still_now; still_before = still; weigh_nets(); }
        for (Past_& q : past) { q.charge = charge; q.Q = node_charge; }
        linear.analyse(rows, A.size() - 1);
        linear.device_free = [this](double a_, Vec& held, int t) { device_free(a_, held, t); };
        // The counts that the choice starts from: a held factor and an exact one for steps of a tenth of the longest.
        bool l = false;
        if (wanted != "exact") { linear.pick(a); team.run([&](int t) { linear.make(a, t); }); l = linear.on >= 0; }
        if (wanted != "held") {
            team.run([&](int t) { assemble(a, t); });
            double timed = 1e300;
            if (is_thin) {
                thin = std::make_unique<ThinFactor>();
                thin->build(rows, parts, shares, A.size() - 1);
                for (int k = 0; k < 3; k++) { const double from = seconds_now(); team.run([&](int t) { by_thin(t); }); timed = std::min(timed, seconds_now() - from); }
            } else exact = best_exact(rows, A.data(), data, exact_kind, &timed);
            choice.exact_timed_us = 1e6 * timed;
            const double e = exact ? exact->entries : 0;
            choice.exact_us = thin ? (.8e-3 * thin->terms + .7e-3 * thin->steps) / team.size : exact->name == "lanes" ? .8e-3 * exact->products + 9e-3 * U : exact->name == "plain LU" ? 1e-3 * exact->products + 2e-3 * e : 2.5e-4 * exact->products + 1.4e-3 * 2 * e;
        }
        if (l) { size_t held = 0; for (const auto& p : linear.factor.piece) held += p.row.size(); choice.held_us = 6 * (2 * held * 1.7e-3 + entries * 1.4e-3 + 20 * U * .35e-3); }
        choice.held = wanted == "held" || (wanted == "auto" && l && choice.held_us <= choice.exact_us);
        choice.open = wanted == "auto" && l && std::max(choice.exact_us, choice.held_us) <= 4 * std::min(choice.exact_us, choice.held_us);
        if (wanted == "auto" && !l) choice.held = false;
    }

    // ---- where everything lies ----

    // The device-free matrix in the order of `run.unknown_rows`, for the first factor alone: it says where the parts are.
    Vec first_held(const Point& at, double a) const {
        Vec held(run.unknown_rows.column.size(), 0);
        const auto add = [&](int slot, double v) { if (slot >= 0 && run.entry_of_slot[slot] >= 0) held[run.entry_of_slot[slot]] += v; };
        const auto branch = [&](const int* s, int i, int k, int n, double v) { add(s[n * i + i], v); add(s[n * i + k], -v); add(s[n * k + i], -v); add(s[n * k + k], v); };
        for (size_t i = 0; i < c.resistors.size(); i++) branch(c.resistor_slots[i].data(), 0, 1, 2, 1 / c.resistors[i].value);
        for (size_t i = 0; i < c.capacitors.size(); i++) branch(c.capacitor_slots[i].data(), 0, 1, 2, a * c.capacitors[i].value);
        Vec all(c.cards.size(), 0), met(c.cards.size(), 0);
        for (int i = 0; i < D; i++) { all[c.devices[i].card] += std::fabs(at.device[i].model.g[0]); met[c.devices[i].card]++; }
        for (int i = 0; i < D; i++) {
            const int* s = c.device_slots[i].data();
            const double* m = at.device[i].model.c;
            for (int j = 0; j < 4; j++) for (int k = j + 1; k < 4; k++) branch(s, j, k, 4, std::max(0.0, -a * (m[4 * j + k] + m[4 * k + j]) / 2));
            branch(s, 0, 2, 4, all[c.devices[i].card] / met[c.devices[i].card] + 1e-9);
        }
        return held;
    }

    void lay_out(const Point& first, double a) {
        const Rows& given = run.unknown_rows;
        Ints order = least_degree(given);
        const std::string wish = run.options.count("order") ? run.options.at("order") : "auto";
        const Vec held = first_held(first, a);
        const int wanted_ = parts_wanted(run);
        // Where the exact factor is thin the tree is cut for it, and the held one, a part of its pattern, fits too.
        is_thin = wanted != "held" && (exact_kind.empty() || exact_kind == "thin") && whole_pattern(given, order, thin_most * U).n > 0;
        const auto cut = [&](Ints& by, Parts& to, Parts::Path& path) {
            SparseFactor l = is_thin ? whole_pattern(given, by, 8 * thin_most * U) : SparseFactor();
            if (is_thin ? l.n == 0 : !l.factor(given, held.data(), by, linear.cut)) return false;
            Vec extra(U);
            for (int k = 0; k < U; k++) extra[k] = 6 + .7 * (given.start[by[k] + 1] - given.start[by[k]]);
            path = to.cut(l, extra, wanted_, by);
            return true;
        };
        Parts::Path path, other_path;
        if (!cut(order, parts, path)) { SparseFactor l; l.n = U; l.start.assign(U + 1, 0); parts.cut(l, Vec(U, 1), 1, order); }     // no held factor: nothing to cut by
        else if (const auto dissect = CoreFactor::Library::at(data).order; dissect && wish != "amd" && (wanted_ > 2 || wish == "nd")) {
            std::vector<unsigned> by(U);
            Parts other;
            if (dissect(U, (const unsigned*)given.start.data(), (const unsigned*)given.column.data(), by.data())) {
                Ints order_(by.begin(), by.end());
                if (cut(order_, other, other_path) && (wish == "nd" || (other_path.longest < .8 * path.longest && (is_thin || other_path.entries < 1.05 * path.entries)))) { parts = other; order = order_; path = other_path; run.count.notes["dissected"] = 1; }
            }
        }
        run.count.notes["path"] = path.longest / std::max(1., path.all);
        const int traced = run.option("trace", 0);
        shares.build(parts, traced && team.size == 1 ? (traced == 1 ? parts.count : std::min(traced, parts.count)) : std::min(team.size, parts.count));    // more threads than parts only evaluate
        place.assign(N, -1); node_at.assign(N, 0);
        for (int k = 0; k < U; k++) place[c.node_of[order[k]]] = k;
        place[0] = U;
        for (size_t s = 0; s < c.sources.size(); s++) place[c.sources[s].node] = U + 1 + s;
        for (int n = 0; n < N; n++) { if (place[n] < 0) refuse("a-timed: a node that is neither unknown, ground nor a source"); node_at[place[n]] = n; }
        rows.n = U;
        rows.start.assign(1, 0);
        for (int k = 0; k < U; k++) {
            const int u = order[k], from = rows.column.size();
            for (int p = given.start[u]; p < given.start[u + 1]; p++) rows.column.push_back(place[c.node_of[given.column[p]]]);
            std::sort(rows.column.begin() + from, rows.column.end());
            rows.start.push_back(rows.column.size());
        }
        entries = rows.column.size();
        part = std::vector<Part>(shares.units);
        for (Part& p : part) p.wake.resize(c.cards.size());
        summed.resize(parts.count);
        for (Summed& p : summed) { p.terms.resize(c.sources.size()); p.into.assign(c.sources.size(), 0); p.charge = p.into; p.met.assign(c.cards.size(), 0); p.mean = p.met; }
        lay_devices();
        lay_wires();
        lay_pulls();
    }

    // A device goes to the part that most of its nodes are in, one that hangs on nodes above the parts alone to the emptiest part under
    // them; then the fuller parts hand over those that also touch others, until every part has its share.
    void lay_devices() {
        const int P = parts.count;
        struct Home { int part = -1, firm = 0, lo = 0, hi = 0; };
        const auto home = [&](const int* nodes) {
            Home h{-1, 0, 0, P};
            Ints votes(P, 0);
            int all = 0;
            for (int k = 0; k < 4; k++) if (const int n = nodes[k]; place[n] < U) {
                const Parts::Node& v = parts.node[parts.node_of[place[n]]];
                if (v.hi - v.lo < h.hi - h.lo) { h.lo = v.lo; h.hi = v.hi; }
                if (v.hi - v.lo == 1) { votes[v.lo]++; all++; }
            }
            for (int p = 0; p < P; p++) if (votes[p] > 0 && (h.part < 0 || votes[p] > votes[h.part])) h.part = p;
            if (h.part >= 0) h.firm = 2 * votes[h.part] - all;  // how firmly it belongs there
            return h;
        };
        std::vector<std::vector<std::pair<int, int>>> of(P);
        std::vector<std::pair<int, Home>> loose;
        for (int i = 0; i < D; i++) { const Home h = home(c.devices[i].node); if (h.part < 0) loose.push_back({i, h}); else of[h.part].push_back({h.firm, i}); }
        const size_t most = (D + P - 1) / P;
        const auto emptiest = [&](int lo, int hi) { int best = lo; for (int p = lo; p < hi; p++) if (of[p].size() < of[best].size()) best = p; return best; };
        for (auto& [i, h] : loose) of[emptiest(h.lo, h.hi)].push_back({-1, i});
        Ints over;
        for (auto& list : of) {
            std::stable_sort(list.begin(), list.end(), [](auto& x_, auto& y_) { return x_.first > y_.first; });
            while (list.size() > most) { over.push_back(list.back().second); list.pop_back(); }
        }
        for (int i : over) of[emptiest(0, P)].push_back({0, i});
        block_from = {0};
        for (auto& list : of) {
            const auto least = [&](int i) { int v = N; for (int n : c.devices[i].node) v = std::min(v, place[n]); return v; };
            std::sort(list.begin(), list.end(), [&](auto& x_, auto& y_) { const int i = x_.second, k = y_.second; return std::make_tuple(c.devices[i].card, least(i), i) < std::make_tuple(c.devices[k].card, least(k), k); });
            for (auto& e : list) device_at.push_back(e.second);
            while (device_at.size() % W) device_at.push_back(-1);
            block_from.push_back(device_at.size() / W);
        }
        blocks = block_from.back();
        asked.assign(blocks, Asked{}); cells.assign(blocks, Cells{}); stamp.assign(blocks, Stamp{});
        curve.assign(device_at.size(), Curve{}); limited_at.resize(device_at.size()); limited_in.assign(device_at.size(), -1);
        for (int p = 0; p < (int)device_at.size(); p++) {
            const int i = device_at[p];
            for (int k = 0; k < 4; k++) asked[p / W].node[k][p % W] = i < 0 ? U : place[c.devices[i].node[(int[4]){0, 1, 3, 2}[k]]];
        }
    }

    void lay_wires() {
        const int P = parts.count;
        const auto by_part = [&](const std::vector<TwoTerminal>& list, bool conductance, std::vector<Wire>& to, Ints& from) {
            std::vector<std::vector<Wire>> of(P);
            for (const TwoTerminal& e : list) {
                const int i = place[e.a], k = place[e.b], low = std::min(i, k);
                of[low < U ? parts.owner[low] : 0].push_back({i, k, conductance ? 1 / e.value : e.value});
            }
            from = {0};
            for (auto& list_ : of) { std::sort(list_.begin(), list_.end(), [](const Wire& x_, const Wire& y_) { return std::min(x_.a, x_.b) < std::min(y_.a, y_.b); }); to.insert(to.end(), list_.begin(), list_.end()); from.push_back(to.size()); }
        };
        by_part(c.resistors, true, wires, wire_from);
        by_part(c.capacitors, false, capacitors, capacitor_from);
        wire_at = 4 * W * (size_t)blocks;
        capacitor_at = wire_at + 2 * wires.size();
        capacitor_site = 3 * W * (size_t)blocks;
        flow.assign(capacitor_at + 2 * capacitors.size(), 0);
        charge_flow = flow;
    }

    void lay_pulls() {
        const int sources = c.sources.size();
        // The source rows' slots, by column.
        std::map<std::pair<int, int>, int> extra;               // (column, source)
        const auto meet = [&](int i, int k) { if (i > U && k < U) extra[{k, i - U - 1}] = 0; };
        for (int p = 0; p < (int)device_at.size(); p++) if (device_at[p] >= 0) for (int i = 0; i < 4; i++) for (int k = 0; k < 4; k++) meet(asked[p / W].node[i][p % W], asked[p / W].node[k][p % W]);
        for (const auto* list : {&wires, &capacitors}) for (const Wire& w : *list) { meet(w.a, w.b); meet(w.b, w.a); }
        for (auto& [at, slot] : extra) { slot = entries + source_row.size(); source_column.push_back(at.first); source_row.push_back(at.second); }
        const auto slot = [&](int i, int k) {
            if (i == U || k >= U) return -1;
            if (i > U) return extra.at({k, i - U - 1});
            return int(std::lower_bound(rows.column.begin() + rows.start[i], rows.column.begin() + rows.start[i + 1], k) - rows.column.begin());
        };
        const int slots = entries + source_row.size();
        A.assign(slots + 1, 0); wire_g.assign(slots, 0); wire_c.assign(slots, 0);
        for (const auto* list : {&wires, &capacitors}) for (const Wire& w : *list) for (auto [i, k, v] : {std::tuple<int, int, double>{w.a, w.a, w.value}, {w.a, w.b, -w.value}, {w.b, w.a, -w.value}, {w.b, w.b, w.value}})
            if (const int s = slot(i, k); s >= 0) (list == &wires ? wire_g : wire_c)[s] += v;
        std::vector<Ints> terms(slots), into(N);
        for (int p = 0; p < (int)device_at.size(); p++) if (device_at[p] >= 0) {
            const int block = p / W, l = p % W;
            for (int i = 0; i < 4; i++) {
                const int row = asked[block].node[i][l];
                into[row].push_back(4 * W * block + i * W + l);
                for (int k = 0; k < 4; k++) if (const int s = slot(row, asked[block].node[k][l]); s >= 0) terms[s].push_back(16 * W * block + (4 * i + k) * W + l);
            }
        }
        for (size_t e = 0; e < wires.size(); e++) { into[wires[e].a].push_back(wire_at + 2 * e); into[wires[e].b].push_back(wire_at + 2 * e + 1); }
        for (size_t e = 0; e < capacitors.size(); e++) { into[capacitors[e].a].push_back(capacitor_at + 2 * e); into[capacitors[e].b].push_back(capacitor_at + 2 * e + 1); }
        for (int s = entries; s < slots; s++) summed[parts.owner[source_column[s - entries]]].extras.push_back(s);
        for (int s = 0; s < sources; s++) for (int term : into[U + 1 + s]) summed[stage_part(term)].terms[s].push_back(term);
        pulled.resize(shares.units);
        for (int u = 0; u < shares.units; u++) {
            Ints own, nodes;
            linear.rows_of(u, [&](int lo, int hi) { for (int s = rows.start[lo]; s < rows.start[hi]; s++) own.push_back(s); for (int k = lo; k < hi; k++) nodes.push_back(k); });
            for (int p = low(u); p < high(u); p++) own.insert(own.end(), summed[p].extras.begin(), summed[p].extras.end());
            std::vector<Ints> lists;
            for (int s : own) lists.push_back(terms[s]);
            pulled[u].matrix.build(own, lists);
            lists.clear();
            for (int k : nodes) lists.push_back(into[k]);
            pulled[u].nodes.build(nodes, lists);
        }
    }
    int stage_part(size_t term) const {
        const auto of = [](const Ints& from, int at) { return int(std::upper_bound(from.begin() + 1, from.end(), at) - from.begin()) - 1; };
        return term < wire_at ? of(block_from, term / (4 * W)) : term < capacitor_at ? of(wire_from, (term - wire_at) / 2) : of(capacitor_from, (term - capacitor_at) / 2);
    }

    // ---- a device's model ----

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
            const double volt = rule.theta * (rule.tolerance.rel * std::fabs(point[r == 3 ? 2 : t[r]]) + rule.tolerance.volt);
            turn[0][r] = rule.safety / (volt * (own[0][r] + (rule.length > 0 ? own[1][r] / rule.length : 0)) + 1e-300);
            turn[1][r] = rule.length > 0 ? rule.safety / (volt * own[1][r] + 1e-300) : 0;
        }
        for (int k = 0; k < 3; k++) {
            double w = 0;
            for (int r = 0; r < 4; r++) w = std::max(w, std::max(known.current[k][r] * turn[0][r], known.charge[k][r] * turn[1][r]));
            known.weight[k] = w;
            a.weight[k][l] = w; a.travelled[k][l] = known.travelled[k];
        }
    }

    // ---- a round, every thread its own parts ----

    // The matrix the held factor is of (engine/device_free.hpp): wires, the devices' capacitances as branches, a mean conductance
    // of each card between drain and source.
    Vec mean_of;
    void device_free(double a, Vec& held, int t) {
        const int cards = c.cards.size();
        if (t == 0) mean_of.resize(cards);
        mine(t, [&](int p) {
            for (int o = low(p); o < high(p); o++) {
                Summed& to = summed[o];
                std::fill(to.met.begin(), to.met.end(), 0); std::fill(to.mean.begin(), to.mean.end(), 0);
                for (int q = W * block_from[o]; q < W * block_from[o + 1]; q++) if (device_at[q] >= 0) { const int card = c.devices[device_at[q]].card; to.mean[card] += std::fabs(cells[q / W].g[0][q % W]); to.met[card]++; }
            }
        });
        team.alone(t, 0, [&] { for (int k = 0; k < cards; k++) { double all = 0, met = 0; for (Summed& p : summed) { all += p.mean[k]; met += p.met[k]; } mean_of[k] = all / met; } });
        mine(t, [&](int p) {
            for (int q = W * block_from[low(p)]; q < W * block_from[high(p)]; q++) {
                const Cells& e = cells[q / W];
                const int l = q % W;
                double m[16] = {}, out[16] = {};                // d g b s
                for (int i = 0; i < 3; i++) for (int k = 0; k < 3; k++) { const double v = e.c[3 * i + k][l]; m[4 * i + k] = v; m[4 * i + 3] -= v; m[12 + k] -= v; m[15] += v; }
                const auto branch = [&](int i, int k, double g) { out[4 * i + i] += g; out[4 * i + k] -= g; out[4 * k + i] -= g; out[4 * k + k] += g; };
                for (int i = 0; i < 4; i++) for (int k = i + 1; k < 4; k++) branch(i, k, std::max(0.0, -a * (m[4 * i + k] + m[4 * k + i]) / 2));
                branch(0, 3, device_at[q] < 0 ? 0 : mean_of[c.devices[device_at[q]].card] + 1e-9);
                for (int k = 0; k < 16; k++) stamp[q / W].m[k][l] = out[k];
            }
        });
        team.wait(t);
        mine(t, [&](int p) { pulled[p].matrix.run(&stamp[0].m[0][0], [&](int s, double u) { if (s < entries) held[s] = wire_g[s] + a * wire_c[s] + u; }); });
    }

    // Which devices must be evaluated at x: the part's lists, by card.
    void test(int part_) {
        Part& me = part[part_];
        for (auto& list : me.wake) list.clear();
        const float cap = rule.cap;
        const float volt = run.tolerance.volt;
        for (int b_ = block_from[low(part_)]; b_ < block_from[high(part_)]; b_++) {
            const Asked& a = asked[b_];
            const D8 source = at_nodes(x.data(), a.node[3]);
            F8 move[3], most{};                                 // moves in f32
            I8 awake{};
            for (int k = 0; k < 3; k++) {
                const D8 d = at_nodes(x.data(), a.node[k]) - source, was = *(const D8*)a.at[k];
                move[k] = size_of(narrow(d - was));
                most = larger(most, move[k]);
                if (k == 0) awake = __builtin_convertvector((d >= 0) != (was >= 0), I8);
            }
            if (replay) awake |= replay == 2 ? I8{} - 1 : ~(most <= volt);
            else {
                F8 used{};
                for (int k = 0; k < 3; k++) {
                    const I8 far = move[k] > volt;
                    used += (F8)(far & (I8)(*(const F8*)a.weight[k] * move[k]));
                    awake |= far & (*(const F8*)a.travelled[k] + most > cap);
                }
                awake |= ~(most <= cap) | ~(used * most <= 1);
            }
            const int any = _mm256_movemask_ps((__m256)awake);
            if (!any) continue;
            for (int l = 0; l < W; l++) if (awake[l] && device_at[b_ * W + l] >= 0) me.wake[c.devices[device_at[b_ * W + l]].card].push_back(b_ * W + l);
        }
        me.chunks.clear();
        me.awake = 0;
        for (size_t card = 0; card < me.wake.size(); card++) {
            const int count = me.wake[card].size(), by = 64;
            for (int from = 0; from < count; from += by) me.chunks.push_back({(int)card, from, std::min(count, from + by)});
            me.awake += count;
        }
        me.next.store(0, std::memory_order_relaxed);
    }
    bool junction_somewhere() const { for (const Worker& w : workers) if (w.junction) return true; return false; }

    // ngspice's limiting of a waking device's point, against where it stood in the round before.
    void place_point(Worker& me, int p, std::array<double, 4>& point) {
        const Asked& a = asked[p / W];
        const Device& device = c.devices[device_at[p]];
        const int l = p % W, node[4] = {a.node[0][l], a.node[1][l], a.node[3][l], a.node[2][l]};
        const bool was = limited_in[p] == round - 1;
        std::array<double, 4> before, now;
        for (int k = 0; k < 4; k++) { now[k] = x[node[k]]; before[k] = was ? limited_at[p][k] : previous[node[k]]; }
        double gate = 0;
        for (int k : {0, 2}) gate = std::max(gate, std::fabs((now[1] - now[k]) - (before[1] - before[k])));
        const Limited limited = limit_point(device.sign, gate > .5 ? threshold_at(c.cards[device.card], before.data()) : 0, now.data(), before.data(), point.data());
        me.junction |= limited.junction;
        if (limited.moved) { me.limited.push_back(p); limited_at[p] = point; limited_in[p] = round; }
    }

    // Its own parts' lists first, then what others have not begun.
    void evaluate(int t) {
        Worker& me = workers[t];
        me.limited.clear(); me.junction = false;
        const int P = shares.units, own = linear.first_unit(t);
        unsigned long long all = 0, longest = 0;                // for the trace
        for (int turn = 0; turn < P; turn++) {
            const int from = (own + turn) % P;
            Part& of = part[from];
            if (of.next.load(std::memory_order_relaxed) >= (int)of.chunks.size()) continue;
            for (int at; (at = of.next.fetch_add(1, std::memory_order_relaxed)) < (int)of.chunks.size();) {
                const unsigned long long begun = team.trace.on ? __rdtsc() : 0;
                const Chunk& chunk = of.chunks[at];
                const int count = chunk.to - chunk.from, *where = &of.wake[chunk.card][chunk.from];
                if ((int)me.made.size() < count) { me.made.resize(count); me.out.resize(count); me.point.resize(count); for (int j = 0; j < count; j++) me.out[j] = me.made[j].data(); }
                for (int j = 0; j < count; j++) place_point(me, where[j], me.point[j]);
                evaluate_to(c.cards[chunk.card].words, c.cards[chunk.card].kernel, count, (const double(*)[4])me.point.data(), me.out.data());
                for (int j = 0; j < count; j++) learn(where[j], me.point[j].data(), me.made[j].data());
                if (team.trace.on) { const unsigned long long took = __rdtsc() - begun; all += took; longest = std::max(longest, took); }
            }
        }
        if (team.trace.on) team.trace.shared(all, longest, P);
    }

    // A = G + a C, and into each node the devices' currents and `a` times their charges at `target`, along their own lines; b is
    // minus that and minus what the past puts there.
    void assemble(double a, int t) { if (scaled) assemble_<true>(a, t); else assemble_<false>(a, t); }
    template <bool by_scale> void assemble_(double a, int t) {
        mine(t, [&](int p) {
            for (int b_ = block_from[low(p)]; b_ < block_from[high(p)]; b_++) {
                const Asked& q = asked[b_];
                const Cells& e = cells[b_];
                Stamp& to = stamp[b_];
                double* into = &flow[4 * W * (size_t)b_];
                D8* into_ = (D8*)into;
                F8* m = (F8*)to.m;                              // the solver reads f32, whatever is kept here
                const D8 source = at_nodes(target.data(), q.node[3]);
                D8 d[3], left{};
                for (int k = 0; k < 3; k++) d[k] = at_nodes(target.data(), q.node[k]) - source;
                F8 column[3] = {}, corner{};
                for (int r = 0; r < 3; r++) {
                    D8 all = by_scale ? *(const D8*)scale[b_].v * *(const D8*)e.f[r] + a * *(const D8*)e.q[r] : *(const D8*)e.f[r] + a * *(const D8*)e.q[r];
                    F8 row{};
                    for (int k = 0; k < 3; k++) {
                        const D8 g = wide(*(const F8*)e.g[3 * r + k]), v = (by_scale ? *(const D8*)scale[b_].v * g : g) + a * wide(*(const F8*)e.c[3 * r + k]);
                        const F8 w = narrow(v);
                        all += v * d[k];
                        m[4 * r + k] = w; row -= w; column[k] -= w;
                    }
                    m[4 * r + 3] = row; corner -= row;
                    into_[r] = all; left -= all;
                }
                for (int k = 0; k < 3; k++) m[12 + k] = column[k];
                m[15] = corner;
                into_[3] = left;
            }
            pairs(wires, wire_from, wire_at, 1, p, target.data(), flow.data(), nullptr);
            pairs(capacitors, capacitor_from, capacitor_at, a, p, target.data(), flow.data(), nullptr);
        });
        team.wait(t);
        mine(t, [&](int p) {
            const Pulled& from = pulled[p];
            from.matrix.run(&stamp[0].m[0][0], [&](int s, double u) { A[s] = wire_g[s] + a * wire_c[s] + u; });
            from.nodes.run(flow.data(), [&](int n, double u) { b[n] = -(u + history[n]); });
            for (int o = low(p); o < high(p); o++) for (size_t s = 0; s < c.sources.size(); s++) summed[o].into[s] = sum_of(flow.data(), summed[o].terms[s].data(), summed[o].terms[s].size());
        });
    }
    void pairs(const std::vector<Wire>& list, const Ints& from, size_t at, double times, int p, const double* v, double* into, double* site) {
        for (int e = from[low(p)]; e < from[high(p)]; e++) {
            const double u = times * list[e].value * (v[list[e].a] - v[list[e].b]);
            into[at + 2 * (size_t)e] = u; into[at + 2 * (size_t)e + 1] = -u;
            if (site) site[e] = u;
        }
    }

    // The charges of every site at `at`, along the devices' lines, and their sums into the nodes.
    void sum_charges(const Lines<double>& at, int t) { if (third > 0) sum_charges_<true>(at, t); else sum_charges_<false>(at, t); }
    template <bool also_still> void sum_charges_(const Lines<double>& at, int t) {
        mine(t, [&](int p) {
            for (int b_ = block_from[low(p)]; b_ < block_from[high(p)]; b_++) {
                const Asked& q = asked[b_];
                const Cells& e = cells[b_];
                double *s = &charge[3 * W * (size_t)b_], *into = &charge_flow[4 * W * (size_t)b_];
                const D8 source = at_nodes(at.data(), q.node[3]);
                D8 d[3], rest{};
                for (int k = 0; k < 3; k++) d[k] = at_nodes(at.data(), q.node[k]) - source;
                for (int r = 0; r < 3; r++) {
                    D8 v = *(const D8*)e.q[r];
                    for (int k = 0; k < 3; k++) v += wide(*(const F8*)e.c[3 * r + k]) * d[k];
                    ((D8*)s)[r] = ((D8*)into)[r] = v; rest -= v;
                }
                ((D8*)into)[3] = rest;
                if (also_still) {
                    F8 gs{}, cs{};
                    for (int r = 0; r < 3; r++) {
                        D8 v = *(const D8*)e.f[r];
                        for (int k = 0; k < 3; k++) { const F8 g = *(const F8*)e.g[3 * r + k]; v += wide(g) * d[k]; gs += g; cs += *(const F8*)e.c[3 * r + k]; }
                        *(D8*)still_now[b_].v[r] = v;
                    }
                    Own_& o = own[b_];
                    *(F8*)o.v[0] = *(const F8*)e.g[0]; *(F8*)o.v[1] = gs; *(F8*)o.v[2] = *(const F8*)e.c[0]; *(F8*)o.v[3] = *(const F8*)e.c[4]; *(F8*)o.v[4] = *(const F8*)e.c[8]; *(F8*)o.v[5] = cs;
                }
            }
            pairs(capacitors, capacitor_from, capacitor_at, 1, p, at.data(), charge_flow.data(), &charge[capacitor_site]);
        });
        team.wait(t);
        mine(t, [&](int p) {
            const Pulled& from = pulled[p];
            from.nodes.run(charge_flow.data(), [&](int n, double u) { node_charge[n] = u; });
            for (int o = low(p); o < high(p); o++) for (size_t s = 0; s < c.sources.size(); s++) summed[o].charge[s] = sum_of(charge_flow.data(), summed[o].terms[s].data(), summed[o].terms[s].size());
        });
        team.alone(t, 0, [&] { for (size_t s = 0; s < c.sources.size(); s++) { double v = 0; for (const Summed& p : summed) v += p.charge[s]; node_charge[U + 1 + s] = v; } });
    }

    // The sites' currents, and ngspice's truncation bound (cktterr.c) over them: a part's least, by eights.
    void bound(double a, double q1f, double i1f, double h, int order, int t) {
        const Tolerances& tolerances = run.tolerance;
        const double current_least = tolerances.current, rel = tolerances.rel, charge_least = tolerances.charge, factor = tolerances.truncation;
        const double h1 = past[0].h, h2 = past[1].h, by0 = 1 / h, by1 = 1 / h1, by2 = 1 / h2, by01 = 1 / (h + h1), by12 = 1 / (h1 + h2), third = .08333333333 / (h + h1 + h2);
        const double *now = charge.data(), *q1 = past[0].charge.data(), *q2 = past[1].charge.data(), *q3 = past[2].charge.data(), *was = past[0].current.data();
        double* i0 = current.data();
        mine(t, [&](int p) {
            // A part's own copies: the compiler cannot know that the sites do not lie over them.
            double first[W], second[W];
            std::fill(first, first + W, 1e300); std::fill(second, second + W, 1e300);
            const auto site = [&](size_t s, int l) {
                i0[s] = a * now[s] + q1f * q1[s] + i1f * was[s];
                const double limit = current_least + rel * std::max(std::fabs(i0[s]), std::fabs(was[s]));
                const double held = rel * by0 * std::max(std::max(std::fabs(now[s]), std::fabs(q1[s])), charge_least);
                const double tolerance = factor * std::max(limit, held);
                const double e0 = (now[s] - q1[s]) * by0, e1 = (q1[s] - q2[s]) * by1, e2 = (q2[s] - q3[s]) * by2;
                const double e01 = (e0 - e1) * by01, e12 = (e1 - e2) * by12;
                const double two = tolerance / std::max(current_least, third * std::fabs(e01 - e12));
                second[l] = two < second[l] ? two : second[l];
                if (order == 1) { const double one = tolerance / std::max(current_least, .5 * std::fabs(e01)); first[l] = one < first[l] ? one : first[l]; }
            };
            for (size_t s = 3 * W * (size_t)block_from[low(p)]; s < 3 * W * (size_t)block_from[high(p)]; s += W) for (int l = 0; l < W; l++) site(s + l, l);
            size_t s = capacitor_site + capacitor_from[low(p)];
            const size_t to = capacitor_site + capacitor_from[high(p)];
            for (; s + W <= to; s += W) for (int l = 0; l < W; l++) site(s + l, l);
            for (; s < to; s++) site(s, 0);
            std::copy(first, first + W, part[p].first); std::copy(second, second + W, part[p].second);
        });
    }

    // b4cvtest.c for the devices that do not stand at the iterate.
    bool stand(const Lines<double>& at) const {
        const Tolerances& t = run.tolerance;
        for (const Worker& w : workers) for (int p : w.limited) {
            const Cells& e = cells[p / W];
            const Asked& a = asked[p / W];
            const int l = p % W, order[4] = {0, 1, 3, 2};
            double away = 0;
            for (int k = 0; k < 4; k++) away = std::max(away, std::fabs(at[a.node[k][l]] - limited_at[p][order[k]]));
            if (away <= 1e-12) continue;
            for (int r : {0, 2}) {
                double here = e.f[r][l], there = here;
                for (int k = 0; k < 3; k++) { here += e.g[3 * r + k][l] * (limited_at[p][order[k]] - limited_at[p][2]); there += e.g[3 * r + k][l] * (at[a.node[k][l]] - at[a.node[3][l]]); }
                if (std::fabs(there - here) > t.rel * std::max(std::fabs(there), std::fabs(here)) + t.current) return false;
            }
        }
        return true;
    }

    // ---- the linear system ----

    void by_exact() {
        if (!exact) exact = best_exact(rows, A.data(), data, exact_kind);    // the held solve did not converge
        std::copy(b.begin(), b.end(), y.begin());
        run.count.factors++;
        run.count.solves++;
        if (!exact->factor(A.data())) {                           // a frozen pivot failed: once by the testbed's own fronts
            run.count.notes["pivot_failed"]++;
            FrontFactor other(rows);
            if (!other.factor(A.data())) refuse("singular matrix");
            other.solve(y.data());
            return;
        }
        exact->solve(y.data());
    }

    // Every thread: the thin factor and solve into y. `thin_good` is right after the next meeting.
    std::atomic<bool> thin_good{true};
    void by_thin(int t) {
        linear.walk(t, true, [&](int s) { if (!thin->run(thin->rising[s], A.data(), b.data())) thin_good = false; });
        linear.walk(t, false, [&](int s) { thin->run(thin->falling[s], A.data(), b.data()); for (const Span& w : shares.set[s].rows) for (int k = w.from; k < w.to; k++) y[k] = thin->value[thin->answer_at[k]]; });
    }

    // Every thread; the first decides, and keeps the clock.
    struct { bool held, made; Choice::Band* band; double from; } way;
    void solve_system(double a, int t) {
        team.alone(t, 0, [&] {
            way = {choice.held, false, nullptr, seconds_now()};
            if (choice.open) {
                way.band = &choice.band(a);
                // A thinned factor of the matrix itself serves some eight solves, and the first of them pays for it.
                if (way.band->tried >= (way.band->whole ? 12 : 3)) way.band->exact = way.band->us > choice.exact_now();
                way.held = !way.band->exact;
            }
            if (way.held) way.made = !linear.choose(a) && !linear.pick(a);
        });
        if (way.held) {
            if (linear.build) {
                linear.make_whole(A.data(), t);
                if (linear.whole_on < 0) team.alone(t, 0, [&] { linear.build = false; way.made = !linear.pick(a); });
            }
            if (way.made) {
                linear.make(a, t);
                team.alone(t, 0, [&] { const double now = seconds_now(); held_factor_s += now - way.from; way.from = now; });
            }
            if (linear.on >= 0) {
                my_unknowns(t, [&](int lo, int hi) { for (int k = lo; k < hi; k++) tolerance_of[k] = run.tolerance.rel * std::fabs(x[k]) + run.tolerance.volt; });
                linear.solve(A.data(), b.data(), tolerance_of.data(), t);
                team.alone(t, 0, [&] {
                    run.count.solves += linear.used;
                    way.held = linear.converged;
                    if (!linear.converged) { run.count.notes["fell_back"]++; return; }
                    if (!way.band) return;
                    Choice::Band& band = *way.band;
                    const double us = 1e6 * (seconds_now() - way.from);
                    band.us = band.tried ? band.us + (us - band.us) / std::min(band.tried + 1, band.whole ? 24 : 10) : us;
                    band.tried++;
                    band.whole |= linear.whole_on >= 0;
                    choice.by_held++;
                });
            } else { team.wait(t); if (t == 0) way.held = false; team.wait(t); }
            if (way.held) { my_unknowns(t, [&](int lo, int hi) { for (int k = lo; k < hi; k++) y[k] = linear.x[k]; }); return; }
            if (t == 0 && way.band) { way.band->exact = true; way.band->us = 1e300; way.band->tried = 12; }      // never again at this length
        }
        if (thin) {
            if (t == 0) way.from = seconds_now();
            by_thin(t);
        }
        team.alone(t, 0, [&] {
            const double from = thin ? way.from : seconds_now();
            if (!thin || !thin_good) { thin_good = true; by_exact(); }
            else { run.count.factors++; run.count.solves++; }
            if (!choice.open) return;
            choice.by_exact++;
            const double us = 1e6 * (seconds_now() - from);
            choice.exact_run_us = choice.exact_tried ? choice.exact_run_us + (us - choice.exact_run_us) / std::min(choice.exact_tried + 1, 10) : us;
            choice.exact_tried++;
        });
    }

    // ---- the run ----

    struct { Clock before; Step step; double h, time, a, q1, i1; int iterations; bool good, solved_exactly, empty, kept, done; long exact_ones; } now_;
    double clock = 0;
    Vec source_current, into;

    // Where a step was longer than ngspice's own longest, points at that distance, on the cubic through the four accepted ones around.
    void fill_in() {
        std::vector<Point>& to = run.published;
        std::vector<Point> all;
        all.reserve(size_t(run.end / natural) + to.size());
        const size_t n = to.size();
        std::vector<Point> kept_ = std::move(to);
        const Vec& start = run.history.front().x;
        const auto at = [&](long k) -> const Vec& { return k < 0 ? start : kept_[k].x; };
        const auto when = [&](long k) { return k < 0 ? 0. : kept_[k].time; };
        for (long k = 0; k < (long)n; k++) {
            const int parts_ = std::ceil(kept_[k].h / natural - 1e-6);
            if (parts_ > 1) {
                long use[4]; int m = 0;
                if (k >= 1 && kept_[k].order > 1) use[m++] = k - 2;
                use[m++] = k - 1; use[m++] = k;
                if (k + 1 < (long)n && kept_[k + 1].order > 1) use[m++] = k + 1;
                const double from = when(k - 1), h = kept_[k].h;
                for (int j = 1; j < parts_; j++) {
                    Point p;
                    p.time = from + h * j / parts_; p.h = h / parts_; p.order = kept_[k].order;
                    double w[4];
                    for (int i = 0; i < m; i++) { w[i] = 1; for (int l = 0; l < m; l++) if (l != i) w[i] *= (p.time - when(use[l])) / (when(use[i]) - when(use[l])); }
                    p.x.resize(N);
                    const double *a_ = at(use[0]).data(), *b_ = at(use[1]).data(), *c_ = m > 2 ? at(use[2]).data() : a_, *d_ = m > 3 ? at(use[3]).data() : a_;
                    const double w2 = m > 2 ? w[2] : 0, w3 = m > 3 ? w[3] : 0;
                    for (int i = 0; i < N; i++) p.x[i] = w[0] * a_[i] + w[1] * b_[i] + w2 * c_[i] + w3 * d_[i];
                    all.push_back(std::move(p));
                }
                kept_[k].h = h / parts_;                // read no more
            }
        }
        // Accepted ones move over last: the cubics read them until then.
        std::vector<Point> both;
        both.reserve(all.size() + n);
        size_t at_new = 0;
        for (size_t k = 0; k < n; k++) { while (at_new < all.size() && all[at_new].time < kept_[k].time) both.push_back(std::move(all[at_new++])); both.push_back(std::move(kept_[k])); }
        all = std::move(both);
        to = std::move(all);
    }

    void go() {
        source_current.assign(c.sources.size(), 0); into = source_current;
        now_ = {};
        team.trace.on = run.option("trace", 0) && team.size == 1;
        team.trace.phase = 7;
        team.run([&](int t) { while (!now_.done) step(t); });
        run.count.factors += linear.factors;
        if (stretched > natural * (1 + 1e-9)) fill_in();
    }

    // probe=<file>, one thread: after a held solve the same system is solved exactly. A line: step, iteration, time, h, on a whole
    // factor, directions, reach; the largest error in Newton's tolerances, its node and volts there; the largest in volts and
    // its node; the errors' sum and that of their sizes; devices woken at the point found, at the exact one, and by one alone;
    // then the update in tolerances, and whether it ended the step.
    std::FILE* probe = nullptr;
    bool looked = false;
    void look() {
        if (!way.held) return;
        const std::vector<double> found(y.begin(), y.begin() + U), stood(x.begin(), x.end());
        const auto count = run.count;
        by_exact();
        run.count = count;
        double most = 0, volts = 0, sum = 0, sizes = 0;
        int where = 0, there = 0;
        for (int n = 0; n < U; n++) {
            const double e = found[n] - y[n], over = std::fabs(e) / tolerance_of[n];
            if (over > most) { most = over; where = n; }
            if (std::fabs(e) > volts) { volts = std::fabs(e); there = n; }
            sum += e; sizes += std::fabs(e);
        }
        const double there_ = found[where] - y[where];
        std::vector<char> woken[2];
        long awake[2] = {};
        for (int which : {0, 1}) {
            for (int n = 0; n < U; n++) x[n] = stood[n] + (which ? y[n] : found[n]);
            for (int n = U; n < N; n++) x[n] = target[n];
            woken[which].assign(device_at.size(), 0);
            for (int p = 0; p < (int)part.size(); p++) { test(p); awake[which] += part[p].awake; for (const Ints& list : part[p].wake) for (int d : list) woken[which][d] = 1; }
        }
        long apart = 0;
        for (size_t d = 0; d < device_at.size(); d++) apart += woken[0][d] != woken[1][d];
        std::copy(stood.begin(), stood.end(), &x[0]);
        std::copy(found.begin(), found.end(), &y[0]);
        std::fprintf(probe, "%ld %d %.6g %.4g %d %d %.4g %.4g %d %.4g %.4g %d %.4g %.4g %ld %ld %ld", (long)run.count.steps, now_.iterations, now_.time, now_.h, linear.whole_on >= 0, linear.used, linear.reach, most, node_at[where], there_, volts, node_at[there], sum, sizes, awake[0], awake[1], apart);
        looked = true;
    }

    void step(int t) {
        const Tolerances& tolerance = run.tolerance;
        const auto lap = [&](int which) { if (team.trace.on) { team.trace.meet(); team.trace.phases[team.trace.phase].meetings--; team.trace.phase = which == 6 ? 7 : which == 3 || which == 4 ? 0 : which + 1; } if (profile && t == 0) { const double now = seconds_now(); spent[which] += now - clock; clock = now; } };
        auto& at = now_;
        team.alone(t, 0, [&] {
            at.before = run.clock;
            // While a source moves the longest step stays ngspice's own: what it drives is smoothed by nothing.
            if (stretched > natural || per_ramp > 0) run.longest_step = longest_from(at.before.time);
            at.step = run.hooks.propose(run, at.before);
            at.h = at.step.h; at.time = at.before.time + at.h; at.a = at.step.order == 1 ? 1 / at.h : 2 / at.h; at.q1 = -at.a; at.i1 = at.step.order == 1 ? 0 : -1;
            at.iterations = 0; at.good = at.solved_exactly = false;
        });
        {
            const Past_ &one = past[0], &two = past[1];
            const double slope = at.h / one.h;
            my_nodes(t, [&](int lo, int hi) { for (int n = lo; n < hi; n++) { x[n] = one.x[n] + slope * (one.x[n] - two.x[n]); history[n] = at.q1 * one.Q[n] + at.i1 * one.I[n]; } });
        }
        if (third > 0) {
            // The first iterate on the parabola through three points, where no corner parts them.
            const Past_ &one = past[0], &two = past[1], &three = past[2];
            if (ahead > 0 && at.step.order == 2 && smooth >= 2) {
                const double u = ahead * at.h * (at.h + one.h) / (one.h + two.h), by1 = u / one.h, by2 = u / two.h;
                my_nodes(t, [&](int lo, int hi) { for (int n = lo; n < hi; n++) x[n] += (one.x[n] - two.x[n]) * by1 - (two.x[n] - three.x[n]) * by2; });
            }
            team.wait(t);
            look_back(t);
        }
        team.wait(t);
        if (team.trace.on) team.trace.phase = 0;
        if (profile && t == 0) clock = seconds_now();
        while (true) {
            my_nodes(t, [&](int lo, int hi) { std::copy(&x[lo], &x[lo] + (hi - lo), &target[lo]); });
            if (t == team.size - 1) for (size_t s = 0; s < c.sources.size(); s++) target[U + 1 + s] = run.source_at(s, at.time);
            mine(t, [&](int p) { test(p); });
            team.alone(t, 0, [&] {
                long awake = 0;
                for (const Part& p : part) awake += p.awake;
                run.count.evaluations += awake;
                run.count.tests += D;
                // The last system, solved exactly, is this one's too when no device moves off its model: nothing is left to do.
                at.empty = certify && at.solved_exactly && awake == 0;
                if (at.empty) { run.count.notes["certified"]++; at.good = true; }
            });
            lap(0);
            if (at.empty) { my_nodes(t, [&](int lo, int hi) { std::copy(&x[lo], &x[lo] + (hi - lo), &previous[lo]); }); break; }
            evaluate(t);
            team.wait(t);
            lap(1);
            assemble(at.a, t);
            if (profile && !team.trace.on) team.wait(t);
            lap(2);
            if (t == 0) at.exact_ones = run.count.factors;
            solve_system(at.a, t);
            if (probe && t == 0) look();
            // The update, its largest part in ngspice's tolerances, and what the sources now deliver.
            mine(t, [&](int p) {
                double worst = 0;
                const auto update = [&](int lo, int hi, bool unknown) {
                    for (int n = lo; n < hi; n++) {
                        const double dx = unknown ? y[n] : target[n] - x[n];
                        next_x[n] = x[n] + dx;
                        const double over = std::fabs(dx) / (tolerance.rel * std::max(std::fabs(next_x[n]), std::fabs(x[n])) + tolerance.volt);
                        if (!(over <= worst)) worst = over;
                        previous[n] = x[n];                     // where the devices stood
                    }
                };
                linear.rows_of(p, [&](int lo, int hi) { update(lo, hi, true); });
                if (p == shares.units - 1) update(U, N, false);
                part[p].worst = worst;
                for (int o = low(p); o < high(p); o++) for (int s : summed[o].extras) summed[o].into[source_row[s - entries]] += A[s] * y[source_column[s - entries]];
            });
            team.alone(t, 0, [&] {
                at.solved_exactly = run.count.factors != at.exact_ones;
                at.iterations++;
                run.count.iterations++;
                run.count.rounds++;
                for (const Worker& w : workers) run.count.limited += w.limited.size();
                round++;
                double worst = 0;
                for (const Part& p : part) if (!(p.worst <= worst)) worst = p.worst;
                bool settled = true;
                for (size_t s = 0; s < c.sources.size(); s++) {
                    double all = history[U + 1 + s];
                    for (const Summed& p : summed) all += p.into[s];
                    if (!(std::fabs(all - source_current[s]) <= tolerance.rel * std::max(std::fabs(all), std::fabs(source_current[s])) + tolerance.current)) settled = false;
                    source_current[s] = all;
                }
                at.good = at.iterations >= 2 && !junction_somewhere() && worst <= 1 && settled && stand(x);
                std::swap(x, next_x);
                if (probe && looked) { std::fprintf(probe, " %.4g %d\n", worst, at.good); looked = false; }
            });
            lap(choice.held || choice.open ? 3 : 4);
            if (at.good || at.iterations > 100) break;
        }
        if (!at.good) {
            team.alone(t, 0, [&] {
                run.count.rejected++;
                run.count.not_converged++;
                run.clock = at.before;
                run.clock.next_step = at.h / 8;
                run.clock.order = 1;
                if (run.clock.next_step <= run.least_step) refuse("time step too small");
                previous = past[0].x;
            });
            return;
        }
        team.wait(t);
        if (team.trace.on) team.trace.phase = 5;
        if (profile && t == 0) clock = seconds_now();
        if (!publish) { my_nodes(t, [&](int lo, int hi) { std::copy(&previous[lo], &previous[lo] + (hi - lo), &x[lo]); }); team.wait(t); }     // ngspice keeps the point before the last update
        sum_charges(x, t);
        lap(5);
        bound(at.a, at.q1, at.i1, at.h, at.before.order, t);
        team.alone(t, 0, [&] {
            Bound limit;
            for (const Part& p : part) for (int l = 0; l < W; l++) { limit.first = std::min(limit.first, p.first[l]); limit.second = std::min(limit.second, p.second[l]); }
            limit.second = std::sqrt(limit.second);
            run.count.step_charges += c.sites();
            Clock after = at.before;
            at.kept = run.hooks.judge(run, after, at.step, limit);
            run.clock = after;
            round++;                                            // a new step starts from no limited point
            if (!at.kept) {
                run.count.rejected++;
                if (after.next_step <= run.least_step) refuse("time step too small");
                return;
            }
            std::rotate(past.begin(), past.begin() + 3, past.end());
            Past_& now = past[0];
            now.h = at.h;
            std::swap(now.Q, node_charge);
            std::swap(now.charge, charge);
            if (third > 0) { smooth = at.step.order == 1 ? 1 : smooth + 1; std::swap(still_before, still); std::swap(still, still_now); weigh_nets(); }
            std::swap(now.current, current);
            run.count.steps++;
            Point point;
            point.time = at.time; point.h = at.h; point.order = at.step.order;
            point.x.resize(N);
            for (int k = 0; k < N; k++) point.x[node_at[k]] = x[k];
            run.published.push_back(std::move(point));
            at.done = after.time >= run.end * (1 - 1e-12) || nearly_equal(after.time, run.end);
        });
        lap(6);
        my_nodes(t, [&](int lo, int hi) {
            Past_& now = past[0];
            if (at.kept) for (int n = lo; n < hi; n++) { now.x[n] = x[n]; now.I[n] = at.a * now.Q[n] + history[n]; previous[n] = x[n]; }
            else for (int n = lo; n < hi; n++) previous[n] = now.x[n];
        });
        team.wait(t);
    }
};

} // namespace

IDEA(program, "a-timed") {
    run.hooks.transient.replace(idea, [](Run& run) {
        static std::function<void(Run&)> kept;  // its formulas are ngspice's: the converged judge may follow it
        kept = std::move(run.hooks.transient.call);
        run.hooks.transient.call = nullptr;
        const double from = seconds_now();
        Program program(run);
        const double begun = seconds_now();
        program.go();
        auto& notes = run.count.notes;
        notes["loop_s"] = seconds_now() - begun;
        notes["setup_s"] = begun - from;
        if (program.third > 0 && program.profile) { notes["longest_by_two"] = program.by[0][0]; notes["longest_by_third"] = program.by[0][1]; notes["shorter_by_two"] = program.by[1][0]; notes["shorter_by_third"] = program.by[1][1]; }
        const Choice& choice = program.choice;
        notes["held"] = choice.open ? double(choice.by_held) / std::max(1l, choice.by_held + choice.by_exact) : choice.held;    // the share of the systems
        notes["exact_counted_us"] = choice.exact_us; notes["held_counted_us"] = choice.held_us;
        notes["exact_timed_us"] = choice.exact_timed_us;
        notes["exact_run_us"] = choice.exact_run_us;
        notes["lengths"] = choice.bands.size();
        if (program.exact) notes["exact " + program.exact->name] = program.exact->products;
        if (program.thin) { notes["exact thin"] = program.thin->products; notes["thin_terms"] = program.thin->terms; notes["thin_steps"] = program.thin->steps; }
        notes["held_factor_s"] = program.held_factor_s;
        notes["parts"] = program.parts.count;
        notes["top_rows"] = program.parts.node.back().to - program.parts.node.back().from;
        { size_t l = 0; for (const auto& p : program.linear.factor.piece) l += p.row.size(); notes["held_entries"] = l; }
        const char* inside[5] = {"in_start", "in_sweeps", "in_products", "in_orthogonal", "in_tests"};
        if (program.profile) { const double all = std::max(1., double(std::accumulate(program.linear.ticks, program.linear.ticks + 5, 0ull))); for (int k = 0; k < 5; k++) notes[inside[k]] = program.linear.ticks[k] / all; }
        const char* making[4] = {"making_matrix", "making_parts", "making_top", "making_rest"};
        if (program.profile) { const double all = std::max(1., double(std::accumulate(program.linear.making, program.linear.making + 4, 0ull))); for (int k = 0; k < 4; k++) notes[making[k]] = program.linear.making[k] / all; }
        if (program.linear.whole_factors) { notes["whole_factors"] = program.linear.whole_factors; notes["whole_solves"] = program.linear.whole_solves; notes["renewed"] = program.linear.renewed; notes["dropped"] = program.linear.dropped; notes["whole_gticks"] = 1e-9 * program.linear.whole_ticks; }
        if (program.linear.again) notes["f64_again"] = program.linear.again;
        if (program.team.trace.on) {
            const char* phase[8] = {"test", "evaluate", "assemble", "held", "exact", "publish", "bound", "step"};
            const auto from = std::chrono::steady_clock::now(); const unsigned long long ticks = __rdtsc();
            while (seconds_now() - std::chrono::duration<double>(from.time_since_epoch()).count() < .02) {}
            const double ms = 20. / (__rdtsc() - ticks);
            for (int k = 0; k < 8; k++) { const Trace::Phase& p = program.team.trace.phases[k]; const std::string n = std::string("trace_") + phase[k]; notes[n + "_parts"] = p.parts * ms; notes[n + "_path"] = p.path * ms; notes[n + "_alone"] = p.alone * ms; notes[n + "_meetings"] = p.meetings; }
        }
        const char* names[7] = {"test_s", "evaluate_s", "assemble_s", "held_s", "exact_s", "publish_s", "bound_s"};
        if (program.profile) for (int k = 0; k < 7; k++) notes[names[k]] = program.spent[k];
    });
}
