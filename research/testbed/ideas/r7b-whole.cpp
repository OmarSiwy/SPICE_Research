// idea: r7b-whole
// name: The whole transient at once, started from a ghost of the circuit
// changes: a cheap copy of the circuit runs first and gives the time grid and a waveform; then every device of every step is
//          evaluated on that waveform at once, and one linear solve over all of time corrects it. A step whose truncation test
//          fails on the corrected waveform is cut into pieces. Nothing of the ghost is left in the answer: it ends when
//          ngspice's Newton test holds at every step and every step passes ngspice's truncation test
// class: tolerance
// bench: tran
// hooks: window
// term: rounds
// options: ghost=1    1: every transistor a table of the real model made before the run; 2: the real model with its currents
//                     times `drive` (another corner of the same chip); 3: ngspice's own run (the bound); 4: yesterday's run of
//                     a session: the same circuit but for `edits` transistors of another width, whose waveform and whose
//                     devices' lines are still on the card (so only the resized ones are evaluated in the first round)
//          knots=0.1  volts between the table's knots;  drive=1.05;  tight=1: the ghost's truncation tolerance times this
//          cubic=1    0: the table is read by the line through its eight nearest knots
//          bend=0     1: the correction is not a linear solve but a run of the table circuit that carries, device by device and
//                     step by step, what the real model said more than the table, value and slope (space mapping)
//          rest=0     a device whose terminals moved by less than this many of ngspice's tolerances since it was last evaluated
//                     is not evaluated; its own line stands in at the new point
//          krylov=0   1: the solve over all of time by cg-couple (its options with it), which counts applications
//          wide=0     only so many steps behind the last final one are corrected in a round (0: all); the ones behind them keep
//                     the ghost's waveform, with carry=1 moved by what the last corrected step differs from it
//          uniform=0  as a share of the longest step: the ghost walks steps of this length and corners, tests nothing, and the time grid is read off
//                     its waveform afterwards with ngspice's rule: no step of the ghost waits for a decision of the whole circuit
//          oneway=0   1: the ghost solves each step once through the blocks in signal order; what couples back (gate to drain,
//                     cell to mesh) is taken from the visit before. visits=3: Newton visits a step, never more
//          near=30    a step is cut once its last update is under this many tolerances
//          say=0      1: a line a round on standard error
// kill: research/round7/b.md, section 3
// kill-if: False
// record: r5w-pred: at widths 8 and 16 the solution itself as the guess saves 1.2 to 1.8x of the rounds
#include "flow.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {

// A card's currents and charges over (drain, gate, source) to bulk, on a uniform grid, read by the cubic through four knots
// a direction (Catmull and Rom's: its slope is continuous).
struct Table {
    double low = 0, step = 0;
    int n = 0;
    std::vector<std::array<double, 8>> value;

    void make(const Card& card, double low_, double high, double knots) {
        n = (int)std::ceil((high - low_) / knots) + 3;          // one more knot on each side
        step = (high - low_) / (n - 3);
        low = low_ - step;
        std::vector<std::array<double, 4>> at(n * n * n);
        std::vector<std::array<double, 40>> out(at.size());
        for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) for (int k = 0; k < n; k++) at[(i * n + j) * n + k] = {low + i * step, low + j * step, low + k * step, 0};
        evaluate_points(card, at.size(), (const double(*)[4])at.data(), (double(*)[40])out.data());
        value.resize(at.size());
        for (size_t p = 0; p < at.size(); p++) for (int r = 0; r < 4; r++) { value[p][r] = out[p][r]; value[p][4 + r] = out[p][20 + r]; }
    }
    bool cubic = true;
    void finish(const double point[4], const double v[8], const double g[3][8], Linear& m) const {
        for (int r = 0; r < 4; r++) {
            m.at[r] = point[r];
            m.f[r] = v[r]; m.q[r] = v[4 + r];
            m.g[4 * r + 3] = m.c[4 * r + 3] = 0;
            for (int d = 0; d < 3; d++) { m.g[4 * r + d] = g[d][r]; m.c[4 * r + d] = g[d][4 + r]; m.g[4 * r + 3] -= g[d][r]; m.c[4 * r + 3] -= g[d][4 + r]; }
        }
    }
    // The eight knots around the point: 256 bytes in single precision, against 2 KB.
    void read_flat(const double point[4], Linear& m) const {
        int base[3];
        double u[3];
        for (int d = 0; d < 3; d++) {
            const double at = (point[d] - point[3] - low) / step;
            base[d] = std::min(std::max((int)std::floor(at), 0), n - 2);
            u[d] = at - base[d];
        }
        double v[8] = {}, g[3][8] = {};
        for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) for (int k = 0; k < 2; k++) {
            const auto& at = value[((base[0] + i) * n + base[1] + j) * n + base[2] + k];
            const double a = i ? u[0] : 1 - u[0], b = j ? u[1] : 1 - u[1], c = k ? u[2] : 1 - u[2], x = (i ? 1 : -1) / step, y = (j ? 1 : -1) / step, z = (k ? 1 : -1) / step;
            for (int r = 0; r < 8; r++) { v[r] += a * b * c * at[r]; g[0][r] += x * b * c * at[r]; g[1][r] += a * y * c * at[r]; g[2][r] += a * b * z * at[r]; }
        }
        finish(point, v, g, m);
    }
    void read(const double point[4], Linear& m) const {
        if (!cubic) return read_flat(point, m);
        int base[3];
        double w[3][4], s[3][4], beyond[3];
        for (int d = 0; d < 3; d++) {
            const double v = point[d] - point[3], first = low + step, last = low + (n - 2) * step, inside = std::min(std::max(v, first), last);
            beyond[d] = v - inside;
            const double u = (inside - low) / step;
            const int i = std::min(std::max((int)u, 1), n - 3);
            const double t = u - i, t2 = t * t, t3 = t2 * t;
            base[d] = i - 1;
            const double a[4] = {-.5 * t3 + t2 - .5 * t, 1.5 * t3 - 2.5 * t2 + 1, -1.5 * t3 + 2 * t2 + .5 * t, .5 * t3 - .5 * t2};
            const double b[4] = {-1.5 * t2 + 2 * t - .5, 4.5 * t2 - 5 * t, -4.5 * t2 + 4 * t + .5, 1.5 * t2 - t};
            for (int k = 0; k < 4; k++) { w[d][k] = a[k]; s[d][k] = b[k] / step; }
        }
        double v[8] = {}, g[3][8] = {};
        for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) for (int k = 0; k < 4; k++) {
            const auto& at = value[((base[0] + i) * n + base[1] + j) * n + base[2] + k];
            const double c = w[0][i] * w[1][j] * w[2][k], c0 = s[0][i] * w[1][j] * w[2][k], c1 = w[0][i] * s[1][j] * w[2][k], c2 = w[0][i] * w[1][j] * s[2][k];
            for (int r = 0; r < 8; r++) { v[r] += c * at[r]; g[0][r] += c0 * at[r]; g[1][r] += c1 * at[r]; g[2][r] += c2 * at[r]; }
        }
        for (int d = 0; d < 3; d++) for (int r = 0; r < 8; r++) v[r] += beyond[d] * g[d][r];
        finish(point, v, g, m);
    }
};

// The solves of a ghost that is walked block after block: whatever reads a later block is left out of the matrix.
struct OneWay : StaticLU {
    Ints later;                                                 // entries of the matrix that read a later block
    void factorised(const Run& run, const Flow& flow) {
        Ints place(run.circuit.nodes, 0);
        for (size_t b = 0; b < flow.blocks.size(); b++) for (int n : flow.blocks[b].nodes) place[n] = b;
        const Rows& rows = run.unknown_rows;
        for (int u = 0; u < rows.n; u++) for (int e = rows.start[u]; e < rows.start[u + 1]; e++)
            if (place[run.circuit.node_of[rows.column[e]]] > place[run.circuit.node_of[u]]) later.push_back(e);
    }
    bool factor(const Vec& values, Vec& factor, Counts& count) override {
        Vec kept = values;
        for (int e : later) kept[e] = 0;
        return StaticLU::factor(kept, factor, count);
    }
};

// A waveform at any time: the cubic through four points around, none of them behind a corner of a source.
struct Wave {
    std::vector<double> time;
    std::vector<const Vec*> x;
    Vec corners;
    void at(double t, Vec& out) const {
        const int n = time.size();
        int k = std::lower_bound(time.begin(), time.end(), t) - time.begin();       // time[k-1] < t <= time[k]
        k = std::min(std::max(k, 1), n - 1);
        int from = k - 1, to = k;
        auto corner = [&](int i) { auto c = std::lower_bound(corners.begin(), corners.end(), time[i] - 1e-17); return c != corners.end() && std::fabs(*c - time[i]) < 1e-17; };
        for (int more = 0; more < 2; more++) {
            if (to - from >= 3) break;
            if (from > 0 && !corner(from)) from--;
            if (to - from >= 3) break;
            if (to < n - 1 && !corner(to)) to++;
        }
        std::fill(out.begin(), out.end(), 0);
        for (int a = from; a <= to; a++) {
            double w = 1;
            for (int b = from; b <= to; b++) if (a != b) w *= (t - time[b]) / (time[a] - time[b]);
            for (size_t i = 0; i < out.size(); i++) out[i] += w * (*x[a])[i];
        }
    }
};

struct Moment { double time, h; int order; Vec x; std::vector<DeviceState> device; bool met = false, fresh = true; Vec guess = {}; };

void volts_of(const Circuit& c, const Vec& x, size_t i, double out[4]) { for (int k = 0; k < 4; k++) out[k] = x[c.devices[i].node[k]]; }

struct Whole {
    Run& run;
    std::string idea;
    std::vector<Table> tables;
    std::vector<Moment> steps;
    std::vector<char> edited;
    double low = 0, high = 0;
    int ghost, bend, say;
    long inner = 0, stuck = 0;
    size_t from = 0;                                            // the first step that is not final; all before it are left alone
    std::deque<Point> solved;                                   // the points of the last solve, newest first
    std::deque<Point> behind;                                   // the final points a solve starts from, newest first
    size_t upto = 0;                                            // steps corrected this round: those before this one

    void like(Run& twin) const {
        twin.circuit = run.circuit;
        ngspice_hooks(twin);
        twin.tolerance = run.tolerance;
        twin.options = {{"longest_step_scale", std::to_string(run.option("longest_step_scale", 1))}};
        if (run.option("klu", 0)) twin.options["klu"] = "1";
    }
    void make_tables() {
        const double span = high - low, margin = .3;
        tables.resize(run.circuit.cards.size());
        size_t knots = 0;
        for (size_t k = 0; k < tables.size(); k++) {
            const bool p = run.circuit.cards[k].sign < 0;
            tables[k].cubic = run.option("cubic", 1);
            tables[k].make(run.circuit.cards[k], p ? -span - margin : -margin, p ? margin : span + margin, run.option("knots", .1));
            knots += tables[k].value.size();
        }
        run.count.notes["table_knots"] = knots;
    }
    void ghost_run(const Vec& start) {
        Run g;
        like(g);
        g.tolerance.truncation *= run.option("tight", 1);
        const double drive = run.option("drive", 1.05);
        auto from_table = [this](Run& r, Lane& lane) {
            std::array<double, 4> point;
            for (size_t i = 0; i < r.circuit.devices.size(); i++) {
                r.device_point(lane, i, point);
                std::copy(point.begin(), point.end(), lane.device[i].point);
                tables[r.circuit.devices[i].card].read(point.data(), lane.device[i].model);
            }
        };
        const double uniform = ghost == 1 ? run.option("uniform", 0) * run.longest_step : 0;      // the other ghosts are whole runs
        const int visits = run.option("visits", 3);
        if (uniform > 0) {
            g.hooks.propose.replace(idea, [=](Run& r, Clock& c) {
                auto next = std::upper_bound(r.breakpoints.begin(), r.breakpoints.end(), c.time + r.breakpoint_gap);
                const double corner = next == r.breakpoints.end() ? r.end : *next;
                const bool on = next != r.breakpoints.begin() && std::fabs(c.time - *(next - 1)) <= r.breakpoint_gap;
                double h = corner - c.time;
                if (h > uniform) h /= std::ceil(h / uniform - 1e-9);
                c.next_step = h;
                return Step{h, on || c.first ? 1 : 2, 1, Limit::cap};
            });
            g.hooks.judge.replace(idea, [](Run&, Clock& c, const Step& step, const Bound&) { c.time += step.h; c.first = false; return true; });
            g.hooks.bound.replace(idea, [](Run&, Lane&, const Past&) {});
        }
        std::shared_ptr<OneWay> oneway;
        if (ghost == 1 && run.option("oneway", 0)) {
            const Flow flow = signal_flow(run.circuit, run.option("merge", 16), run.option("rail", 128));
            auto& n = run.count.notes;
            n["ghost_levels"] = flow.levels; n["ghost_largest"] = flow.largest; n["ghost_blocks"] = flow.blocks.size(); n["ghost_mesh"] = flow.mesh; n["ghost_backward"] = flow.backward;
            oneway = std::make_shared<OneWay>();
            g.install_solver(idea, oneway);
            g.hooks.accept.wrap([=](auto inside) { return [=](Run& r, Lane& lane) { const Answer a = inside(r, lane); return a == Answer::accept || lane.iterations >= visits ? Answer::accept : a; }; });
            g.prepare();
            oneway->factorised(g, flow);
        }
        if (ghost == 4) {                                           // resized: spread over the circuit, each to another card of its kind
            const int count = g.circuit.devices.size(), edits = run.option("edits", 1);
            edited.assign(count, 0);
            for (int e = 0; e < edits; e++) for (int i = (2L * e + 1) * count / (2 * edits), tried = 0; tried < count; tried++, i = (i + 1) % count) {
                Device& d = g.circuit.devices[i];
                int other = -1;
                for (size_t k = 0; k < g.circuit.cards.size(); k++) if ((int)k != d.card && g.circuit.cards[k].sign == g.circuit.cards[d.card].sign) other = k;
                if (other < 0 || edited[i]) continue;
                d.card = other; edited[i] = 1;
                run.count.notes["edited"]++;
                break;
            }
        }
        if (ghost == 1) g.hooks.evaluate.replace(idea, from_table);
        if (ghost == 2) g.hooks.evaluate.wrap([=](auto inside) { return [=](Run& r, Lane& lane) {
            inside(r, lane);
            for (DeviceState& d : lane.device) { for (double& v : d.model.f) v *= drive; for (double& v : d.model.g) v *= drive; }
        }; });
        g.hooks.transient.replace(idea, [&](Run& r) {              // the charges before the first step are the ghost's own
            r.hooks.transient.call = nullptr;
            Lane lane = r.make_lane();
            static_cast<Point&>(lane) = r.history.front();
            r.hooks.evaluate(r, lane);
            r.hooks.assemble(r, lane);
            std::fill(lane.I.begin(), lane.I.end(), 0);
            const Point first = lane;
            r.history.assign(6, first);
            whole_circuit_loop(r);
        });
        if (!oneway) g.prepare();
        run_transient(g, start);
        run.count.notes["ghost_walked"] = g.count.steps;
        run.count.notes["ghost_walk"] = g.count.iterations;
        if (uniform > 0) read_grid(g, start, from_table);
        for (const Point& p : g.published) steps.push_back({p.time, p.h, p.order, p.x, {}, false, true});
        run.count.notes["ghost_steps"] = g.count.steps;
        run.count.notes["ghost_rejected"] = g.count.rejected;
        run.count.notes["ghost_iterations"] = g.count.iterations;
    }
    // ngspice's step rule on a known waveform: replaces g's points by those the rule would have taken.
    template <class F> void read_grid(Run& g, const Vec& start, F from_table) {
        Wave wave;
        wave.time.push_back(0); wave.x.push_back(&start);
        for (const Point& p : g.published) { wave.time.push_back(p.time); wave.x.push_back(&p.x); }
        wave.corners = g.breakpoints;
        Run r;
        like(r);
        r.tolerance.truncation *= run.option("tight", 1);
        r.hooks.evaluate.replace(idea, from_table);
        r.hooks.couple.replace(idea, [](Run& r, std::vector<Vec>& dx) { dx.assign(r.window.size(), Vec(r.circuit.unknowns, 0)); });
        r.hooks.predict.replace(idea, [&](Run& r, Lane& lane, const Past&) {
            wave.at(lane.time, lane.x);
            for (size_t s = 0; s < r.circuit.sources.size(); s++) lane.x[r.circuit.sources[s].node] = r.source_at(s, lane.time);
            for (size_t i = 0; i < lane.device.size(); i++) volts_of(r.circuit, lane.x, i, lane.device[i].point);
        });
        r.hooks.accept.replace(idea, [](Run&, Lane&) { return Answer::accept; });
        r.hooks.transient.replace(idea, [&](Run& r) {
            r.hooks.transient.call = nullptr;
            Lane lane = r.make_lane();
            static_cast<Point&>(lane) = r.history.front();
            r.hooks.evaluate(r, lane);
            r.hooks.assemble(r, lane);
            const Point first = lane;
            r.history.assign(6, first);
            whole_circuit_loop(r);
        });
        r.prepare();
        run_transient(r, start);
        std::vector<Point> read = std::move(r.published);
        g.count.steps = r.count.steps; g.count.rejected = r.count.rejected;
        g.published = std::move(read);
    }
    void stand(Moment& m) {                                        // the devices stand at the guess: nothing is limited against a neighbour in time
        m.device.resize(run.circuit.devices.size());
        for (size_t i = 0; i < m.device.size(); i++) volts_of(run.circuit, m.x, i, m.device[i].point);
        m.fresh = false;
    }
    // Every device of every step that is not final, on the waveform as it is.
    std::vector<char> evaluate() {
        std::vector<char> limited(steps.size(), 0);
        const size_t count = run.circuit.devices.size();
        const double rest = run.option("rest", 0);
        Ints all(count), some;
        for (size_t i = 0; i < count; i++) all[i] = i;
        std::vector<std::array<double, 4>> points(count);
        Lane lane = run.make_lane();
        for (size_t k = 0; k < upto; k++) {
            if (steps[k].met) continue;
            const bool first = steps[k].fresh;
            if (first) stand(steps[k]);
            lane.x = steps[k].x;
            std::swap(lane.device, steps[k].device);
            lane.limited = lane.values_only = false;
            some.clear();
            std::vector<std::array<double, 4>> there;
            for (size_t i = 0; i < count; i++) {
                run.device_point(lane, i, points[i]);
                double moved = first ? 1 : 0;
                for (int d = 0; d < 4; d++) moved = std::max(moved, std::fabs(points[i][d] - lane.device[i].point[d]) / (run.tolerance.rel * std::fabs(points[i][d]) + run.tolerance.volt));
                if (moved >= 1) run.count.notes["awake"]++;
                if (moved >= .1) run.count.notes["awake_tenth"]++;
                if (rest > 0 && moved >= rest) { some.push_back(i); there.push_back(points[i]); }
            }
            const long before = run.count.evaluations;
            if (rest > 0) run.evaluate_devices(lane, some, there); else run.evaluate_devices(lane, all, points);
            if (first && ghost == 4) run.count.evaluations = before + std::count(edited.begin(), edited.end(), 1);
            limited[k] = lane.limited;
            std::swap(lane.device, steps[k].device);
            run.count.iterations++;
        }
        return limited;
    }
    // One solve over all of time: of the devices' lines, or of the tables bent to agree with them in value and slope.
    void correct(const Vec& start, std::vector<Vec>& x, std::vector<Bound>& bounds) {
        Run t;
        like(t);
        if (upto < steps.size()) {                                  // ends early, with the longest step it would have had
            t.circuit.analysis.end = steps[upto - 1].time;
            t.options["longest_step_scale"] = std::to_string(run.longest_step / std::min(t.circuit.analysis.print_step, t.circuit.analysis.end / 50));
        }
        const bool krylov = run.option("krylov", 0) && !bend;
        Vec ends;
        for (size_t k = 0; k < upto; k++) ends.push_back(steps[k].time);
        auto step_after = [&](double time) {
            size_t i = std::upper_bound(ends.begin(), ends.end(), time) - ends.begin();
            while (i + 1 < ends.size() && ends[i] - time < 1e-3 * steps[i].h) i++;
            return std::min(i, ends.size() - 1);
        };
        const Bound none;
        for (size_t k = 0; k < from; k++) { x.push_back(steps[k].x); bounds.push_back(none); }
        std::vector<Linear> base;
        size_t base_of = SIZE_MAX;
        t.hooks.propose.replace(idea, [&](Run& r, Clock& c) {
            const size_t at = step_after(c.time);
            const Moment& m = steps[at];
            c.next_step = at + 1 == upto ? std::max(m.h, r.end - c.time) : m.h;
            return Step{c.next_step, m.order, 1, Limit::cap};
        });
        t.hooks.judge.replace(idea, [&](Run&, Clock& c, const Step& step, const Bound& b) {
            if (c.first) { c.first = false; bounds.push_back({}); } else bounds.push_back(b);
            c.time += step.h;
            return true;
        });
        t.hooks.predict.replace(idea, [&](Run& r, Lane& lane, const Past&) {
            lane.x = steps[from + lane.id].x;
            for (size_t i = 0; i < lane.device.size(); i++) volts_of(r.circuit, lane.x, i, lane.device[i].point);
        });
        t.hooks.evaluate.replace(idea, [&](Run& r, Lane& lane) {
            const size_t at = from + lane.id;
            const std::vector<DeviceState>& real = steps[at].device;
            if (!bend) {
                for (size_t i = 0; i < real.size(); i++) { lane.device[i].model = real[i].model; volts_of(r.circuit, lane.x, i, lane.device[i].point); }
                return;
            }
            if (base_of != at) { base.resize(real.size()); for (size_t i = 0; i < real.size(); i++) tables[r.circuit.devices[i].card].read(real[i].model.at, base[i]); base_of = at; }
            std::array<double, 4> point;
            for (size_t i = 0; i < real.size(); i++) {
                r.device_point(lane, i, point);
                Linear m;
                tables[r.circuit.devices[i].card].read(point.data(), m);
                const Linear &a = real[i].model, &b = base[i];
                for (int q = 0; q < 4; q++) {
                    m.f[q] += a.f[q] - b.f[q]; m.q[q] += a.q[q] - b.q[q];
                    for (int d = 0; d < 4; d++) { const double move = point[d] - a.at[d]; m.f[q] += (a.g[4 * q + d] - b.g[4 * q + d]) * move; m.q[q] += (a.c[4 * q + d] - b.c[4 * q + d]) * move; }
                }
                for (int e = 0; e < 16; e++) { m.g[e] += a.g[e] - b.g[e]; m.c[e] += a.c[e] - b.c[e]; }
                lane.device[i].model = m;
                std::copy(point.begin(), point.end(), lane.device[i].point);
            }
        });
        t.hooks.accept.replace(idea, [&](Run&, Lane& lane) {
            inner++;
            if (!bend) return lane.iterations >= 2 ? Answer::accept : Answer::iterate;
            if (lane.iterations > 60) { stuck++; return Answer::accept; }
            return lane.iterations >= 2 && !lane.limited && lane.worst <= .1 ? Answer::accept : Answer::iterate;
        });
        if (krylov) {
            for (const auto& o : run.options) t.options[o.first] = o.second;
            t.hooks.window.replace(idea, [&](Run&) { return (int)upto; });
            t.hooks.next_clock.replace(idea, [](Run& r) { if (r.window.empty()) return r.clock; Clock c; c.time = r.window.back().time; c.first = false; return c; });
            for (IdeaEntry& e : ideas()) if (e.id == "cg-couple") e.install(t, e.id);
            auto calls = std::make_shared<int>(0);
            t.hooks.couple.wrap([=](auto inside) { return [=](Run& r, std::vector<Vec>& dx) {
                if (++*calls == 1) inside(r, dx); else dx.assign(r.window.size(), Vec(r.circuit.unknowns, 0));
            }; });
        }
        if (from > 0) t.hooks.transient.replace(idea, [&](Run& r) {
            r.hooks.transient.call = nullptr;
            r.history = behind;
            r.clock.time = behind.front().time;
            r.clock.first = false;
            whole_circuit_loop(r);
        });
        t.prepare();
        run_transient(t, start);
        solved = std::move(t.history);
        if (krylov) {
            run.count.notes["applications"] += t.count.notes["applications"];
            run.count.notes["step_applications"] += t.count.notes["applications"] * (upto - from);
            for (const char* name : {"blocks", "largest_block", "rail_unknowns", "given_up"}) if (t.count.notes.count(name)) run.count.notes[name] = t.count.notes[name];
            if (say) std::fprintf(stderr, "  %g applications\n", t.count.notes["applications"]);
        }
        for (Point& p : t.published) x.push_back(std::move(p.x));
    }
    void solve(const Vec& start) {
        for (const Source& s : run.circuit.sources) {
            low = std::min(low, s.is_dc ? s.value : std::min(s.low, s.high));
            high = std::max(high, s.is_dc ? s.value : std::max(s.low, s.high));
        }
        if (ghost == 1 || bend) make_tables();
        ghost_run(start);
        if (say) std::fprintf(stderr, "ghost: %g steps, %g rejected, %g iterations\n", run.count.notes["ghost_steps"], run.count.notes["ghost_rejected"], run.count.notes["ghost_iterations"]);
        std::vector<Point> guess;
        for (const Moment& m : steps) { Point p; p.time = m.time; p.h = m.h; p.x = m.x; guess.push_back(p); }
        const double near = run.option("near", 30);
        size_t upto_solved = 0;
        const size_t wide = run.option("wide", 0);
        const bool carry = run.option("carry", 1) && wide > 0;
        if (carry) for (Moment& m : steps) m.guess = m.x;
        for (int round = 1;; round++) {
            if (round > run.option("most", wide ? 4000 : 60)) refuse("r7b-whole: no end after 40 rounds");
            const size_t final = std::find_if(steps.begin(), steps.end(), [](const Moment& m) { return !m.met; }) - steps.begin();
            const size_t before = upto;
            if (final > from && !bend && run.option("krylov", 0)) {                           // newly final: the solve before ends at step upto - 1
                const size_t skip = upto_solved - final;
                behind.assign(solved.begin() + skip, solved.begin() + std::min(solved.size(), skip + 8));
                from = final;
            }
            upto = wide > 0 ? std::min(steps.size(), final + wide) : steps.size();
            if (carry && before > 0 && before < upto) {
                Vec move = steps[before - 1].x;
                for (size_t n = 0; n < move.size(); n++) move[n] -= steps[before - 1].guess[n];
                for (size_t k = before; k < upto; k++) for (int n : run.circuit.node_of) steps[k].x[n] = steps[k].guess[n] + move[n];
            }
            const std::vector<char> limited = evaluate();
            std::vector<Vec> x;
            std::vector<Bound> bounds;
            correct(start, x, bounds);
            run.count.rounds++;
            const Tolerances& tol = run.tolerance;
            size_t open = 0, cut = 0;
            Vec worst(steps.size(), 0);
            double largest = 0;
            bool so_far = true;
            std::vector<Moment> next;
            for (size_t k = 0; k < steps.size(); k++) {
                Moment& m = steps[k];
                if (k >= upto) { open++; so_far = false; next.push_back(std::move(m)); continue; }
                for (size_t n = 1; n < m.x.size(); n++) {
                    const double move = std::fabs(x[k][n] - m.x[n]);
                    largest = std::max(largest, move);
                    worst[k] = std::max(worst[k], move / (tol.rel * std::max(std::fabs(x[k][n]), std::fabs(m.x[n])) + tol.volt));
                }
                const bool good = worst[k] <= 1 && !limited[k];
                open += !good;
                for (int n : run.circuit.node_of) x[k][n] = std::min(std::max(x[k][n], 2 * low - high), 2 * high - low);
                const double bound = bounds[k].at(m.order);
                if (worst[k] < near && bound <= .9 * m.h) {
                    const int pieces = std::min(4, std::max(2, (int)std::ceil(m.h / (.95 * bound))));
                    const Vec from = k ? x[k - 1] : start;
                    for (int p = 1; p <= pieces; p++) {
                        Moment piece{m.time - m.h * (pieces - p) / pieces, m.h / pieces, p == 1 ? m.order : 2, x[k], {}, false, true};
                        for (size_t n = 0; n < from.size(); n++) piece.x[n] = from[n] + (x[k][n] - from[n]) * p / pieces;
                        if (carry) piece.guess = piece.x;
                        next.push_back(std::move(piece));
                    }
                    cut += pieces - 1;
                    so_far = false;
                    continue;
                }
                so_far = so_far && good;
                m.met = so_far;                                     // final: it and all before it
                m.x = std::move(x[k]);
                next.push_back(std::move(m));
            }
            if (say) {
                Vec sorted = worst;
                std::sort(sorted.begin(), sorted.end());
                std::fprintf(stderr, "round %d: %zu steps, %zu open, %zu more by cuts, largest update %.3g V, worst over tolerance %.3g, median %.3g\n", round, steps.size(), open, cut, largest, sorted.back(), sorted[sorted.size() / 2]);
            }
            run.count.notes["cuts"] += cut;
            steps = std::move(next);
            upto_solved = upto;
            upto += cut;
            if (!open && !cut) break;
        }
        // How far the ghost was, at its own times.
        double far = 0, sum = 0, many = 0;
        size_t k = 0;
        for (const Point& p : guess) {
            while (k + 1 < steps.size() && steps[k].time < p.time * (1 - 1e-9)) k++;
            for (size_t n = 1; n < p.x.size(); n++) { const double d = std::fabs(p.x[n] - steps[k].x[n]); far = std::max(far, d); sum += d * d; many++; }
        }
        run.count.notes["ghost_worst"] = far;
        run.count.notes["ghost_rms"] = std::sqrt(sum / many);
        run.count.notes["inner"] = inner;
        run.count.notes["stuck"] = stuck;
        for (const Moment& m : steps) { Point p; p.time = m.time; p.h = m.h; p.order = m.order; p.x = m.x; run.published.push_back(std::move(p)); run.count.steps++; }
        run.clock.time = run.end;
    }
};

} // namespace

IDEA(whole, "r7b-whole") {
    const int ghost = run.option("ghost", 1), bend = run.option("bend", 0), say = run.option("say", 0);
    run.hooks.window.replace(idea, [=](Run& run) {
        if (run.published.empty()) {
            Whole w{run, idea, {}, {}, {}, 0, 0, ghost, bend, say};
            const Vec start = run.history.front().x;
            w.solve(start);
        }
        return 1;
    });
}
