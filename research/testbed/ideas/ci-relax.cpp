// idea: ci-relax
// name: Relaxation in signal-flow order on ngspice's own step rule
// changes: a window of steps slides along time. In every sweep each block (nodes joined by channels and resistors; loops
//          of blocks together) is solved alone, step after step, on the newest waveforms of what it reads, blocks in
//          signal-flow order. The front step is accepted when a sweep moved none of its nodes by over `settle` of ngspice's
//          tolerance. The steps are ngspice's: its rule, on the truncation bounds of the present waveforms, proposes the
//          next step; a step whose length turns out wrong is moved. No global matrix at any time
// class: no worse (ngspice's equations on ngspice's grid, solved by another route)
// bench: tran
// hooks: transient
// term: evaluations
// options: width=8 steps in the window. merge=64: unknowns of a loop of blocks solved as one. settle=0.01. still=0.001: a block is
//          solved again at a step only if something it reads, or its own past, moved by more (in tolerances).
//          replay=1e-4 volts (budget=0): a device within this of its linear model keeps it, whichever block asks. enough=1: a block's
//          Newton ends with an update under this, which is taken
//          rail=64: wires of more nodes in one piece are a mesh: a linear block of its own, solved with its own matrix
//          alone, its factor kept from solve to solve
//          Its factor holds the transistors' slopes of the day it was made; later solves use it against the exact
//          residual, and a solve that does not halve the update, or another step length, makes it anew.
//          rate=1: accept by what the sweeps still have to give, r / (1 - r) x the last change under `settle`, r being the
//          ratio of a step's last two changes (R1-A4r, for sweeps): a loop that creeps is not mistaken for one that stands.
//          0: the last change alone. A step with a block that did not settle is never accepted.
//          budget=1: engine/budget.hpp says when a device keeps its model; 0: `replay` does.
//          Until 22 Dec, 18:05 the defaults were settle=1 still=0.1 enough=3 budget=0, which have no class: 38 times the
//          limit on opamp_open, 3.6 on chain_analog, 1.45 on logic_10k (batch combined)
// kill: priced on 16 cores (work / 16 + the longest dependent path) over 160 ms on logic_10k, half of what 50x allows; or
//       over the accuracy limit on any case of quiet, busy, gain and attack
// kill-if: note("logic_10k", "ms_16") > 160 or max(accuracy("quiet"), accuracy("busy"), accuracy("gain"), accuracy("attack")) > 1
//          mode=1: where a step's last two sweeps moved the nodes along one line (cosine over `line`=0.95), go to the end of
//          that geometric series, r / (1 - r) times the last move, then two sweeps before the next such jump
//          mode=m, m > 1: the same for m directions at once, by least squares over the last m + 1 moves (reduced rank
//          extrapolation), where that leaves under `leave`=0.3 of the last move unexplained
//          most_sweeps=400: a step still unsettled then, or a block without an answer, is given up, and ngspice's Newton on the whole circuit goes on
//          from the last step that settled, to the end of the run (notes whole_from_ps, whole_at_step)
// kill (mode=1, before its first run): under 2x fewer sweeps a step on digital_pll, or a case that leaves its class.
//       Survives: 84 to 31 sweeps a step at width 8, 41 to 17 at width 1; mode > 1 gains nothing on top
// record: r5w-order, which took ngspice's grid as known: 63 ms on logic_10k, 9 sweeps, 3.7x the evaluations
//
// Notes: ms_1, ms_16, ms_32 the priced loop on so many cores without barriers; ms_16_barriers with one of 0.92 us after
// every level of every sweep; path_ms the longest dependent path alone; sweeps a step is in; moved steps; fill, the share of
// the eight lanes of an evaluation block that is used when the blocks of a level are evaluated together.
#include "../engine/budget.hpp"
#include "flow.hpp"
#include <cmath>
#include <map>
#include <memory>

namespace {

struct Broken {};                                               // a block without an answer: the whole circuit's turn

struct Relaxation {
    Run& run;
    const Circuit& c;
    const Flow flow;
    const int width;
    const double settle, still, replay, enough, evaluation_us = run.option("evaluation_us", .0805);   // a full evaluation, for the priced times
    double low = 0, high = 0;
    const bool by_rate, budget;
    const ReplayBudget rule;
    std::vector<Curve> curve;

    // What a step of the window holds beside its lane.
    struct Side {
        std::vector<Vec> seen;                              // by block: what it read when it was last solved
        std::vector<char> valid;                            // by device: its model belongs to this step or the one before
        Vec ready;                                          // by node: priced time at which its value was known
        double moved = 1e300, before = 1e300;               // the largest change in the last sweep and in the one before, in tolerances
        double left() const {                               // what the sweeps to come would still change
            const double r = std::min(std::max(before > 0 ? moved / before : 1, since < 2 ? slow : .5), 1.);
            return moved == 0 ? 0 : r >= 1 ? 1e300 : moved * r / (1 - r);
        }
        int sweeps = 0;
        double slow = .5;                                    // mode: the rate before the last jump, believed until two sweeps
        int since = 2;                                       // have shown another
        std::vector<Vec> trail;                              // mode > 1: the nodes after the last sweeps
        Vec was, move;                                       // mode: the nodes after the sweep before, and what it moved
        bool bounded = false;
    };
    std::deque<Side> side;
    Vec front_ready;
    Ints column;
    Vec A, y;
    std::vector<std::array<double, 4>> points;
    double work = 0, path = 0, with_barriers = 0, with_barriers_32 = 0;
    std::vector<double> level_work, level_longest;
    std::map<long, long> together;                          // evaluations asked at one level, step and iteration
    long blocks_of_eight = 0, asked = 0, sweeps = 0;
    const long most_sweeps = run.option("most_sweeps", 400);
    const long break_at = run.option("break_at", 1L << 40);     // for the test of the way out: a block fails after so many steps
    const int mode = run.option("mode", 0);
    const double leave = run.option("leave", .3);
    const double line = run.option("line", .95);
    struct { double change = 0; int block = -1; } traced;       // trace=<steps>: which block a sweep moved most, then stop
    const long trace = run.option("trace", 0);

    // Blocks of over six unknowns have a sparse factor of their own.
    struct Sparse { StaticLU lu; Rows rows; Vec factor; double alpha = 0; };
    std::map<int, std::unique_ptr<Sparse>> sparse;
    Sparse& factor_of(int b) {
        auto& found = sparse[b];
        if (found) return *found;
        found = std::make_unique<Sparse>();
        const Block& block = flow.blocks[b];
        const int n = block.nodes.size();
        std::vector<Ints> rows(n);
        for (int j = 0; j < n; j++) rows[j].push_back(j);
        auto couple = [&](int p, int q) { if (p >= 0 && q >= 0) rows[p].push_back(q); };
        for (int i : block.devices) for (int p : c.devices[i].node) for (int q : c.devices[i].node) couple(column[p], column[q]);
        for (auto* list : {&block.resistors, &block.capacitors})
            for (int i : *list) { const auto& e = (list == &block.resistors ? c.resistors : c.capacitors)[i]; couple(column[e.a], column[e.b]); couple(column[e.b], column[e.a]); }
        found->rows.n = n;
        found->rows.start.push_back(0);
        for (Ints& r : rows) { std::sort(r.begin(), r.end()); r.erase(std::unique(r.begin(), r.end()), r.end()); found->rows.column.insert(found->rows.column.end(), r.begin(), r.end()); found->rows.start.push_back(found->rows.column.size()); }
        Counts ignored;
        found->lu.analyse(found->rows, ignored);
        return *found;
    }
    // Slopes go to a dense matrix, or for a large block to the entries of its rows.
    Vec entry;
    void add(const Sparse* s, int n, int row, int col, double v) {
        if (!s) { A[row * n + col] += v; return; }
        const auto from = s->rows.column.begin() + s->rows.start[row], to = s->rows.column.begin() + s->rows.start[row + 1];
        entry[std::lower_bound(from, to, col) - s->rows.column.begin()] += v;
    }

    explicit Relaxation(Run& r) : run(r), c(r.circuit), flow(signal_flow(r.circuit, r.option("merge", 64), r.option("rail", 64))), width(r.option("width", 8)),
        settle(r.option("settle", .01)), still(r.option("still", .001)), replay(r.option("replay", 1e-4)), enough(r.option("enough", 1)),
        by_rate(r.option("rate", 1)), budget(r.option("budget", 1)), rule([&] { ReplayBudget b = ReplayBudget::of(r); b.length = r.end; return b; }()), curve(r.circuit.devices.size()) {
        for (const Source& s : c.sources) { low = std::min(low, s.is_dc ? s.value : std::min(s.low, s.high)); high = std::max(high, s.is_dc ? s.value : std::max(s.low, s.high)); }
        column.assign(c.nodes, -1);
        front_ready.assign(c.nodes, 0);
        level_work.assign(flow.levels, 0);
        level_longest.assign(flow.levels, 0);
    }

    double tolerance(double a, double b) const { return run.tolerance.rel * std::max(std::fabs(a), std::fabs(b)) + run.tolerance.volt; }

    void set_time(Lane& lane, size_t k, const Clock& clock) {
        lane.before = clock;
        lane.step = run.hooks.propose(run, lane.before);
        lane.h = lane.step.h;
        lane.time = lane.before.time + lane.step.h;
        run.hooks.formula(run, lane, Past{run, k});
        for (size_t s = 0; s < c.sources.size(); s++) lane.x[c.sources[s].node] = run.source_at(s, lane.time);
    }

    // Where the step control stands behind lane k.
    Clock behind(const Lane& lane, bool bounded) {
        Clock clock = lane.before;
        Bound bound{1e300, std::max(run.history.front().bound.second, lane.step.h)};
        if (bounded) bound = lane.bound;
        bound.first = std::max(bound.first, .91 * lane.step.h);
        bound.second = std::max(bound.second, .91 * lane.step.h);
        run.hooks.judge(run, clock, lane.step, bound);
        return clock;
    }

    bool finished() const {
        const double at = run.window.empty() ? run.clock.time : run.window.back().time;
        return at >= run.end * (1 - 1e-12) || nearly_equal(at, run.end);
    }

    void fill() {
        while ((int)run.window.size() < width && !finished()) {
            const Clock clock = run.window.empty() ? run.clock : behind(run.window.back(), side.back().bounded);
            Lane lane = run.make_lane();
            const Point& before = run.window.empty() ? run.history.front() : static_cast<const Point&>(run.window.back());
            lane.x = before.x;
            lane.device = before.device;
            run.window.push_back(std::move(lane));
            side.emplace_back();
            side.back().seen.resize(flow.blocks.size());
            side.back().valid.assign(c.devices.size(), 1);
            side.back().ready = front_ready;
            set_time(run.window.back(), run.window.size() - 1, clock);
        }
    }

    // One block at one step; everything it reads stands still. Returns the largest change of its nodes in tolerances.
    double solve(int b, size_t k) {
        const Block& block = flow.blocks[b];
        Lane& lane = run.window[k];
        Side& mine = side[k];
        const Past past{run, k};
        const int n = block.nodes.size();
        const double alpha = lane.formula.a;
        Vec before(n), history(n, 0);
        for (int j = 0; j < n; j++) { before[j] = lane.x[block.nodes[j]]; column[block.nodes[j]] = j; }
        for (int j = 1; j <= Formula::depth; j++) {
            const double q = lane.formula.q[j], i = lane.formula.i[j];
            if (q != 0 || i != 0) { const Point& p = past(j); for (int m = 0; m < n; m++) history[m] += q * p.Q[block.nodes[m]] + i * p.I[block.nodes[m]]; }
        }
        if (mine.seen[b].empty()) {                         // new here: along its own last move
            const Point &one = past(1), &two = past(2);
            const double slope = one.time > two.time ? (lane.time - one.time) / (one.time - two.time) : 0;
            for (int m : block.nodes) lane.x[m] = std::min(std::max(one.x[m] + slope * (one.x[m] - two.x[m]), std::min(low - .5, one.x[m])), std::max(high + .5, one.x[m]));
        }
        mine.seen[b].clear();
        for (int m : block.reads) mine.seen[b].push_back(lane.x[m]);
        double cost = 0;
        Sparse* large = n > 6 || block.mesh ? &factor_of(b) : nullptr;
        Ints late;
        std::vector<Linear> old;
        bool failed = false, renew = false;
        double last = 1e300;
        for (int iteration = 1;; iteration++) {
            late.clear(); points.clear(); old.clear();
            for (int i : block.devices) {
                const double* at = lane.device[i].model.at;
                std::array<double, 4> p;
                double move = 0;
                for (int q = 0; q < 4; q++) { p[q] = lane.x[c.devices[i].node[q]]; move = std::max(move, std::fabs(p[q] - at[q])); }
                const bool crossed = (p[0] >= p[2]) != (at[0] >= at[2]);        // the charges have a kink there
                if (mine.valid[i] && (budget ? rule.replays(curve[i], p.data(), at) : move <= replay && !crossed)) continue;
                if (budget) old.push_back(lane.device[i].model);
                late.push_back(i); points.push_back(p); mine.valid[i] = 1;
            }
            run.count.tests += block.devices.size();
            if (!late.empty()) run.evaluate_devices(lane, late, points);
            for (size_t j = 0; j < old.size(); j++) rule.learn(curve[late[j]], lane.device[late[j]].model, old[j]);
            together[((long)block.level << 40) | ((long)k << 20) | iteration] += late.size();
            if (large) entry.assign(large->rows.column.size(), 0); else A.assign(n * n, 0);
            y.assign(n, 0);
            for (int i : block.devices) {
                const Linear& m = lane.device[i].model;
                const int* node = c.devices[i].node;
                double d[4];
                for (int q = 0; q < 4; q++) d[q] = lane.x[node[q]] - m.at[q];
                for (int r = 0; r < 4; r++) {
                    const int row = column[node[r]];
                    if (row < 0) continue;
                    double f = m.f[r] + alpha * m.q[r];
                    for (int q = 0; q < 4; q++) {
                        const double slope = m.g[4 * r + q] + alpha * m.c[4 * r + q];
                        f += slope * d[q];
                        if (column[node[q]] >= 0) add(large, n, row, column[node[q]], slope);
                    }
                    y[row] -= f;
                }
            }
            auto two = [&](const TwoTerminal& e, double g) {
                const double i = g * (lane.x[e.a] - lane.x[e.b]);
                const int p = column[e.a], q = column[e.b];
                if (p >= 0) { y[p] -= i; add(large, n, p, p, g); if (q >= 0) add(large, n, p, q, -g); }
                if (q >= 0) { y[q] += i; add(large, n, q, q, g); if (p >= 0) add(large, n, q, p, -g); }
            };
            for (int i : block.resistors) two(c.resistors[i], 1 / c.resistors[i].value);
            for (int i : block.capacitors) two(c.capacitors[i], alpha * c.capacitors[i].value);
            for (int j = 0; j < n; j++) y[j] -= history[j];
            bool exact = true;                                  // solved with this iterate's own matrix
            long pairs = (long)n * n * n / 3 + 1, entries = (long)n * n + n;
            if (!large) {
                if (!solve_dense(n, A, y)) throw Broken{};
                run.count.factor_pairs += pairs; run.count.solve_entries += entries;
            } else {
                exact = false;
                const Counts was = run.count;
                if (!block.mesh || renew || large->factor.empty() || std::fabs(alpha / large->alpha - 1) > .3) {
                    large->lu.factor(entry, large->factor, run.count);
                    large->alpha = alpha;
                    exact = true;
                    if (block.mesh) run.count.notes["mesh_factors"]++;
                }
                if (block.mesh) run.count.notes["mesh_solves"]++;
                large->lu.solve(entry, large->factor, y, run.count);
                pairs = run.count.factor_pairs - was.factor_pairs;
                entries = (run.count.solve_entries - was.solve_entries) / 2 + (run.count.factor_entries - was.factor_entries) / 2;
            }
            cost += late.size() * evaluation_us + block.devices.size() * (.010 + 40 * .000125) + pairs * .00035 + entries * .0022 + .02;
            double worst = 0;
            for (int j = 0; j < n; j++) {
                const int m = block.nodes[j];
                if (!std::isfinite(y[j])) throw Broken{};
                worst = std::max(worst, std::fabs(y[j]) / tolerance(lane.x[m] + y[j], lane.x[m]));
                lane.x[m] += std::min(std::max(y[j], -.3), .3);
            }
            run.count.notes["block_iterations"]++;
            if (worst <= enough && (exact || worst <= .05 * enough || (iteration > 1 && worst <= .5 * last))) break;
            renew = !exact && iteration > 1 && worst > .5 * last;
            last = worst;
            if (iteration == 60) { run.count.notes["blocks_not_solved"]++; failed = true; break; }

        }
        // Its charges at the new point, along the same models.
        for (int j = 0; j < n; j++) y[j] = 0;
        for (int i : block.devices) {
            const Linear& m = lane.device[i].model;
            const int* node = c.devices[i].node;
            for (int r = 0; r < 4; r++) if (column[node[r]] >= 0) { double q = m.q[r]; for (int s = 0; s < 4; s++) q += m.c[4 * r + s] * (lane.x[node[s]] - m.at[s]); y[column[node[r]]] += q; }
        }
        for (int i : block.capacitors) {
            const auto& e = c.capacitors[i];
            const double q = e.value * (lane.x[e.a] - lane.x[e.b]);
            if (column[e.a] >= 0) y[column[e.a]] += q;
            if (column[e.b] >= 0) y[column[e.b]] -= q;
        }
        double change = failed ? 1e300 : 0, at = 0;
        const Vec& earlier = k ? side[k - 1].ready : front_ready;
        for (int j = 0; j < n; j++) {
            const int m = block.nodes[j];
            lane.Q[m] = y[j];
            lane.I[m] = alpha * y[j] + history[j];
            change = std::max(change, std::fabs(lane.x[m] - before[j]) / tolerance(lane.x[m], before[j]));
            at = std::max(at, std::max(earlier[m], mine.ready[m]));
            column[m] = -1;
        }
        for (int m : block.reads) at = std::max(at, mine.ready[m]);
        at += cost;
        for (int m : block.nodes) mine.ready[m] = at;
        path = std::max(path, at);
        work += cost;
        level_work[block.level] += cost;
        block_cost += cost;
        return change;
    }
    void jump_many(size_t k) {
        Lane& lane = run.window[k];
        Side& s = side[k];
        s.since++;
        s.trail.push_back(lane.x);
        const int m = mode;
        if ((int)s.trail.size() > m + 2) s.trail.erase(s.trail.begin());
        if ((int)s.trail.size() < m + 2 || !(s.moved < 30) || s.moved == 0) return;
        const std::vector<Vec>& x = s.trail;
        // min | d_m - sum of c_i (d_(i+1) - d_i) |, d_j = x_(j+1) - x_j, in tolerances
        Vec a(m * m, 0), y(m, 0);
        double all = 0;
        std::vector<double> f(m);
        for (int n : c.node_of) {
            const double by = 1 / tolerance(lane.x[n], lane.x[n]), d = (x[m + 1][n] - x[m][n]) * by;
            for (int i = 0; i < m; i++) f[i] = (x[i + 2][n] - 2 * x[i + 1][n] + x[i][n]) * by;
            for (int i = 0; i < m; i++) { y[i] += f[i] * d; for (int j = 0; j < m; j++) a[i * m + j] += f[i] * f[j]; }
            all += d * d;
        }
        Vec A2 = a, c2 = y;
        for (int i = 0; i < m; i++) A2[i * m + i] *= 1 + 1e-10;
        if (!solve_dense(m, A2, c2)) return;
        double left = all;
        for (int i = 0; i < m; i++) left -= c2[i] * y[i];
        if (!(left < leave * leave * all)) return;
        Vec move(c.nodes, 0);
        for (int n : c.node_of) { for (int i = 0; i < m; i++) move[n] -= c2[i] * (x[i + 2][n] - x[i + 1][n]); if (!(std::fabs(move[n]) < 1)) return; }
        for (int n : c.node_of) lane.x[n] += move[n];
        for (size_t b = 0; b < flow.blocks.size(); b++) {
            bool moved = false;
            for (int n : flow.blocks[b].nodes) moved = moved || std::fabs(move[n]) > still * tolerance(lane.x[n], lane.x[n]);
            if (moved && !s.seen[b].empty()) s.seen[b].assign(s.seen[b].size(), 1e300);
        }
        s.slow = s.before > 0 && s.before < 1e299 ? std::min(std::max(s.moved / s.before, .5), .99) : .9;
        s.moved = 1e300;
        s.since = 0;
        s.trail.assign(1, lane.x);
        run.count.notes["jumps"]++;
    }
    // One slow direction left in a step's sweeps: jump to where it ends.
    void jump(size_t k) {
        Lane& lane = run.window[k];
        Side& s = side[k];
        s.since++;
        if (s.was.empty()) { s.was = lane.x; return; }
        Vec d(c.nodes, 0);
        double both = 0, now = 0, old = 0;
        for (int n : c.node_of) {
            const double by = 1 / tolerance(lane.x[n], lane.x[n]);
            d[n] = lane.x[n] - s.was[n];
            now += d[n] * by * d[n] * by;
            if (!s.move.empty()) { both += d[n] * by * s.move[n] * by; old += s.move[n] * by * s.move[n] * by; }
        }
        const double r = old > 0 ? both / old : 0;
        if (s.move.empty() || !(both > line * std::sqrt(now * old)) || !(r > .3 && r < .995) || !(s.moved < 30)) { s.move = std::move(d); s.was = lane.x; return; }
        const double far = r / (1 - r);
        for (int n : c.node_of) lane.x[n] += far * d[n];
        for (size_t b = 0; b < flow.blocks.size(); b++) {
            bool moved = false;
            for (int n : flow.blocks[b].nodes) moved = moved || std::fabs(far * d[n]) > still * tolerance(lane.x[n], lane.x[n]);
            if (moved && !s.seen[b].empty()) s.seen[b].assign(s.seen[b].size(), 1e300);
        }
        s.moved = 1e300;                                     // no step passes on the sweep before a jump
        s.slow = r;
        s.since = 0;
        s.was = lane.x;
        s.move.clear();
        run.count.notes["jumps"]++;
    }
    double block_cost = 0;

    void sweep() {
        sweeps++;
        if (trace && sweeps > 1) {                              // the block that moved most in the sweep before, in the front step
            const Block& b = flow.blocks[std::max(traced.block, 0)];
            std::fprintf(stderr, "sweep %ld of the front step at %.4f ps: %.3g tolerances, block %d level %d, %zu unknowns%s, first node %s\n", (long)side[0].sweeps, run.window[0].time * 1e12, traced.change, traced.block, b.level,
                         b.nodes.size(), b.mesh ? ", mesh" : "", c.node_names[b.nodes[0]].c_str());
            traced = {0, -1};
            if (run.count.steps >= trace) std::_Exit(0);
        }
        run.count.rounds++;
        run.count.iterations += run.window.size();
        for (Side& s : side) { s.before = s.moved; s.moved = 0; s.sweeps++; }
        std::fill(level_work.begin(), level_work.end(), 0);
        std::fill(level_longest.begin(), level_longest.end(), 0);
        together.clear();
        for (size_t b = 0; b < flow.blocks.size(); b++) {
            const Block& block = flow.blocks[b];
            bool past_moved = false;
            block_cost = 0;
            for (size_t k = 0; k < run.window.size(); k++) {
                const Vec& seen = side[k].seen[b];
                bool dirty = past_moved || seen.empty();
                for (size_t j = 0; !dirty && j < block.reads.size(); j++) dirty = std::fabs(run.window[k].x[block.reads[j]] - seen[j]) > still * tolerance(seen[j], seen[j]);
                past_moved = false;
                if (!dirty) continue;
                const double change = solve(b, k);
                past_moved = change > still || side[k].sweeps == 1;
                side[k].moved = std::max(side[k].moved, change);
                if (trace && k == 0 && change > traced.change) traced = {change, (int)b};
            }
            level_longest[block.level] = std::max(level_longest[block.level], block_cost);
        }
        for (int l = 0; l < flow.levels; l++) {
            with_barriers += std::max(level_work[l] / 16, level_longest[l]) + .92;
            with_barriers_32 += std::max(level_work[l] / 32, level_longest[l]) + 1.3;
        }
        for (auto& [key, count] : together) { asked += count; blocks_of_eight += (count + 7) / 8; }
        for (size_t k = 0; k < run.window.size(); k++) bounds(k);
        if (mode) for (size_t k = 0; k < run.window.size(); k++) mode > 1 ? jump_many(k) : jump(k);
    }

    void bounds(size_t k) {
        Lane& lane = run.window[k];
        const Past past{run, k};
        for (size_t i = 0; i < c.devices.size(); i++) {
            const Linear& m = lane.device[i].model;
            double charge[4];
            for (int r = 0; r < 4; r++) { charge[r] = m.q[r]; for (int s = 0; s < 4; s++) charge[r] += m.c[4 * r + s] * (lane.x[c.devices[i].node[s]] - m.at[s]); }
            lane.charge[3 * i] = charge[1]; lane.charge[3 * i + 1] = charge[0]; lane.charge[3 * i + 2] = charge[3];
            for (int s = 0; s < 4; s++) lane.device[i].point[s] = lane.x[c.devices[i].node[s]];
        }
        for (size_t i = 0; i < c.capacitors.size(); i++) lane.charge[3 * c.devices.size() + i] = c.capacitors[i].value * (lane.x[c.capacitors[i].a] - lane.x[c.capacitors[i].b]);
        for (size_t s = 0; s < lane.charge.size(); s++) lane.current[s] = lane.formula.a * lane.charge[s];
        for (int j = 1; j <= Formula::depth; j++) {
            const double q = lane.formula.q[j], i = lane.formula.i[j];
            if (q != 0 || i != 0) { const Point& p = past(j); for (size_t s = 0; s < lane.charge.size(); s++) lane.current[s] += q * p.charge[s] + i * p.current[s]; }
        }
        run.hooks.bound(run, lane, past);
        side[k].bounded = true;
        work += .001 * lane.charge.size();
        with_barriers += .001 * lane.charge.size() / 16;
        with_barriers_32 += .001 * lane.charge.size() / 32;
    }

    // From lane `from` on the steps start at `clock`; the waveforms are read at their new times along the old ones.
    void move(size_t from, Clock clock) {
        std::vector<double> time{run.history.front().time};
        std::vector<Vec> old{run.history.front().x};
        for (const Lane& lane : run.window) { time.push_back(lane.time); old.push_back(lane.x); }
        for (size_t k = from; k < run.window.size(); k++) {
            Lane& lane = run.window[k];
            if (k > from) clock = behind(run.window[k - 1], false);
            if (clock.time >= run.end * (1 - 1e-12) || nearly_equal(clock.time, run.end)) { run.window.resize(k); side.resize(k); return; }
            const double was = lane.time, h = lane.h;
            const int order = lane.step.order;
            set_time(lane, k, clock);
            if (std::fabs(lane.time - was) <= 1e-9 * h && std::fabs(lane.h - h) <= 1e-9 * h && order == lane.step.order) continue;
            size_t j = 1;
            while (j + 1 < time.size() && time[j] < lane.time) j++;
            const double u = std::min((lane.time - time[j - 1]) / (time[j] - time[j - 1]), 1.);
            for (int m : c.node_of) lane.x[m] = old[j - 1][m] + u * (old[j][m] - old[j - 1][m]);
            for (Vec& seen : side[k].seen) if (!seen.empty()) seen.assign(seen.size(), 1e300);       // solve again, from these values
            side[k].moved = side[k].before = 1e300;
            side[k].was.clear(); side[k].move.clear(); side[k].trail.clear(); side[k].since = 2;
            side[k].bounded = false;
            run.count.notes["moved"]++;
        }
    }

    // Accept from the front; then see that every step behind still begins and ends where the rule wants it.
    void advance() {
        size_t done = 0;
        while (done < run.window.size()) {
            Lane& lane = run.window[done];
            if (!((by_rate ? side[done].left() : side[done].moved) <= settle || side[done].moved <= .1 * settle)) break;
            Clock clock = lane.before;
            const bool good = run.hooks.judge(run, clock, lane.step, lane.bound);
            run.clock = clock;
            if (!good) {
                run.count.rejected++;
                if (clock.next_step <= run.least_step) refuse("time step too small");
                retire(done);
                move(0, run.clock);
                return;
            }
            done++;
            if (done < run.window.size()) {
                if (!stands(run.window[done], clock)) { retire(done); move(0, run.clock); return; }
                run.hooks.propose(run, clock);                          // the state the step really starts from
                run.window[done].before = clock;
            }
        }
        retire(done);
        for (size_t k = 0; k + 1 < run.window.size(); k++) {
            if (!(side[k].moved <= 30)) return;                         // its bound says nothing yet
            const Lane& lane = run.window[k];
            Clock clock = lane.before;
            if (!run.hooks.judge(run, clock, lane.step, lane.bound)) { run.count.notes["shortened"]++; move(k, clock); return; }
            if (!stands(run.window[k + 1], clock)) { move(k + 1, clock); return; }
        }
    }
    bool stands(const Lane& next, Clock clock) {
        if (clock.time >= run.end * (1 - 1e-12) || nearly_equal(clock.time, run.end)) return false;
        const Step step = run.hooks.propose(run, clock);
        return std::fabs(step.h - next.step.h) <= 1e-6 * step.h && step.order == next.step.order && std::fabs(clock.time - next.before.time) <= 1e-6 * step.h;
    }

    void retire(size_t count) {
        for (size_t k = 0; k < count; k++) {
            Lane& lane = run.window[k];
            run.count.notes["sweeps_of_steps"] += side[k].sweeps;
            front_ready = side[k].ready;
            Point point = std::move(static_cast<Point&>(lane)), kept;
            point.order = lane.step.order;
            kept.time = point.time; kept.h = lane.step.h; kept.x = point.x; kept.order = lane.step.order;
            run.history.push_front(std::move(point));
            run.published.push_back(std::move(kept));
            run.count.steps++;
        }
        run.window.erase(run.window.begin(), run.window.begin() + count);
        side.erase(side.begin(), side.begin() + count);
        while (run.history.size() > 8) run.history.pop_back();
    }

    void go() {
        auto& notes = run.count.notes;
        notes["blocks"] = flow.blocks.size();
        notes["largest"] = flow.largest;
        notes["depth"] = flow.levels;
        notes["backward"] = flow.backward;
        notes["mesh"] = flow.mesh;
        std::map<int, int> sizes;                               // blocks of up to 1, 2, 4, 8 ... unknowns
        for (const Block& b : flow.blocks) { int up = 1; while (up < (int)b.nodes.size()) up *= 2; sizes[up]++; }
        for (auto [up, count] : sizes) notes["blocks_to_" + std::to_string(up)] = count;
        for (long guard = 0;; guard++) {
            fill();
            if (run.window.empty()) break;
            bool broken = false;
            try {
                sweep();
                if (run.count.steps >= break_at) throw Broken{};
            } catch (Broken) { broken = true; }
            if (broken || side[0].sweeps > most_sweeps) {                 // from the last step that settled, in full
                notes["whole_from_ps"] = run.history.front().time * 1e12;
                notes["whole_at_step"] = run.count.steps;
                whole_circuit_loop(run);
                break;
            }
            advance();
            if (guard > 200000) refuse("no end");
        }
        const double ms = 1e-3;
        notes["sweeps"] = sweeps;
        notes["sweeps_of_steps"] /= run.count.steps;
        notes["path_ms"] = path * ms;
        notes["ms_1"] = work * ms;
        notes["ms_16"] = (work / 16 + path) * ms;
        notes["ms_32"] = (work / 32 + path) * ms;
        notes["ms_16_barriers"] = with_barriers * ms;
        notes["ms_32_barriers"] = with_barriers_32 * ms;
        notes["fill"] = asked / std::max(1., 8. * blocks_of_eight);
    }
};

} // namespace

IDEA(relaxation, "ci-relax") {
    run.hooks.transient.replace(idea, [](Run& run) {
        // Its formulas are ngspice's, so the converged judge may follow it: that asks for a loop without a hook of its own.
        static std::function<void(Run&)> kept;
        kept = std::move(run.hooks.transient.call);
        run.hooks.transient.call = nullptr;
        Relaxation(run).go();
    });
}
