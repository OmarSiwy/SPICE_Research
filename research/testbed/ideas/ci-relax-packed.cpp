// idea: ci-relax-packed
// name: The relaxation of ci-relax-timed with its data packed by block
// changes: nothing in the method. A node's steps lie side by side, nodes and devices in block order; a device's model is what
//          its block reads (a driven gate one cache line, an own transistor three), every device's own cells and no sum over
//          devices (owner rule O-BA); the replay rule's learning works on four rows at once; the truncation bound is formed
//          again only for devices whose charges changed. Blocks of any size and meshes run, through a sparse factor
// class: no worse
// bench: tran
// hooks: transient
// term: time_1
// options: width=8, merge=8, rail=64, settle=0.01, still=0.001, enough=1: as in ci-relax. batch=8: blocks in flight.
//          mixed=1: two cards may share a vector. linear=0; 1: a block whose devices all keep their models at the voltages
//          just solved for is done: a second solve of the same linear equations moves nothing. Its line, before its first
//          run: dead under 10% fewer block solves on logic_1k, or if a case leaves its class. Dead: 5.8% (1.3 to 5.0% on small ones) threads=1. profile=0
// kill: the line of ci-relax-timed, 15x stock ngspice 45.2 with KLU on logic_10k, one core, same machine, same turn; this is
//       the one tuned version that is timed beside it. Or over the accuracy limit on any case of quiet, busy, gain, attack
// kill-if: max(accuracy("quiet"), accuracy("busy"), accuracy("gain"), accuracy("attack")) > 1
// record: first turn 1.07 s in the best repeat, ci-relax-timed 1.08, ngspice 11.09; repeats 26% apart. Short of 15x
//
// Models whose gate carries a direct current are refused: the packing leaves its row out.
#include "../engine/budget.hpp"
#include "flow.hpp"
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <thread>

extern "C" __attribute__((weak)) void evaluate_to(const double* card, int kind, size_t count, const double (*points)[4], double* const* out);   // model/lib.zig
extern "C" __attribute__((weak)) void evaluate_two(const double* a, const double* b, uint8_t who, size_t count, const double (*points)[4], double* const* out);

namespace {

using clock_type = std::chrono::steady_clock;
inline double now_us() { return std::chrono::duration<double, std::micro>(clock_type::now().time_since_epoch()).count(); }

template <class T> struct Aligned {
    T* p = nullptr;
    size_t n = 0;
    void make(size_t count) { n = count; p = (T*)std::aligned_alloc(64, (count * sizeof(T) + 63) / 64 * 64 + 64); std::memset((void*)p, 0, count * sizeof(T)); }
    ~Aligned() { std::free(p); }
    T& operator[](size_t i) { return p[i]; }
    const T& operator[](size_t i) const { return p[i]; }
};

// Currents and charges of drain, gate and bulk against the source, whose row and column are minus the sums. The first line is
// all a driven gate needs.
struct alignas(64) Model {
    double at[4], qg, cg[3];                                    // the gate's charge and its slopes to drain, gate, bulk
    double fd, gd[3], qd, cd[3];
    double fb, gb[3], qb, cb[3];
};
static_assert(sizeof(Model) == 192);
inline void pack(Model& m, const double* at, const double* v) { // v: f, g (row major), q, c, as the kernel writes them
    std::memcpy(m.at, at, 32);
    const double *g = v + 4, *q = v + 20, *cc = v + 24;
    m.fd = v[0]; m.fb = v[3]; m.qd = q[0]; m.qg = q[1]; m.qb = q[3];
    const int to[3] = {0, 1, 3};
    for (int k = 0; k < 3; k++) { m.gd[k] = g[to[k]]; m.gb[k] = g[12 + to[k]]; m.cd[k] = cc[to[k]]; m.cg[k] = cc[4 + to[k]]; m.cb[k] = cc[12 + to[k]]; }
}
typedef double Four __attribute__((vector_size(32)));
inline Four size4(Four v) { return v < 0 ? -v : v; }
inline Four most4(Four a, Four b) { return a > b ? a : b; }
// The slopes by column, each over the rows drain, gate, source, bulk.
struct Slopes {
    Four g[4], c[4];
    explicit Slopes(const Model& m) {
        for (int k = 0; k < 3; k++) {
            const int to = k == 2 ? 3 : k;
            g[to] = Four{m.gd[k], 0, -(m.gd[k] + m.gb[k]), m.gb[k]};
            c[to] = Four{m.cd[k], m.cg[k], -(m.cd[k] + m.cg[k] + m.cb[k]), m.cb[k]};
        }
        g[2] = -(g[0] + g[1] + g[3]);
        c[2] = -(c[0] + c[1] + c[3]);
    }
};
struct alignas(64) Learnt { Curve c; };                         // the 48 bytes a test reads are its fourth line
static_assert(offsetof(Curve, travelled) == 192);
struct Part { int device, node[4]; int8_t local[4]; uint8_t gate_only; int at; };   // a device seen from a block: its terminals' places there (small blocks), or -1; at: into `cells` (large ones)
struct Link { int a, b, pa, pb; double value; int at; };        // a resistor (siemens) or a capacitor seen from a block

const int most_unknowns = 8, most_slots = 16;                // the steps of a node: a ring of sixteen
const int places = 12;                                          // models a device may hold

struct Barrier {                                                // spinning; a team of one passes
    std::atomic<int> arrived{0}, turn{0};
    int team = 1;
    void wait() {
        if (team == 1) return;
        const int t = turn.load(std::memory_order_acquire);
        if (arrived.fetch_add(1, std::memory_order_acq_rel) + 1 == team) { arrived.store(0, std::memory_order_relaxed); turn.store(t + 1, std::memory_order_release); return; }
        while (turn.load(std::memory_order_acquire) == t) __builtin_ia32_pause();
    }
};

// The steps of a node side by side: its voltage, its charge and charge current, and the voltage its readers were last told.
struct alignas(64) Node { double x[most_slots], q[most_slots], i[most_slots], told[most_slots]; };

struct Packed {
    Run& run;
    const Circuit& c;
    const int N, D, width, batch, team;
    const double settle, still, enough, rel, volt;
    const bool profile, mixed, linear;
    const ReplayBudget rule;
    int B = 0, levels = 0;

    // Blocks, sorted by level; nodes and devices are renumbered in the blocks' order.
    Ints level_start, block_level, node_start, part_start, resistor_start, capacitor_start;    // a block's nodes are consecutive
    std::vector<Part> parts;
    std::vector<Link> resistors, capacitors;
    Ints reader_start, readers, node_out, node_in, device_out, sources;
    std::vector<uint8_t> card_of;
    std::vector<std::array<int, 4>> terminals;                  // by device
    std::vector<std::array<int, 3>> plates;                     // capacitors: two nodes and their place in the circuit

    // Blocks of over eight unknowns: the entries of their matrix, a factor, and for a mesh when it was made.
    struct Large { StaticLU lu; Rows rows; Ints cells; Vec factor, entry, charge_entry, y; double alpha = 0; bool mesh = false; };
    std::vector<std::unique_ptr<Large>> large;                  // by block

    Aligned<Node> V;
    Aligned<Model> pool;                                        // [device][place]
    Aligned<uint8_t> ref;                                       // [device][slot] -> place
    Aligned<Learnt> curve;
    std::vector<std::atomic<uint16_t>> touched;                 // by row of `charge`, a bit a slot: out of date there
    Aligned<Four> charge, current;                              // [row][slot]: a device's drain, gate, bulk; or four capacitors
    Aligned<double> least1, least2;                             // [slot][row]: the truncation of orders 1 and 2 (squared)
    size_t rows = 0;                                            // devices, then capacitors in fours
    std::vector<std::atomic<uint32_t>> now, later;              // by block: lanes to solve in this sweep, in the next
    struct Step_ { double time = 0, h = 0, alpha = 0, q1 = 0, i1 = 0, moved = 1e300, before_moved = 1e300; Clock before; Step step; Bound bound; int sweeps = 0; bool bounded = false; };
    Step_ steps[most_slots];
    int head = 0, lanes = 0;
    double low = 0, high = 0;

    struct Item { int block, lane, iteration; bool exact, renew; double last; double before[most_unknowns]; };
    struct Card_ { std::vector<std::array<double, 4>> points; std::vector<int> device; std::vector<Model*> target; std::vector<Model> old; };
    struct Worker {
        std::vector<Item> items;
        std::vector<Card_> card;
        std::vector<std::array<double, 40>> out;
        std::vector<double*> to;
        std::vector<Vec> before;                                // of large blocks in flight, by item place
        Vec f, q, dq;                                           // of a large block
        double moved[most_slots] = {};
        double least[most_slots][2];
        Counts ignored;
        long solves = 0, tests = 0, whole = 0, idle = 0, evaluations = 0, eights = 0, mesh_factors = 0, mesh_solves = 0;
        double t_gather = 0, t_evaluate = 0, t_solve = 0, t_bound = 0;
    };
    std::vector<Worker> workers;
    std::atomic<int> next_block{0};
    std::atomic<uint16_t> caps_touched{0};
    Barrier barrier;
    long sweeps = 0;
    double t_step = 0;

    int slot(int k) const { return (head + k + most_slots) & (most_slots - 1); }
    double tolerance(double a, double b) const { return rel * std::max(std::fabs(a), std::fabs(b)) + volt; }
    Model& model(int i, int s) { return pool[(size_t)i * places + ref[(size_t)i * most_slots + s]]; }

    explicit Packed(Run& r) : run(r), c(r.circuit), N(r.circuit.nodes), D(r.circuit.devices.size()), width(r.option("width", 8)), batch(r.option("batch", 8)),
        team(r.option("threads", 1)), settle(r.option("settle", .01)), still(r.option("still", .001)), enough(r.option("enough", 1)),
        rel(r.tolerance.rel), volt(r.tolerance.volt), profile(r.option("profile", 0)), mixed(r.option("mixed", 1)), linear(r.option("linear", 0)), rule([&] { ReplayBudget b = ReplayBudget::of(r); b.length = r.end; return b; }()) {
        if (width > places - 3) refuse("ci-relax-packed: width is at most 9");
        const Flow flow = signal_flow(c, r.option("merge", 8), r.option("rail", 64));
        B = flow.blocks.size();
        levels = flow.levels;
        Ints order(B);
        std::iota(order.begin(), order.end(), 0);
        std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return flow.blocks[a].level < flow.blocks[b].level; });
        node_in.assign(N, -1);
        for (int n = 0; n < N; n++) if (c.unknown_of[n] < 0) { node_in[n] = node_out.size(); node_out.push_back(n); }
        Ints device_in(D, -1);
        level_start.assign(levels + 1, 0);
        node_start = {(int)node_out.size()};
        for (int b = 0; b < B; b++) {
            const Block& block = flow.blocks[order[b]];
            block_level.push_back(block.level);
            level_start[block.level + 1] = b + 1;
            for (int n : block.nodes) { node_in[n] = node_out.size(); node_out.push_back(n); }
            node_start.push_back(node_out.size());
            for (int i : block.devices) {
                bool own = false;
                for (int t : {0, 2}) own = own || std::find(block.nodes.begin(), block.nodes.end(), c.devices[i].node[t]) != block.nodes.end();
                if (own && device_in[i] < 0) { device_in[i] = device_out.size(); device_out.push_back(i); }
            }
        }
        for (int i = 0; i < D; i++) if (device_in[i] < 0) { device_in[i] = device_out.size(); device_out.push_back(i); }
        for (int l = 0; l < levels; l++) level_start[l + 1] = std::max(level_start[l + 1], level_start[l]);
        for (int i : device_out) { const Device& d = c.devices[i]; card_of.push_back(d.card); terminals.push_back({node_in[d.node[0]], node_in[d.node[1]], node_in[d.node[2]], node_in[d.node[3]]}); }
        for (size_t j = 0; j < c.capacitors.size(); j++) plates.push_back({node_in[c.capacitors[j].a], node_in[c.capacitors[j].b], (int)j});
        for (const Source& s : c.sources) sources.push_back(node_in[s.node]);

        part_start = resistor_start = capacitor_start = {0};
        large.resize(B);
        for (int b = 0; b < B; b++) {
            const Block& block = flow.blocks[order[b]];
            const int first = node_start[b], n = node_start[b + 1] - first;
            const auto place = [&](int node) { return node >= first && node < first + n ? node - first : -1; };
            Large* big = nullptr;
            if (n > most_unknowns || block.mesh) { large[b] = std::make_unique<Large>(); big = large[b].get(); big->mesh = block.mesh; build(*big, block, first, n); }
            const auto cell = [&](int row, int col) {
                if (row < 0 || col < 0) return -1;
                const auto from = big->rows.column.begin() + big->rows.start[row], to = big->rows.column.begin() + big->rows.start[row + 1];
                return int(std::lower_bound(from, to, col) - big->rows.column.begin());
            };
            for (int i : block.devices) {
                Part p{device_in[i], {}, {}, 0, 0};
                int local[4];
                for (int t = 0; t < 4; t++) { p.node[t] = node_in[c.devices[i].node[t]]; local[t] = place(p.node[t]); p.local[t] = big ? 0 : local[t]; }
                p.gate_only = local[1] >= 0 && local[0] < 0 && local[2] < 0 && local[3] < 0;
                if (big) {
                    p.at = big->cells.size();
                    for (int t = 0; t < 4; t++) big->cells.push_back(local[t]);
                    for (int q = 0; q < 4; q++) for (int t = 0; t < 4; t++) big->cells.push_back(cell(local[q], local[t]));
                }
                parts.push_back(p);
            }
            const auto link = [&](const TwoTerminal& e, double value) {
                Link l{node_in[e.a], node_in[e.b], place(node_in[e.a]), place(node_in[e.b]), value, 0};
                if (big) { l.at = big->cells.size(); for (int q : {l.pa, l.pb}) for (int t : {l.pa, l.pb}) big->cells.push_back(cell(q, t)); }
                return l;
            };
            for (int i : block.resistors) resistors.push_back(link(c.resistors[i], 1 / c.resistors[i].value));
            for (int i : block.capacitors) capacitors.push_back(link(c.capacitors[i], c.capacitors[i].value));
            part_start.push_back(parts.size());
            resistor_start.push_back(resistors.size());
            capacitor_start.push_back(capacitors.size());
        }
        std::vector<Ints> reads(N);
        for (int b = 0; b < B; b++) for (int n : flow.blocks[order[b]].reads) reads[node_in[n]].push_back(b);
        reader_start = {0};
        for (int n = 0; n < N; n++) { readers.insert(readers.end(), reads[n].begin(), reads[n].end()); reader_start.push_back(readers.size()); }

        rows = D + (plates.size() + 3) / 4;                     // the fourth lane of a device's row stays zero
        V.make(N); pool.make((size_t)D * places); ref.make((size_t)D * most_slots); curve.make(D);
        for (int i = 0; i < D; i++) curve[i].c = Curve();
        charge.make(rows * most_slots); current.make(rows * most_slots); least1.make(rows * most_slots); least2.make(rows * most_slots);
        touched = std::vector<std::atomic<uint16_t>>(rows);
        now = std::vector<std::atomic<uint32_t>>(B);
        later = std::vector<std::atomic<uint32_t>>(B);
        for (const Source& s : c.sources) { low = std::min(low, s.is_dc ? s.value : std::min(s.low, s.high)); high = std::max(high, s.is_dc ? s.value : std::max(s.low, s.high)); }

        const Point& start = run.history.front();               // the accepted points before the first step: the start, again and again
        for (int n = 0; n < N; n++) for (int s = 0; s < most_slots; s++) { V[n].x[s] = start.x[node_out[n]]; V[n].q[s] = start.Q[node_out[n]]; }
        for (int i = 0; i < D; i++) {
            const Linear& m = start.device[device_out[i]].model;
            if (m.f[1] != 0 || m.g[4] != 0 || m.g[5] != 0 || m.g[7] != 0) refuse("ci-relax-packed: a gate carries a direct current");
            pack(pool[(size_t)i * places], m.at, m.f);
        }
        for (size_t j = 0; j < rows; j++) { fill_charge(j, 0); for (int s = 1; s < most_slots; s++) charge[j * most_slots + s] = charge[j * most_slots]; }
        for (int s = 0; s < most_slots; s++) steps[s].h = start.h;
        workers.resize(team);
        for (Worker& w : workers) { w.card.resize(c.cards.size()); w.items.reserve(batch); }
        barrier.team = team;
    }

    void build(Large& g, const Block& block, int first, int n) {
        std::vector<Ints> cells(n);
        for (int j = 0; j < n; j++) cells[j].push_back(j);
        const auto couple = [&](int a, int b) { const int p = node_in[a] - first, q = node_in[b] - first; if (p >= 0 && p < n && q >= 0 && q < n) cells[p].push_back(q); };
        for (int i : block.devices) for (int a : c.devices[i].node) for (int b : c.devices[i].node) couple(a, b);
        for (int i : block.resistors) { couple(c.resistors[i].a, c.resistors[i].b); couple(c.resistors[i].b, c.resistors[i].a); }
        for (int i : block.capacitors) { couple(c.capacitors[i].a, c.capacitors[i].b); couple(c.capacitors[i].b, c.capacitors[i].a); }
        g.rows.n = n;
        g.rows.start = {0};
        for (Ints& r : cells) {
            std::sort(r.begin(), r.end());
            r.erase(std::unique(r.begin(), r.end()), r.end());
            g.rows.column.insert(g.rows.column.end(), r.begin(), r.end());
            g.rows.start.push_back(g.rows.column.size());
        }
        Counts ignored;
        g.lu.analyse(g.rows, ignored);
    }

    // ---- the time grid ----

    // What the sweeps to come would still change (ci-relax, `rate`).
    static double left(const Step_& s) {
        const double r = std::min(std::max(s.before_moved > 0 ? s.moved / s.before_moved : 1, .5), 1.);
        return s.moved == 0 ? 0 : r >= 1 ? 1e300 : s.moved * r / (1 - r);
    }
    // The engine moves ngspice's corner table on only at accepted points, and knows them by an empty run.window. The lanes
    // here are not kept there, so one stands in for them: without it a look ahead hides the corner a step really starts from.
    Step ask(Clock& clock) {
        if (lanes == 0) run.window.clear();
        else if (run.window.empty()) run.window.emplace_back();
        return run.hooks.propose(run, clock);
    }
    void set_time(int k, const Clock& at) {
        Step_& s = steps[slot(k)];
        s.before = at;
        s.step = ask(s.before);
        s.h = s.step.h;
        s.time = s.before.time + s.h;
        const bool second = s.step.order == 2;
        s.alpha = (second ? 2 : 1) / s.h;
        s.q1 = -s.alpha;
        s.i1 = second ? -1 : 0;
        s.bounded = false;
        for (size_t j = 0; j < sources.size(); j++) V[sources[j]].x[slot(k)] = run.source_at(j, s.time);
    }
    Clock behind(int k) {
        const Step_& s = steps[slot(k)];
        Clock clock = s.before;
        Bound bound{1e300, std::max(steps[slot(-1)].bound.second, s.h)};
        if (s.bounded) bound = s.bound;
        bound.first = std::max(bound.first, .91 * s.h);
        bound.second = std::max(bound.second, .91 * s.h);
        run.hooks.judge(run, clock, s.step, bound);
        return clock;
    }
    bool over(double at) const { return at >= run.end * (1 - 1e-12) || nearly_equal(at, run.end); }
    void all_dirty(int k) {
        const uint16_t bit = 1u << slot(k);
        for (auto& mark : touched) mark.store(mark.load(std::memory_order_relaxed) | bit, std::memory_order_relaxed);
        for (auto& mask : now) mask.store(mask.load(std::memory_order_relaxed) | 1u << k, std::memory_order_relaxed);
    }
    void fill() {
        while (lanes < width && !over(lanes ? steps[slot(lanes - 1)].time : run.clock.time)) {
            const Clock at = lanes ? behind(lanes - 1) : run.clock;
            const int s = slot(lanes), p = slot(lanes - 1);
            for (int n = 0; n < N; n++) V[n].x[s] = V[n].x[p];
            for (int i = 0; i < D; i++) ref[(size_t)i * most_slots + s] = ref[(size_t)i * most_slots + p];
            steps[s] = {};
            set_time(lanes, at);
            for (int n = 0; n < N; n++) V[n].told[s] = V[n].x[s];
            all_dirty(lanes);
            lanes++;
        }
    }
    void move(int from, Clock at) {
        std::vector<double> time;
        Ints was_slot;
        for (int k = -1; k < lanes; k++) { time.push_back(k < 0 ? run.clock.time : steps[slot(k)].time); was_slot.push_back(slot(k)); }
        if (from > 0) time[0] = steps[slot(0)].before.time;
        std::vector<std::array<double, most_slots>> old(N);
        for (int n = 0; n < N; n++) std::copy(V[n].x, V[n].x + most_slots, old[n].begin());
        for (int k = from; k < lanes; k++) {
            if (k > from) at = behind(k - 1);
            if (over(at.time)) { lanes = k; break; }
            Step_& s = steps[slot(k)];
            const double was = s.time, h = s.h;
            const int order = s.step.order;
            set_time(k, at);
            if (std::fabs(s.time - was) <= 1e-9 * h && std::fabs(s.h - h) <= 1e-9 * h && order == s.step.order) continue;
            size_t j = 1;
            while (j + 1 < time.size() && time[j] < s.time) j++;
            const double u = std::min((s.time - time[j - 1]) / (time[j] - time[j - 1]), 1.);
            const int a = was_slot[j - 1], z = was_slot[j], to = slot(k);
            for (int n = node_start[0]; n < N; n++) V[n].x[to] = old[n][a] + u * (old[n][z] - old[n][a]);
            for (int n = 0; n < N; n++) V[n].told[to] = V[n].x[to];
            all_dirty(k);
            s.moved = s.before_moved = 1e300;
            run.count.notes["moved"]++;
        }
        const uint32_t live = (1u << lanes) - 1;
        for (auto& mask : now) mask.store(mask.load(std::memory_order_relaxed) & live, std::memory_order_relaxed);
    }
    bool stands(int k, Clock clock) {
        if (over(clock.time)) return false;
        const Step_& next = steps[slot(k)];
        const Step step = ask(clock);
        return std::fabs(step.h - next.h) <= 1e-6 * step.h && step.order == next.step.order && std::fabs(clock.time - next.before.time) <= 1e-6 * step.h;
    }
    void retire(int count) {
        for (int k = 0; k < count; k++) {
            const Step_& s = steps[slot(k)];
            Point kept;
            kept.time = s.time; kept.h = s.h; kept.order = s.step.order;
            kept.x.resize(N);
            for (int n = 0; n < N; n++) kept.x[node_out[n]] = V[n].x[slot(k)];
            run.published.push_back(std::move(kept));
            run.count.steps++;
        }
        if (!count) return;
        head = slot(count);
        lanes -= count;
        for (auto& mask : now) mask.store(mask.load(std::memory_order_relaxed) >> count, std::memory_order_relaxed);
    }
    void advance() {
        int done = 0;
        while (done < lanes) {
            Step_& s = steps[slot(done)];
            if (!(left(s) <= settle || s.moved <= .1 * settle)) break;
            Clock clock = s.before;
            const bool good = run.hooks.judge(run, clock, s.step, s.bound);
            run.clock = clock;
            if (!good) {
                run.count.rejected++;
                if (clock.next_step <= run.least_step) refuse("time step too small");
                retire(done);
                move(0, run.clock);
                return;
            }
            done++;
            if (done < lanes) {
                if (!stands(done, clock)) { retire(done); move(0, run.clock); return; }
                ask(clock);
                steps[slot(done)].before = clock;
            }
        }
        retire(done);
        for (int k = 0; k + 1 < lanes; k++) {
            const Step_& s = steps[slot(k)];
            if (!(s.moved <= 30)) return;
            Clock clock = s.before;
            if (!run.hooks.judge(run, clock, s.step, s.bound)) { move(k, clock); return; }
            if (!stands(k + 1, clock)) { move(k + 1, clock); return; }
        }
    }

    // ---- one level of one sweep, by one worker ----

    // Where a new model of device i for slot s may go: over its own if no other step in use has that, else in a free place.
    Model* place(int i, int s) {
        uint8_t* r = ref.p + (size_t)i * most_slots;
        uint32_t used = 0;
        for (int k = -1; k < lanes; k++) { const int t = slot(k); used |= (t != s) * (1u << r[t]); }
        if (used >> r[s] & 1) r[s] = __builtin_ctz(~used);
        return &pool[(size_t)i * places + r[s]];
    }
    double& before(Worker& w, Item& item, size_t at, int j) { return large[item.block] ? w.before[at][j] : item.before[j]; }

    void begin(Worker& w, Item& item, size_t at, int b, int k) {
        item = {b, k, 0, true, false, 1e300, {}};
        const int s = slot(k), p = slot(k - 1), pp = slot(k - 2), first = node_start[b], n = node_start[b + 1] - first;
        if (large[b]) { if (w.before.size() <= at) w.before.resize(at + 1); w.before[at].resize(n); }
        const bool fresh = steps[s].sweeps == 0;                // new here: along its own last move
        const double slope = steps[s].h / steps[p].h;
        for (int j = 0; j < n; j++) {
            Node& v = V[first + j];
            before(w, item, at, j) = v.x[s];
            if (fresh) v.x[s] = std::min(std::max(v.x[p] + slope * (v.x[p] - v.x[pp]), std::min(low - .5, v.x[p])), std::max(high + .5, v.x[p]));
        }
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            const char* m = (const char*)&model(parts[e].device, s);
            __builtin_prefetch(m);
            if (!parts[e].gate_only) { __builtin_prefetch(m + 64); __builtin_prefetch(m + 128); }
            __builtin_prefetch((const char*)&curve[parts[e].device] + 192);
        }
    }

    bool all_replay(int b, int s) {
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            const Part& part = parts[e];
            const double p[4] = {V[part.node[0]].x[s], V[part.node[1]].x[s], V[part.node[2]].x[s], V[part.node[3]].x[s]};
            if (!rule.replays(curve[part.device].c, p, model(part.device, s).at)) return false;
        }
        return true;
    }

    void gather(Worker& w, const Item& item) {
        const int s = slot(item.lane);
        const auto held = [&] { size_t sum = 0; for (const Card_& of : w.card) sum += of.points.size(); return sum; };
        const size_t had = profile ? held() : 0;
        w.tests += part_start[item.block + 1] - part_start[item.block];
        struct Whole { Worker& w; size_t had; const decltype(held)& now; bool on; ~Whole() { if (on) w.whole += now() == had; } } whole{w, had, held, profile};
        for (int e = part_start[item.block]; e < part_start[item.block + 1]; e++) {
            const Part& part = parts[e];
            const Model& m = model(part.device, s);
            const double p[4] = {V[part.node[0]].x[s], V[part.node[1]].x[s], V[part.node[2]].x[s], V[part.node[3]].x[s]};
            if (rule.replays(curve[part.device].c, p, m.at)) continue;
            Card_& to = w.card[card_of[part.device]];
            to.points.push_back({p[0], p[1], p[2], p[3]});
            to.device.push_back(part.device);
            to.old.push_back(m);
            to.target.push_back(place(part.device, s));
        }
    }

    // ReplayBudget::learn on four rows at once.
    void learn(Curve& u, const Model& now, const Model& before) const {
        const double d[3] = {(now.at[0] - now.at[2]) - (before.at[0] - before.at[2]), (now.at[1] - now.at[2]) - (before.at[1] - before.at[2]), (now.at[3] - now.at[2]) - (before.at[3] - before.at[2])};
        const double most = std::max({std::fabs(d[0]), std::fabs(d[1]), std::fabs(d[2])});
        const Slopes a(now), z(before);
        for (double& t : u.travelled) t += most;
        if (most >= 1e-6 && most <= 10 * rule.cap) {
            Four g = {}, q = {}, g_all = {}, q_all = {};
            for (int l = 0; l < 4; l++) { g += size4(a.g[l] - z.g[l]); q += size4(a.c[l] - z.c[l]); g_all += size4(a.g[l]); q_all += size4(a.c[l]); }
            const Four of_current = .5 * most4(g / most, g_all / rule.scale), of_charge = .5 * most4(q / most, q_all / rule.scale);
            for (int k = 0; k < 3; k++) {
                if (std::fabs(d[k]) < .25 * most) continue;
                u.travelled[k] = 0;
                std::memcpy(u.current[k], &of_current, 32);
                std::memcpy(u.charge[k], &of_charge, 32);
            }
        }
        const Four at = {now.at[0], now.at[1], now.at[2], now.at[3]}, volts = rule.theta * (rel * size4(at) + volt);
        const Four own_g = size4(Four{a.g[0][0], a.g[1][1], a.g[2][2], a.g[3][3]}), own_c = size4(Four{a.c[0][0], a.c[1][1], a.c[2][2], a.c[3][3]});
        const Four by_current = rule.safety / (volts * (own_g + own_c / rule.length) + 1e-300), by_charge = rule.safety / (volts * own_c + 1e-300);
        for (int k = 0; k < 3; k++) {
            Four i, q;
            std::memcpy(&i, u.current[k], 32);
            std::memcpy(&q, u.charge[k], 32);
            const Four over = most4(i * by_current, q * by_charge);
            u.weight[k] = std::max(std::max(over[0], over[1]), std::max(over[2], over[3]));
        }
    }

    void evaluate(Worker& w) {
        const auto keep = [&](Card_& of, size_t j, const double* out) { pack(*of.target[j], of.points[j].data(), out); learn(curve[of.device[j]].c, *of.target[j], of.old[j]); };
        // Full vectors of one card, then what is left of two cards in one.
        struct { size_t card, from, count; } rest[8];
        int left = 0;
        const auto rest_of = [&] {                              // the fullest first, each with the most that still fits
            while (left > 0) {
                int a = 0, b = -1;
                for (int j = 1; j < left; j++) if (rest[j].count > rest[a].count) a = j;
                if (c.cards[rest[a].card].kernel == 1) for (int j = 0; j < left; j++) if (j != a && c.cards[rest[j].card].kernel == 1 && rest[a].count + rest[j].count <= 8 && (b < 0 || rest[j].count > rest[b].count)) b = j;
                Card_& of = w.card[rest[a].card];
                double out[8][40], *to[8];
                for (int j = 0; j < 8; j++) to[j] = out[j];
                const size_t na = rest[a].count, nb = b < 0 ? 0 : rest[b].count;
                const Card& first = c.cards[rest[a].card];
                if (b < 0) evaluate_to(first.words, first.kernel, na, (const double(*)[4])of.points[rest[a].from].data(), to);
                else {
                    std::array<double, 4> points[8];
                    std::copy_n(&of.points[rest[a].from], na, points);
                    std::copy_n(&w.card[rest[b].card].points[rest[b].from], nb, points + na);
                    evaluate_two(first.words, c.cards[rest[b].card].words, uint8_t(0xff << na), na + nb, (const double(*)[4])points, to);
                    for (size_t j = 0; j < nb; j++) keep(w.card[rest[b].card], rest[b].from + j, out[na + j]);
                }
                for (size_t j = 0; j < na; j++) keep(of, rest[a].from + j, out[j]);
                w.eights++;
                const int high = std::max(a, b), low_ = std::min(a, b);
                rest[high] = rest[--left];
                if (low_ >= 0) rest[low_] = rest[--left];
            }
        };
        for (size_t k = 0; k < w.card.size(); k++) {
            Card_& of = w.card[k];
            const size_t count = of.points.size(), full = mixed ? count / 8 * 8 : count;
            if (full) {
                if (w.out.size() < full) { w.out.resize(full); w.to.resize(full); for (size_t j = 0; j < full; j++) w.to[j] = w.out[j].data(); }
                evaluate_to(c.cards[k].words, c.cards[k].kernel, full, (const double(*)[4])of.points.data(), w.to.data());
                for (size_t j = 0; j < full; j++) keep(of, j, w.out[j].data());
                w.eights += (full + 7) / 8;
            }
            if (count > full) { rest[left++] = {k, full, count - full}; if (left == 8) rest_of(); }
            w.evaluations += count;
        }
        rest_of();
        for (Card_& of : w.card) { of.points.clear(); of.device.clear(); of.target.clear(); of.old.clear(); }
    }

    // Currents, charges and slopes of one part, given to `row(terminal, current, charge)` and `cell(row, column, g, c)`.
    template <class Row, class Cell> void stamp(const Part& part, int s, const int* local, Row&& row, Cell&& cell) {
        const Model& m = model(part.device, s);
        const double x[4] = {V[part.node[0]].x[s], V[part.node[1]].x[s], V[part.node[2]].x[s], V[part.node[3]].x[s]};
        const double vs = x[2] - m.at[2], dd = x[0] - m.at[0] - vs, dg = x[1] - m.at[1] - vs, db = x[3] - m.at[3] - vs;
        const double qg = m.qg + m.cg[0] * dd + m.cg[1] * dg + m.cg[2] * db;
        if (part.gate_only) { row(1, 0., qg); cell(1, 1, 0., m.cg[1]); return; }
        const double fd = m.fd + m.gd[0] * dd + m.gd[1] * dg + m.gd[2] * db, qd = m.qd + m.cd[0] * dd + m.cd[1] * dg + m.cd[2] * db;
        const double fb = m.fb + m.gb[0] * dd + m.gb[1] * dg + m.gb[2] * db, qb = m.qb + m.cb[0] * dd + m.cb[1] * dg + m.cb[2] * db;
        const double none[3] = {0, 0, 0};
        const auto line = [&](int r, double f, double q, const double* g, const double* cc) {
            if (local[r] < 0) return;
            row(r, f, q);
            if (local[0] >= 0) cell(r, 0, g[0], cc[0]);
            if (local[1] >= 0) cell(r, 1, g[1], cc[1]);
            if (local[3] >= 0) cell(r, 3, g[2], cc[2]);
            if (local[2] >= 0) cell(r, 2, -(g[0] + g[1] + g[2]), -(cc[0] + cc[1] + cc[2]));
        };
        line(0, fd, qd, m.gd, m.cd);
        line(1, 0, qg, none, m.cg);
        line(3, fb, qb, m.gb, m.cb);
        if (local[2] >= 0) {
            const double g[3] = {-(m.gd[0] + m.gb[0]), -(m.gd[1] + m.gb[1]), -(m.gd[2] + m.gb[2])};
            const double cc[3] = {-(m.cd[0] + m.cg[0] + m.cb[0]), -(m.cd[1] + m.cg[1] + m.cb[1]), -(m.cd[2] + m.cg[2] + m.cb[2])};
            line(2, -(fd + fb), -(qd + qg + qb), g, cc);
        }
    }

    // One Newton iteration of an item. True when it is done, its node charges and marks written.
    bool iterate(Worker& w, Item& item, size_t at) {
        const int b = item.block, k = item.lane, s = slot(k), p = slot(k - 1), first = node_start[b], n = node_start[b + 1] - first;
        const Step_& step = steps[s];
        const double alpha = step.alpha;
        Large* big = large[b].get();
        double f_[most_unknowns], q_[most_unknowns], y_[most_unknowns], G[most_unknowns * most_unknowns], C[most_unknowns * most_unknowns];
        double *f = f_, *q = q_, *y = y_;
        if (big) {
            w.f.assign(n, 0); w.q.assign(n, 0); big->y.resize(n);
            f = w.f.data(); q = w.q.data(); y = big->y.data();
            big->entry.assign(big->rows.column.size(), 0); big->charge_entry.assign(big->rows.column.size(), 0);
        } else { std::fill(f, f + n, 0); std::fill(q, q + n, 0); std::fill(G, G + n * n, 0); std::fill(C, C + n * n, 0); }
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            const Part& part = parts[e];
            if (big) {
                const int *local = &big->cells[part.at], *cells = local + 4;
                stamp(part, s, local, [&](int r, double i, double u) { f[local[r]] += i; q[local[r]] += u; }, [&](int r, int t, double g, double cc) { big->entry[cells[4 * r + t]] += g; big->charge_entry[cells[4 * r + t]] += cc; });
            } else {
                const int local[4] = {part.local[0], part.local[1], part.local[2], part.local[3]};
                stamp(part, s, local, [&](int r, double i, double u) { f[local[r]] += i; q[local[r]] += u; }, [&](int r, int t, double g, double cc) { G[local[r] * n + local[t]] += g; C[local[r] * n + local[t]] += cc; });
            }
        }
        const auto two = [&](const Link& e, double* value, double* slope) {
            const double u = e.value * (V[e.a].x[s] - V[e.b].x[s]);
            if (e.pa >= 0) value[e.pa] += u;
            if (e.pb >= 0) value[e.pb] -= u;
            if (big) {
                const int* cells = &big->cells[e.at];
                const double sign[4] = {e.value, -e.value, -e.value, e.value};
                for (int t = 0; t < 4; t++) if (cells[t] >= 0) slope[cells[t]] += sign[t];
                return;
            }
            if (e.pa >= 0) { slope[e.pa * n + e.pa] += e.value; if (e.pb >= 0) slope[e.pa * n + e.pb] -= e.value; }
            if (e.pb >= 0) { slope[e.pb * n + e.pb] += e.value; if (e.pa >= 0) slope[e.pb * n + e.pa] -= e.value; }
        };
        double *slope_i = big ? big->entry.data() : G, *slope_q = big ? big->charge_entry.data() : C;
        for (int e = resistor_start[b]; e < resistor_start[b + 1]; e++) two(resistors[e], f, slope_i);
        for (int e = capacitor_start[b]; e < capacitor_start[b + 1]; e++) two(capacitors[e], q, slope_q);
        for (int j = 0; j < n; j++) y[j] = -(f[j] + alpha * q[j] + step.q1 * V[first + j].q[p] + step.i1 * V[first + j].i[p]);
        item.exact = true;
        if (big) {
            for (size_t e = 0; e < big->entry.size(); e++) big->entry[e] += alpha * big->charge_entry[e];
            item.exact = !big->mesh || item.renew || big->factor.empty() || std::fabs(alpha / big->alpha - 1) > .3;
            if (item.exact) { big->lu.factor(big->entry, big->factor, w.ignored); big->alpha = alpha; }
            w.mesh_factors += big->mesh && item.exact;
            w.mesh_solves += big->mesh;
            big->lu.solve(big->entry, big->factor, big->y, w.ignored);
            y = big->y.data();
        } else solve_small(n, G, C, alpha, y);
        double worst = 0;
        bool clamped = false;
        for (int j = 0; j < n; j++) {
            double& x = V[first + j].x[s];
            if (!(std::fabs(y[j]) < 1e3)) refuse("a block left the numbers");
            worst = std::max(worst, std::fabs(y[j]) / tolerance(x + y[j], x));
            clamped = clamped || std::fabs(y[j]) > .3;
            y[j] = std::min(std::max(y[j], -.3), .3);
            x += y[j];
        }
        w.solves++;
        item.iteration++;
        bool good = worst <= enough && (item.exact || worst <= .05 * enough || (item.iteration > 1 && worst <= .5 * item.last));
        // Every device keeps its model at the new voltages: the equations just solved exactly are the next ones too.
        if (!good && linear && item.exact && !clamped && (!big || !big->mesh) && all_replay(b, s)) { good = true; w.idle++; }
        item.renew = !item.exact && item.iteration > 1 && worst > .5 * item.last;
        item.last = worst;
        if (!good && item.iteration < 60) return false;

        // Done: charges along the same models, who has to hear of it, and the block's own next step.
        const uint16_t bit = 1u << s;
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            auto& mark = touched[parts[e].device];
            if (!(mark.load(std::memory_order_relaxed) & bit)) mark.fetch_or(bit, std::memory_order_relaxed);
        }
        if (capacitor_start[b] != capacitor_start[b + 1]) caps_touched.fetch_or(bit, std::memory_order_relaxed);
        if (big) {
            for (int r = 0; r < n; r++) for (int e = big->rows.start[r]; e < big->rows.start[r + 1]; e++) q[r] += big->charge_entry[e] * y[big->rows.column[e]];
        } else for (int j = 0; j < n; j++) for (int t = 0; t < n; t++) q[j] += C[j * n + t] * y[t];
        double change = good ? 0 : 1e300;                       // not solved: the step may not pass
        for (int j = 0; j < n; j++) {
            Node& v = V[first + j];
            v.q[s] = q[j];
            v.i[s] = alpha * q[j] + step.q1 * v.q[p] + step.i1 * v.i[p];
            const double was = before(w, item, at, j);
            change = std::max(change, std::fabs(v.x[s] - was) / tolerance(v.x[s], was));
            if (std::fabs(v.x[s] - v.told[s]) <= still * tolerance(v.told[s], v.told[s])) continue;
            v.told[s] = v.x[s];
            for (int e = reader_start[first + j]; e < reader_start[first + j + 1]; e++) {
                const int to = readers[e];
                (block_level[to] > block_level[b] ? now[to] : later[to]).fetch_or(1u << k, std::memory_order_relaxed);
            }
        }
        w.moved[k] = std::max(w.moved[k], change);
        if ((change > still || step.sweeps == 0) && k + 1 < lanes) now[b].fetch_or(1u << (k + 1), std::memory_order_relaxed);
        return true;
    }

    static void solve_small(int n, const double* G, const double* C, double alpha, double* y) {
        double A[most_unknowns * most_unknowns];
        for (int j = 0; j < n * n; j++) A[j] = G[j] + alpha * C[j];
        if (n == 1) { y[0] /= A[0]; return; }
        if (n == 2) {
            const double det = 1 / (A[0] * A[3] - A[1] * A[2]), u = (A[3] * y[0] - A[1] * y[1]) * det;
            y[1] = (A[0] * y[1] - A[2] * y[0]) * det;
            y[0] = u;
            return;
        }
        for (int i = 0; i < n; i++) {
            int pivot = i;
            for (int r = i + 1; r < n; r++) if (std::fabs(A[r * n + i]) > std::fabs(A[pivot * n + i])) pivot = r;
            if (pivot != i) { for (int j = i; j < n; j++) std::swap(A[i * n + j], A[pivot * n + j]); std::swap(y[i], y[pivot]); }
            const double by = 1 / A[i * n + i];
            for (int r = i + 1; r < n; r++) { const double l = A[r * n + i] * by; for (int j = i + 1; j < n; j++) A[r * n + j] -= l * A[i * n + j]; y[r] -= l * y[i]; }
        }
        for (int i = n - 1; i >= 0; i--) { for (int j = i + 1; j < n; j++) y[i] -= A[i * n + j] * y[j]; y[i] /= A[i * n + i]; }
    }

    void level(Worker& w, int l) {
        const int to = level_start[l + 1], grain = 8;
        int here = team == 1 ? level_start[l] : 0, until = team == 1 ? to : 0;
        const auto take = [&](int& b, int& k) {                 // the next block of the level with something to do
            for (;;) {
                if (here >= until) {
                    if (team == 1) return false;
                    here = next_block.fetch_add(grain, std::memory_order_relaxed);
                    if (here >= to) { until = here; return false; }
                    until = std::min(here + grain, to);
                }
                b = here++;
                const uint32_t mask = now[b].load(std::memory_order_relaxed);
                if (!mask) continue;
                k = __builtin_ctz(mask);
                now[b].store(mask & (mask - 1), std::memory_order_relaxed);
                return true;
            }
        };
        w.items.clear();
        int b, k;
        while ((int)w.items.size() < batch && take(b, k)) { w.items.emplace_back(); begin(w, w.items.back(), w.items.size() - 1, b, k); }
        double t0 = profile ? now_us() : 0, t1 = 0;
        const auto lap = [&](double& sum) { if (profile) { t1 = now_us(); sum += t1 - t0; t0 = t1; } };
        while (!w.items.empty()) {
            for (const Item& item : w.items) gather(w, item);
            lap(w.t_gather);
            evaluate(w);
            lap(w.t_evaluate);
            for (size_t j = 0; j < w.items.size();) {
                Item& item = w.items[j];
                if (!iterate(w, item, j)) { j++; continue; }
                const uint32_t mask = now[item.block].load(std::memory_order_relaxed);
                if (mask) { b = item.block; k = __builtin_ctz(mask); now[b].store(mask & (mask - 1), std::memory_order_relaxed); begin(w, item, j, b, k); j++; }
                else if (take(b, k)) { begin(w, item, j, b, k); j++; }
                else {
                    const size_t last = w.items.size() - 1;
                    if (j != last) { item = w.items[last]; if (large[item.block]) { if (w.before.size() <= j) w.before.resize(j + 1); w.before[j] = w.before[last]; } }
                    w.items.pop_back();
                }
            }
            lap(w.t_solve);
        }
    }

    // ---- the bound on the next step ----

    void fill_charge(size_t j, int s) {
        Four& q = charge[j * most_slots + s];
        if (j < (size_t)D) {
            const Model& m = model(j, s);
            const auto& t = terminals[j];
            const double vs = V[t[2]].x[s] - m.at[2], dd = V[t[0]].x[s] - m.at[0] - vs, dg = V[t[1]].x[s] - m.at[1] - vs, db = V[t[3]].x[s] - m.at[3] - vs;
            q = Four{m.qd + m.cd[0] * dd + m.cd[1] * dg + m.cd[2] * db, m.qg + m.cg[0] * dd + m.cg[1] * dg + m.cg[2] * db, m.qb + m.cb[0] * dd + m.cb[1] * dg + m.cb[2] * db, 0};
            return;
        }
        q = Four{};
        for (size_t e = 0; e < 4; e++) {
            const size_t at = 4 * (j - D) + e;
            if (at < plates.size()) q[e] = c.capacitors[plates[at][2]].value * (V[plates[at][0]].x[s] - V[plates[at][1]].x[s]);
        }
    }
    // The rows of one worker whose charges changed: from their first changed lane on, since a current hangs on the one before.
    void bounds(Worker& w, int who) {
        const double began = profile ? now_us() : 0;
        const size_t from = rows * who / team, to = rows * (who + 1) / team;
        const Tolerances& t = run.tolerance;
        uint16_t in_view = 0;
        for (int k = 0; k < bounded_to; k++) in_view |= 1u << slot(k);
        const uint16_t next = bounded_to < lanes ? 1u << slot(bounded_to) : 0;
        struct { double alpha, q1, i1, r0, r1, r2, r01, r12, r012; int s, p, p2, p3; } of[most_slots];
        for (int k = 0; k < bounded_to; k++) {
            auto& o = of[k];
            o.s = slot(k); o.p = slot(k - 1); o.p2 = slot(k - 2); o.p3 = slot(k - 3);
            const double h0 = steps[o.s].h, h1 = steps[o.p].h, h2 = steps[o.p2].h;
            o.alpha = steps[o.s].alpha; o.q1 = steps[o.s].q1; o.i1 = steps[o.s].i1;
            o.r0 = 1 / h0; o.r1 = 1 / h1; o.r2 = 1 / h2; o.r01 = 1 / (h0 + h1); o.r12 = 1 / (h1 + h2); o.r012 = 1 / (h0 + h1 + h2);
        }
        const Four ones = {1, 1, 1, 1}, floor_i = t.current * ones, floor_q = t.charge * ones;
        for (size_t j = from; j < to; j++) {
            const uint16_t mark = touched[j].load(std::memory_order_relaxed) | (j >= (size_t)D ? caps_seen : 0);
            if (!(mark & in_view)) { if (j >= (size_t)D) touched[j].store(mark, std::memory_order_relaxed); continue; }
            touched[j].store((mark & ~in_view) | next, std::memory_order_relaxed);
            Four *q = &charge[j * most_slots], *i = &current[j * most_slots];
            bool live = false;
            for (int k = 0; k < bounded_to; k++) {
                const auto& o = of[k];
                if (mark >> o.s & 1) { fill_charge(j, o.s); live = true; }
                if (!live) continue;
                const Four now_i = o.alpha * q[o.s] + o.q1 * q[o.p] + o.i1 * i[o.p];
                i[o.s] = now_i;
                const Four allowed = t.truncation * most4(t.current + t.rel * most4(size4(now_i), size4(i[o.p])), t.rel * o.r0 * most4(most4(size4(q[o.s]), size4(q[o.p])), floor_q));
                const Four u = (q[o.s] - q[o.p]) * o.r0, v = (q[o.p] - q[o.p2]) * o.r1, z = (q[o.p2] - q[o.p3]) * o.r2, uv = (u - v) * o.r01, vz = (v - z) * o.r12;
                const Four one = allowed / most4(floor_i, .5 * size4(uv)), two = allowed / most4(floor_i, .08333333333 * size4((uv - vz) * o.r012));
                least1[o.s * rows + j] = std::min(std::min(one[0], one[1]), std::min(one[2], one[3]));
                least2[o.s * rows + j] = std::min(std::min(two[0], two[1]), std::min(two[2], two[3]));
            }
        }
        typedef double Eight __attribute__((vector_size(64), aligned(8)));
        for (int k = 0; k < bounded_to; k++) for (int order = 0; order < 2; order++) {
            const double* v = (order ? least2.p : least1.p) + slot(k) * rows;
            Eight low8 = {1e300, 1e300, 1e300, 1e300, 1e300, 1e300, 1e300, 1e300};
            size_t j = from;
            for (; j + 8 <= to; j += 8) { const Eight a = *(const Eight*)(v + j); low8 = a < low8 ? a : low8; }
            double least = 1e300;
            for (int e = 0; e < 8; e++) least = std::min(least, low8[e]);
            for (; j < to; j++) least = std::min(least, v[j]);
            w.least[k][order] = order ? std::sqrt(least) : least;
        }
        if (profile) w.t_bound += now_us() - began;
    }

    // ---- the loop ----

    std::atomic<bool> stop{false};
    int bounded_to = 0;
    uint16_t caps_seen = 0;
    void work(int who) {
        Worker& w = workers[who];
        for (;;) {
            barrier.wait();
            if (stop.load(std::memory_order_relaxed)) return;
            for (int l = 0; l < levels; l++) {
                if (who == 0) next_block.store(level_start[l], std::memory_order_relaxed);
                barrier.wait();
                level(w, l);
                barrier.wait();
            }
            if (who == 0) after_levels();
            barrier.wait();
            bounds(w, who);
            barrier.wait();
            if (who == 0) after_bounds();
        }
    }
    void after_levels() {
        for (int k = 0; k < lanes; k++) {
            double moved = 0;
            for (Worker& w : workers) { moved = std::max(moved, w.moved[k]); w.moved[k] = 0; }
            Step_& s = steps[slot(k)];
            s.before_moved = s.moved;
            s.moved = moved;
            s.sweeps++;
        }
        bounded_to = 0;                                         // the lanes whose waveforms say something, from the front
        while (bounded_to < lanes && steps[slot(bounded_to)].moved <= 30) bounded_to++;
        caps_seen = caps_touched.exchange(0, std::memory_order_relaxed);
        sweeps++;
    }
    void after_bounds() {
        const double began = profile ? now_us() : 0;
        for (int k = 0; k < bounded_to; k++) {
            Bound bound;
            for (const Worker& w : workers) { bound.first = std::min(bound.first, w.least[k][0]); bound.second = std::min(bound.second, w.least[k][1]); }
            steps[slot(k)].bound = bound;
            steps[slot(k)].bounded = true;
        }
        for (int b = 0; b < B; b++) {
            const uint32_t more = later[b].load(std::memory_order_relaxed);
            if (!more) continue;
            now[b].store(now[b].load(std::memory_order_relaxed) | more, std::memory_order_relaxed);
            later[b].store(0, std::memory_order_relaxed);
        }
        if (steps[slot(0)].sweeps > 600) refuse("a step does not settle in 600 sweeps, at " + std::to_string(steps[slot(0)].time * 1e12) + " ps");
        advance();
        fill();
        if (lanes == 0) run.window.clear();
        if (lanes == 0) stop.store(true, std::memory_order_relaxed);
        if (profile) t_step += now_us() - began;
    }
    void go() {
        const double began = now_us();
        fill();
        std::vector<std::thread> others;
        for (int who = 1; who < team; who++) others.emplace_back([this, who] { work(who); });
        work(0);
        for (auto& t : others) t.join();
        auto& notes = run.count.notes;
        notes["loop_ms"] = (now_us() - began) / 1e3;
        long solves = 0, eights = 0;
        for (const Worker& w : workers) {
            run.count.evaluations += w.evaluations; solves += w.solves; eights += w.eights;
            notes["mesh_factors"] += w.mesh_factors; notes["mesh_solves"] += w.mesh_solves;
            notes["gather_ms"] += w.t_gather / 1e3; notes["evaluate_ms"] += w.t_evaluate / 1e3; notes["solve_ms"] += w.t_solve / 1e3; notes["bound_ms"] += w.t_bound / 1e3;
        }
        notes["step_ms"] = t_step / 1e3;
        for (const Worker& w : workers) { notes["replay_tests"] += w.tests; notes["whole_replays"] += w.whole; notes["idle_solves_skipped"] += w.idle; }
        notes["block_iterations"] = solves;
        notes["fill"] = run.count.evaluations / std::max(1., 8. * eights);
        notes["sweeps"] = sweeps;
        run.count.rounds = sweeps;
        run.count.iterations = sweeps * width;
    }
};

} // namespace

IDEA(relaxation_packed, "ci-relax-packed") {
    run.hooks.transient.replace(idea, [](Run& run) {
        if (!evaluate_to || !evaluate_two) refuse("this model library is older than evaluate_to or evaluate_two: build it again (model/build.sh)");
        static std::function<void(Run&)> kept;                  // as in ci-relax: the converged judge may follow
        kept = std::move(run.hooks.transient.call);
        run.hooks.transient.call = nullptr;
        auto loop = std::make_unique<Packed>(run);
        loop->go();
    });
}
