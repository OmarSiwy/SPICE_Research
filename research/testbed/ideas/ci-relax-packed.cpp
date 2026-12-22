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
// options: width=8, merge=8, rail=64, settle=0.01, still=0.001, enough=1: as in ci-relax. batch=16: blocks in flight.
//          threads=1. profile=0
// kill: the line of ci-relax-timed, 15x stock ngspice 45.2 with KLU on logic_10k, one core, same machine, same turn; this is
//       the one tuned version that is timed beside it. Or over the accuracy limit on any case of quiet, busy, gain, attack
// kill-if: max(accuracy("quiet"), accuracy("busy"), accuracy("gain"), accuracy("attack")) > 1
// record: ci-relax-timed: 2.07 s against 12.69 (6.1x) in a run that had company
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

extern "C" void evaluate_to(const double* card, int kind, size_t count, const double (*points)[4], double* const* out);   // model/lib.zig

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

struct Timed {
    Run& run;
    const Circuit& c;
    const int N, D, width, batch, team;
    const double settle, still, replay, enough, rel, volt;
    const bool profile, budget;
    const ReplayBudget rule;
    std::vector<Curve> curve;                                   // by device
    int slots, B = 0, levels = 0;

    // Blocks, sorted by level.
    Ints level_start, block_level, node_start, block_nodes, part_start, resistor_start, capacitor_start;
    std::vector<Part> parts;
    std::vector<Link> resistors, capacitors;
    Ints device_at;                                             // place in the arrays below -> device of the circuit, by block
    Ints reader_start, readers, owner;                          // node -> blocks that read it; node -> its block
    std::vector<std::vector<int>> of_level;

    // Steps in a ring: slot = (head + k) % slots for lane k; the slot before lane 0 is the last accepted point.
    Aligned<double> X, Q, I, told, charge, current;
    Aligned<Model> pool;
    std::vector<uint8_t> card_of;
    Aligned<std::atomic<uint16_t>> touched;                     // [device], a bit a slot: its charge there is out of date
    Aligned<uint8_t> ref;                                       // [device][slot] -> which of the device's models that step uses
    std::vector<std::atomic<uint32_t>> now, later;              // by block: lanes to solve in this sweep, in the next
    struct Step_ { double time = 0, h = 0, alpha = 0, q1 = 0, i1 = 0, moved = 1e300, before_moved = 1e300; Clock before; Step step; Bound bound; int sweeps = 0; bool bounded = false; };
    Step_ steps[most_slots];
    int head = 0, lanes = 0;
    double low = 0, high = 0;
    size_t sites = 0;

    struct Item { int block, lane, iteration; double before[most_unknowns]; };
    struct Worker {
        std::vector<Item> items;
        std::vector<std::vector<std::array<double, 4>>> points; // by card
        std::vector<std::vector<Model*>> targets;
        std::vector<std::vector<Model>> old;                    // the models that go, for the budget's curvatures
        std::vector<std::vector<int>> device;
        std::vector<double*> out;
        double moved[most_slots] = {};
        long solves = 0, evaluations = 0, eights = 0;
        double t_gather = 0, t_evaluate = 0, t_solve = 0, t_bound = 0;
    };
    std::vector<Worker> workers;
    std::atomic<int> next_block{0};
    Barrier barrier;
    long sweeps = 0;
    double t_step = 0;

    int slot(int k) const { return (head + k + slots) % slots; }
    double* x_of(int s) { return X.p + (size_t)s * N; }
    double tolerance(double a, double b) const { return rel * std::max(std::fabs(a), std::fabs(b)) + volt; }

    explicit Timed(Run& r) : run(r), c(r.circuit), N(r.circuit.nodes), D(r.circuit.devices.size()), width(r.option("width", 8)), batch(r.option("batch", 64)),
        team(r.option("threads", 1)), settle(r.option("settle", .01)), still(r.option("still", .001)), replay(r.option("replay", 1e-5)), enough(r.option("enough", 1)),
        rel(r.tolerance.rel), volt(r.tolerance.volt), profile(r.option("profile", 0)),
        budget(r.option("budget", 1)), rule([&] { ReplayBudget b = ReplayBudget::of(r); b.length = r.end; return b; }()), curve(r.circuit.devices.size()) {
        slots = width + 4;
        if (slots > most_slots) refuse("ci-relax-timed: width is at most 12");
        const Flow flow = signal_flow(c, r.option("merge", 8));
        if (flow.largest > most_unknowns) refuse("a block of " + std::to_string(flow.largest) + " unknowns: this program takes up to 8");
        B = flow.blocks.size();
        levels = flow.levels;
        Ints order(B);
        std::iota(order.begin(), order.end(), 0);
        std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return flow.blocks[a].level < flow.blocks[b].level; });
        owner.assign(N, -1);
        level_start.assign(levels + 1, 0);
        Ints place_of(D, -1);
        node_start = part_start = resistor_start = capacitor_start = {0};
        Ints local(N, -1);
        for (int b = 0; b < B; b++) {
            const Block& block = flow.blocks[order[b]];
            block_level.push_back(block.level);
            level_start[block.level + 1] = b + 1;
            for (size_t j = 0; j < block.nodes.size(); j++) { block_nodes.push_back(block.nodes[j]); owner[block.nodes[j]] = b; local[block.nodes[j]] = j; }
            for (int i : block.devices) {
                const bool holds = local[c.devices[i].node[0]] >= 0 || local[c.devices[i].node[2]] >= 0;
                if (holds && place_of[i] < 0) { place_of[i] = device_at.size(); device_at.push_back(i); }
                Part p{i, {}, {}};
                for (int k = 0; k < 4; k++) { p.node[k] = c.devices[i].node[k]; p.local[k] = local[p.node[k]]; }
                parts.push_back(p);
            }
            for (int i : block.resistors) { const auto& e = c.resistors[i]; resistors.push_back({e.a, e.b, (int8_t)local[e.a], (int8_t)local[e.b], 1 / e.value}); }
            for (int i : block.capacitors) { const auto& e = c.capacitors[i]; capacitors.push_back({e.a, e.b, (int8_t)local[e.a], (int8_t)local[e.b], e.value}); }
            node_start.push_back(block_nodes.size()); part_start.push_back(parts.size()); resistor_start.push_back(resistors.size()); capacitor_start.push_back(capacitors.size());
            for (int m : block.nodes) local[m] = -1;
        }
        for (int i = 0; i < D; i++) if (place_of[i] < 0) { place_of[i] = device_at.size(); device_at.push_back(i); }
        for (Part& p : parts) p.device = place_of[p.device];
        for (int l = 0; l < levels; l++) level_start[l + 1] = std::max(level_start[l + 1], level_start[l]);
        std::vector<Ints> reads(N);
        for (int b = 0; b < B; b++) for (int n : flow.blocks[order[b]].reads) reads[n].push_back(b);
        reader_start = {0};
        for (int n = 0; n < N; n++) { readers.insert(readers.end(), reads[n].begin(), reads[n].end()); reader_start.push_back(readers.size()); }

        for (Aligned<double>* v : {&X, &Q, &I, &told}) v->make((size_t)slots * N);
        sites = 3 * (size_t)D + c.capacitors.size();
        charge.make(slots * sites); current.make(slots * sites);
        for (int i : device_at) card_of.push_back(c.devices[i].card);
        touched.make(D);
        pool.make((size_t)D * slots);
        ref.make((size_t)D * most_slots);
        now = std::vector<std::atomic<uint32_t>>(B);
        later = std::vector<std::atomic<uint32_t>>(B);
        for (const Source& s : c.sources) { low = std::min(low, s.is_dc ? s.value : std::min(s.low, s.high)); high = std::max(high, s.is_dc ? s.value : std::max(s.low, s.high)); }

        // The accepted points before the first step: the start, four times.
        const Point& start = run.history.front();
        for (int s = 0; s < slots; s++) {
            std::copy(start.x.begin(), start.x.end(), x_of(s));
            std::copy(start.Q.begin(), start.Q.end(), Q.p + (size_t)s * N);
            for (int i = 0; i < D; i++) std::copy(&start.charge[3 * device_at[i]], &start.charge[3 * device_at[i]] + 3, charge.p + s * sites + 3 * i);
            std::copy(start.charge.begin() + 3 * D, start.charge.end(), charge.p + s * sites + 3 * D);
            steps[s].h = start.h;
        }
        for (int i = 0; i < D; i++) {
            const Linear& m = start.device[device_at[i]].model;
            Model& to = pool[(size_t)i * slots];
            std::copy(m.at, m.at + 4, to.at);
            std::copy(m.f, m.f + 4, to.v); std::copy(m.g, m.g + 16, to.v + 4); std::copy(m.q, m.q + 4, to.v + 20); std::copy(m.c, m.c + 16, to.v + 24);
        }
        workers.resize(team);
        for (Worker& w : workers) { w.points.resize(c.cards.size()); w.targets.resize(c.cards.size()); w.old.resize(c.cards.size()); w.device.resize(c.cards.size()); w.items.reserve(batch); }
        barrier.team = team;
    }

    // What the sweeps to come would still change (ci-relax, `rate`).
    static double left(const Step_& s) {
        const double r = std::min(std::max(s.before_moved > 0 ? s.moved / s.before_moved : 1, .5), 1.);
        return s.moved == 0 ? 0 : r >= 1 ? 1e300 : s.moved * r / (1 - r);
    }

    // ---- the time grid ----

    void set_time(int k, const Clock& at) {
        Step_& s = steps[slot(k)];
        s.before = at;
        s.step = run.hooks.propose(run, s.before);
        s.h = s.step.h;
        s.time = s.before.time + s.h;
        const bool second = s.step.order == 2;
        s.alpha = (second ? 2 : 1) / s.h;
        s.q1 = -s.alpha;
        s.i1 = second ? -1 : 0;
        s.bounded = false;
        double* x = x_of(slot(k));
        for (size_t j = 0; j < c.sources.size(); j++) x[c.sources[j].node] = run.source_at(j, s.time);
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
        for (int i = 0; i < D; i++) touched[i].store(touched[i].load(std::memory_order_relaxed) | 1u << slot(k), std::memory_order_relaxed);
        for (auto& mask : now) mask.store(mask.load(std::memory_order_relaxed) | 1u << k, std::memory_order_relaxed); }

    void fill() {
        while (lanes < width && !over(lanes ? steps[slot(lanes - 1)].time : run.clock.time)) {
            const Clock at = lanes ? behind(lanes - 1) : run.clock;
            const int s = slot(lanes), p = slot(lanes - 1);
            std::memcpy(x_of(s), x_of(p), N * sizeof(double));
            for (int i = 0; i < D; i++) ref[(size_t)i * most_slots + s] = ref[(size_t)i * most_slots + p];
            steps[s] = {};
            set_time(lanes, at);
            std::memcpy(told.p + (size_t)s * N, x_of(s), N * sizeof(double));
            all_dirty(lanes);
            lanes++;
        }
    }

    void move(int from, Clock at) {
        std::vector<double> time;
        std::vector<Vec> old;
        for (int k = -1; k < lanes; k++) { time.push_back(k < 0 ? run.clock.time : steps[slot(k)].time); old.emplace_back(x_of(slot(k)), x_of(slot(k)) + N); }
        if (from > 0) time[0] = steps[slot(0)].before.time;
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
            double* x = x_of(slot(k));
            for (int m : c.node_of) x[m] = old[j - 1][m] + u * (old[j][m] - old[j - 1][m]);
            std::memcpy(told.p + (size_t)slot(k) * N, x, N * sizeof(double));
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
        const Step step = run.hooks.propose(run, clock);
        return std::fabs(step.h - next.h) <= 1e-6 * step.h && step.order == next.step.order && std::fabs(clock.time - next.before.time) <= 1e-6 * step.h;
    }

    void retire(int count) {
        for (int k = 0; k < count; k++) {
            const Step_& s = steps[slot(k)];
            Point kept;
            kept.time = s.time; kept.h = s.h; kept.order = s.step.order;
            kept.x.assign(x_of(slot(k)), x_of(slot(k)) + N);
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
                run.hooks.propose(run, clock);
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

    // Where a new model of device i for slot s may go: over its own if no other step uses that, else in a free place.
    Model* place(int i, int s) {
        uint8_t* r = ref.p + (size_t)i * most_slots;
        uint32_t used = 0;
        for (int t = 0; t < slots; t++) used |= (t != s) * (1u << r[t]);
        if (used >> r[s] & 1) r[s] = __builtin_ctz(~used);
        return &pool[(size_t)i * slots + r[s]];
    }

    void begin(Item& item, int b, int k) {
        item = {b, k, 0, {}};
        const int s = slot(k), p = slot(k - 1), pp = slot(k - 2);
        double* x = x_of(s);
        const int* node = &block_nodes[node_start[b]];
        const int n = node_start[b + 1] - node_start[b];
        for (int j = 0; j < n; j++) item.before[j] = x[node[j]];
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            const Model& m = pool[(size_t)parts[e].device * slots + ref[(size_t)parts[e].device * most_slots + s]];
            for (int line = 0; line < 6; line++) __builtin_prefetch((const char*)&m + 64 * line);
            if (budget) for (int line = 2; line < 5; line++) __builtin_prefetch((const char*)&curve[parts[e].device] + 64 * line);
        }
        if (steps[s].sweeps == 0) {                             // new here: along its own last move
            const double *one = x_of(p), *two = x_of(pp), slope = steps[s].h / steps[p].h;
            for (int j = 0; j < n; j++) x[node[j]] = std::min(std::max(one[node[j]] + slope * (one[node[j]] - two[node[j]]), std::min(low - .5, one[node[j]])), std::max(high + .5, one[node[j]]));
        }
    }

    void gather(Worker& w, const Item& item) {
        const int s = slot(item.lane);
        const double* x = x_of(s);
        for (int q = part_start[item.block]; q < part_start[item.block + 1]; q++) {
            const Part& part = parts[q];
            const Model& m = pool[(size_t)part.device * slots + ref[(size_t)part.device * most_slots + s]];
            const double p[4] = {x[part.node[0]], x[part.node[1]], x[part.node[2]], x[part.node[3]]};
            if (budget) {
                if (rule.replays(curve[part.device], p, m.at)) continue;
                w.old[card_of[part.device]].push_back(m);
                w.device[card_of[part.device]].push_back(part.device);
            }
            const double move = budget ? 1e300 : std::max(std::max(std::fabs(p[0] - m.at[0]), std::fabs(p[1] - m.at[1])), std::max(std::fabs(p[2] - m.at[2]), std::fabs(p[3] - m.at[3])));
            if (move <= replay && (p[0] >= p[2]) == (m.at[0] >= m.at[2])) continue;
            const int card = card_of[part.device];
            w.points[card].push_back({p[0], p[1], p[2], p[3]});
            w.targets[card].push_back(place(part.device, s));
        }
    }

    void evaluate(Worker& w) {
        for (size_t card = 0; card < w.points.size(); card++) {
            auto& points = w.points[card];
            if (points.empty()) continue;
            w.out.resize(points.size());
            for (size_t j = 0; j < points.size(); j++) { Model& m = *w.targets[card][j]; std::memcpy(m.at, points[j].data(), 32); w.out[j] = m.v; }
            evaluate_to(c.cards[card].words, c.cards[card].kernel, points.size(), (const double(*)[4])points.data(), w.out.data());
            if (budget) {
                for (size_t j = 0; j < points.size(); j++) rule.learn(curve[w.device[card][j]], *reinterpret_cast<const Linear*>(w.targets[card][j]), *reinterpret_cast<const Linear*>(&w.old[card][j]));
                w.old[card].clear();
                w.device[card].clear();
            }
            w.evaluations += points.size();
            w.eights += (points.size() + 7) / 8;
            points.clear();
            w.targets[card].clear();
        }
    }

    // One Newton iteration of an item. True when it is done, its node charges and marks written.
    bool iterate(Worker& w, Item& item) {
        const int b = item.block, k = item.lane, s = slot(k), p = slot(k - 1), n = node_start[b + 1] - node_start[b];
        const int* node = &block_nodes[node_start[b]];
        const Step_& step = steps[s];
        const double alpha = step.alpha;
        double* x = x_of(s);
        double f[most_unknowns] = {}, q[most_unknowns] = {}, G[most_unknowns * most_unknowns] = {}, C[most_unknowns * most_unknowns] = {};
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            const Part& part = parts[e];
            const Model& m = pool[(size_t)part.device * slots + ref[(size_t)part.device * most_slots + s]];
            const double d[4] = {x[part.node[0]] - m.at[0], x[part.node[1]] - m.at[1], x[part.node[2]] - m.at[2], x[part.node[3]] - m.at[3]};
            for (int r = 0; r < 4; r++) {
                const int row = part.local[r];
                if (row < 0) continue;
                const double *g = m.v + 4 + 4 * r, *cc = m.v + 24 + 4 * r;
                f[row] += m.v[r] + g[0] * d[0] + g[1] * d[1] + g[2] * d[2] + g[3] * d[3];
                q[row] += m.v[20 + r] + cc[0] * d[0] + cc[1] * d[1] + cc[2] * d[2] + cc[3] * d[3];
                for (int t = 0; t < 4; t++) if (part.local[t] >= 0) { G[row * n + part.local[t]] += g[t]; C[row * n + part.local[t]] += cc[t]; }
            }
        }
        auto two = [&](const Link& e, double* value, double* slope) {
            const double u = e.value * (x[e.a] - x[e.b]);
            if (e.pa >= 0) { value[e.pa] += u; slope[e.pa * n + e.pa] += e.value; if (e.pb >= 0) slope[e.pa * n + e.pb] -= e.value; }
            if (e.pb >= 0) { value[e.pb] -= u; slope[e.pb * n + e.pb] += e.value; if (e.pa >= 0) slope[e.pb * n + e.pa] -= e.value; }
        };
        for (int e = resistor_start[b]; e < resistor_start[b + 1]; e++) two(resistors[e], f, G);
        for (int e = capacitor_start[b]; e < capacitor_start[b + 1]; e++) two(capacitors[e], q, C);

        const double *Qp = Q.p + (size_t)p * N, *Ip = I.p + (size_t)p * N;
        double A[most_unknowns * most_unknowns], y[most_unknowns], history[most_unknowns];
        for (int j = 0; j < n * n; j++) A[j] = G[j] + alpha * C[j];
        for (int j = 0; j < n; j++) { history[j] = step.q1 * Qp[node[j]] + step.i1 * Ip[node[j]]; y[j] = -(f[j] + alpha * q[j] + history[j]); }
        if (n == 1) y[0] /= A[0];
        else if (n == 2) {
            const double det = 1 / (A[0] * A[3] - A[1] * A[2]), u = (A[3] * y[0] - A[1] * y[1]) * det;
            y[1] = (A[0] * y[1] - A[2] * y[0]) * det;
            y[0] = u;
        } else {
            for (int i = 0; i < n; i++) {
                int pivot = i;
                for (int r = i + 1; r < n; r++) if (std::fabs(A[r * n + i]) > std::fabs(A[pivot * n + i])) pivot = r;
                if (pivot != i) { for (int j = i; j < n; j++) std::swap(A[i * n + j], A[pivot * n + j]); std::swap(y[i], y[pivot]); }
                for (int r = i + 1; r < n; r++) { const double l = A[r * n + i] / A[i * n + i]; for (int j = i + 1; j < n; j++) A[r * n + j] -= l * A[i * n + j]; y[r] -= l * y[i]; }
            }
            for (int i = n - 1; i >= 0; i--) { for (int j = i + 1; j < n; j++) y[i] -= A[i * n + j] * y[j]; y[i] /= A[i * n + i]; }
        }
        double worst = 0;
        for (int j = 0; j < n; j++) {
            const double old = x[node[j]];
            if (!(std::fabs(y[j]) < 1e3)) refuse("a block left the numbers");
            worst = std::max(worst, std::fabs(y[j]) / tolerance(old + y[j], old));
            y[j] = std::min(std::max(y[j], -.3), .3);
            x[node[j]] = old + y[j];
        }
        w.solves++;
        item.iteration++;
        if (worst > enough && item.iteration < 60) return false;

        // Done: charges along the same models, who has to hear of it, and the block's own next step.
        for (int e = part_start[b]; e < part_start[b + 1]; e++) {
            auto& mark = touched[parts[e].device];
            const uint16_t old = mark.load(std::memory_order_relaxed);
            if (!(old >> s & 1)) mark.fetch_or(1u << s, std::memory_order_relaxed);
        }
        double change = 0;
        double *Qs = Q.p + (size_t)s * N, *Is = I.p + (size_t)s * N, *said = told.p + (size_t)s * N;
        for (int j = 0; j < n; j++) {
            double value = q[j];
            for (int t = 0; t < n; t++) value += C[j * n + t] * y[t];
            const int m = node[j];
            Qs[m] = value;
            Is[m] = alpha * value + history[j];
            change = std::max(change, std::fabs(x[m] - item.before[j]) / tolerance(x[m], item.before[j]));
            if (std::fabs(x[m] - said[m]) > still * tolerance(said[m], said[m])) {
                said[m] = x[m];
                for (int e = reader_start[m]; e < reader_start[m + 1]; e++) {
                    const int to = readers[e];
                    (block_level[to] > block_level[b] ? now[to] : later[to]).fetch_or(1u << k, std::memory_order_relaxed);
                }
            }
        }
        if (worst > enough) change = 1e300;                    // not solved: the step may not pass
        w.moved[k] = std::max(w.moved[k], change);
        if ((change > still || step.sweeps == 0) && k + 1 < lanes) now[b].fetch_or(1u << (k + 1), std::memory_order_relaxed);
        return true;
    }

    void level(Worker& w, int l) {
        const int to = level_start[l + 1];
        const int grain = 8;
        int here = 0, until = 0;
        auto take = [&](Item& item) {                           // the next block of the level with something to do
            for (;;) {
                if (here == until) {
                    if (team == 1) { here = std::max(until, level_start[l]); until = to; if (here >= to) return false; }
                    else { here = next_block.fetch_add(grain, std::memory_order_relaxed); if (here >= to) { until = here; return false; } until = std::min(here + grain, to); }
                }
                const int b = here++;
                const uint32_t mask = now[b].load(std::memory_order_relaxed);
                if (!mask) continue;
                const int k = __builtin_ctz(mask);
                now[b].store(mask & (mask - 1), std::memory_order_relaxed);
                begin(item, b, k);
                return true;
            }
        };
        until = team == 1 ? level_start[l] : 0;
        here = until;
        w.items.clear();
        for (Item item; (int)w.items.size() < batch && take(item);) w.items.push_back(item);
        double t0 = profile ? now_us() : 0, t1 = 0;
        while (!w.items.empty()) {
            for (const Item& item : w.items) gather(w, item);
            if (profile) { t1 = now_us(); w.t_gather += t1 - t0; t0 = t1; }
            evaluate(w);
            if (profile) { t1 = now_us(); w.t_evaluate += t1 - t0; t0 = t1; }
            for (size_t j = 0; j < w.items.size();) {
                Item& item = w.items[j];
                if (!iterate(w, item)) { j++; continue; }
                const uint32_t mask = now[item.block].load(std::memory_order_relaxed);
                if (mask) { const int b = item.block; now[b].store(mask & (mask - 1), std::memory_order_relaxed); begin(item, b, __builtin_ctz(mask)); j++; }
                else if (take(item)) j++;
                else { item = w.items.back(); w.items.pop_back(); }
            }
            if (profile) { t1 = now_us(); w.t_solve += t1 - t0; t0 = t1; }
        }
    }

    // ---- the bound on the next step, from every charge ----

    double least[most_slots][64][2];                            // by lane and worker: the truncation of orders 1 and 2
    void bounds(Worker& w, int who, int k) {
        const double began = profile ? now_us() : 0;
        const int s = slot(k), p = slot(k - 1), p2 = slot(k - 2), p3 = slot(k - 3);
        const double *x = x_of(s), alpha = steps[s].alpha, q1 = steps[s].q1, i1 = steps[s].i1;
        double *q0 = charge.p + s * sites, *i0 = current.p + s * sites;
        const double *qa = charge.p + p * sites, *qb = charge.p + p2 * sites, *qc = charge.p + p3 * sites, *ia = current.p + p * sites;
        const int from = (size_t)D * who / team, to = (size_t)D * (who + 1) / team;
        const uint16_t bit = 1u << s;
        for (int i = from; i < to; i++) {
            const uint16_t mark = touched[i].load(std::memory_order_relaxed);
            if (!(mark & bit)) continue;                        // its nodes and its model stand as they did
            touched[i].store(mark & ~bit, std::memory_order_relaxed);
            const Model& m = pool[(size_t)i * slots + ref[(size_t)i * most_slots + s]];
            const int* node = c.devices[device_at[i]].node;
            const double d[4] = {x[node[0]] - m.at[0], x[node[1]] - m.at[1], x[node[2]] - m.at[2], x[node[3]] - m.at[3]};
            const int row[3] = {1, 0, 3};
            for (int j = 0; j < 3; j++) { const double* cc = m.v + 24 + 4 * row[j]; q0[3 * i + j] = m.v[20 + row[j]] + cc[0] * d[0] + cc[1] * d[1] + cc[2] * d[2] + cc[3] * d[3]; }
        }
        const size_t caps = c.capacitors.size(), first = 3 * (size_t)D;
        const size_t cap_from = caps * who / team, cap_to = caps * (who + 1) / team;
        for (size_t j = cap_from; j < cap_to; j++) q0[first + j] = c.capacitors[j].value * (x[c.capacitors[j].a] - x[c.capacitors[j].b]);
        const double h0 = steps[s].h, h1 = steps[p].h, h2 = steps[p2].h;
        const Tolerances& t = run.tolerance;
        const double r0 = 1 / h0, r1 = 1 / h1, r2 = 1 / h2, r01 = 1 / (h0 + h1), r12 = 1 / (h1 + h2), r012 = 1 / (h0 + h1 + h2);
        double one = 1e300, two = 1e300;
        auto part = [&](size_t a, size_t z) {
            typedef double Eight __attribute__((vector_size(64), aligned(8)));
            const auto load = [](const double* v) { return *(const Eight*)v; };
            const auto size = [](Eight v) { return v < 0 ? -v : v; };
            const auto most = [](Eight u, Eight v) { return u > v ? u : v; };
            const Eight all = {1, 1, 1, 1, 1, 1, 1, 1};
            Eight least1 = 1e300 * all, least2 = least1;
            size_t j = a;
            for (; j + 8 <= z; j += 8) {
                const Eight q = load(q0 + j), v1 = load(qa + j), v2 = load(qb + j), v3 = load(qc + j), old = load(ia + j), i = alpha * q + q1 * v1 + i1 * old;
                *(Eight*)(i0 + j) = i;
                const Eight allowed = t.truncation * most(t.current + t.rel * most(size(i), size(old)), t.rel * r0 * most(most(size(q), size(v1)), t.charge * all));
                const Eight u = (q - v1) * r0, v = (v1 - v2) * r1, w3 = (v2 - v3) * r2, uv = (u - v) * r01, vw = (v - w3) * r12;
                const Eight one_ = allowed / most(t.current * all, .5 * size(uv)), two_ = allowed / most(t.current * all, .08333333333 * size((uv - vw) * r012));
                least1 = one_ < least1 ? one_ : least1;
                least2 = two_ < least2 ? two_ : least2;
            }
            for (int e = 0; e < 8; e++) { one = std::min(one, least1[e]); two = std::min(two, least2[e]); }
            for (; j < z; j++) {
                i0[j] = alpha * q0[j] + q1 * qa[j] + i1 * ia[j];
                const double allowed = t.truncation * std::max(t.current + t.rel * std::max(std::fabs(i0[j]), std::fabs(ia[j])), t.rel * r0 * std::max(std::max(std::fabs(q0[j]), std::fabs(qa[j])), t.charge));
                const double u = (q0[j] - qa[j]) * r0, v = (qa[j] - qb[j]) * r1, w3 = (qb[j] - qc[j]) * r2, uv = (u - v) * r01, vw = (v - w3) * r12;
                one = std::min(one, allowed / std::max(t.current, .5 * std::fabs(uv)));
                two = std::min(two, allowed / std::max(t.current, .08333333333 * std::fabs((uv - vw) * r012)));
            }
        };
        part(3 * (size_t)from, 3 * (size_t)to);
        part(first + cap_from, first + cap_to);
        least[k][who][0] = one;
        least[k][who][1] = std::sqrt(two);
        if (profile) w.t_bound += now_us() - began;
    }

    // ---- the loop ----

    std::atomic<bool> stop{false};
    int bounded_from = 0, bounded_to = 0;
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
            for (int k = bounded_from; k < bounded_to; k++) { bounds(w, who, k); barrier.wait(); }
            barrier.wait();
            if (who == 0) after_bounds();
        }
    }
    void after_levels() {
        for (int k = 0; k < lanes; k++) {
            double moved = 0;
            for (Worker& w : workers) { moved = std::max(moved, w.moved[k]); w.moved[k] = 0; }
            steps[slot(k)].before_moved = steps[slot(k)].moved;
            steps[slot(k)].moved = moved;
            steps[slot(k)].sweeps++;
        }
        bounded_from = 0;
        bounded_to = 0;                                         // the lanes whose waveforms say something, from the front
        while (bounded_to < lanes && steps[slot(bounded_to)].moved <= 30) bounded_to++;
        sweeps++;
    }
    void after_bounds() {
        for (int k = bounded_from; k < bounded_to; k++) {
            Bound bound;
            for (int who = 0; who < team; who++) { bound.first = std::min(bound.first, least[k][who][0]); bound.second = std::min(bound.second, least[k][who][1]); }
            steps[slot(k)].bound = bound;
            steps[slot(k)].bounded = true;
        }
        const double began = profile ? now_us() : 0;
        for (int b = 0; b < B; b++) { now[b].store(now[b].load(std::memory_order_relaxed) | later[b].load(std::memory_order_relaxed), std::memory_order_relaxed); later[b].store(0, std::memory_order_relaxed); }
        if (steps[slot(0)].sweeps > 400) refuse("a step does not settle in 400 sweeps, at " + std::to_string(steps[slot(0)].time * 1e12) + " ps");
        advance();
        fill();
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
            notes["gather_ms"] += w.t_gather / 1e3; notes["evaluate_ms"] += w.t_evaluate / 1e3; notes["solve_ms"] += w.t_solve / 1e3; notes["bound_ms"] += w.t_bound / 1e3;
        }
        notes["step_ms"] = t_step / 1e3;
        notes["block_iterations"] = solves;
        notes["fill"] = run.count.evaluations / std::max(1., 8. * eights);
        notes["sweeps"] = sweeps;
        run.count.rounds = sweeps;
        run.count.iterations = sweeps * width;
    }
};

} // namespace

IDEA(relaxation_timed, "ci-relax-timed") {
    run.hooks.transient.replace(idea, [](Run& run) {
        static std::function<void(Run&)> kept;                  // as in ci-relax: the converged judge may follow
        kept = std::move(run.hooks.transient.call);
        run.hooks.transient.call = nullptr;
        auto loop = std::make_unique<Timed>(run);
        loop->go();
    });
}
