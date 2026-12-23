// idea: r7a-own
// name: Every wire net on its own step, as a program to be timed
// changes: what r7a-clocks changes, by the same rules, written for one core: an element's currents, charges and part of the
//          balance are made once an iterate and kept; the matrix's places once for a set of rows; the thinned factor once a
//          tick, nets that join later are swept by their diagonal
// class: accuracy
// bench: tran
// hooks: transient
// term: evaluations, factor, solve, assembly, bound
// options: as r7a-clocks: tau=5e-4, wake=0.5, foresee=1.5, longest=8, edge=0.02, least=8, reject=3, settle=1e-3, third=3,
//          cut=0.001, linear=1e-4 and slack=1e-6 V (where a solve stops); clock=1: cycles by part; points=1 (written to each of ngspice's longest steps; 4 as r7a-clocks)
// kill: research/round7/a/B.md, Line of the program
// record: research/round7/a/B.md, Result: FAILED, 1.2 times A's loop on digital_pll_use
#include "../engine/budget.hpp"
#include "../engine/sparse_factor.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <functional>
#include <immintrin.h>
#include <memory>
#include <x86intrin.h>

namespace {

template <class T> inline void fetch(const T& what, int from = 0, int to = sizeof(T)) { for (int k = from; k < to; k += 64) _mm_prefetch((const char*)&what + k, _MM_HINT_T0); }

typedef int64_t Tick;

struct Meter {                                          // cycles by part, exclusive of the parts inside
    double spent[16] = {};
    int at = 0;
    unsigned long long since = __rdtsc();
    int turn(int to) { const unsigned long long t = __rdtsc(); spent[at] += t - since; since = t; const int was = at; at = to; return was; }
};
Meter meter;
struct In { int was; explicit In(int part) : was(meter.turn(part)) {} ~In() { meter.turn(was); } };
enum { OTHER, SCAN, TAKE, CATCH, TEST, EVALUATE, READ, ASSEMBLE, FACTOR, SWEEP, PRODUCT, WEIGH, LENGTH, KEEP, WRITE, PARTS };
const char* const PART[PARTS] = {"other", "scan", "take", "catch", "test", "evaluate", "read", "assemble", "factor", "sweep", "product", "weigh", "length", "keep", "write"};

struct Knot { double t, x; bool corner; double d1 = 0, d2 = 0, t1 = 0; int order = 0; };

// y = f + G (v - at), row major.
inline __m256d along_rows(const double* f, const double* g, __m256d d) {
    const __m256d a = _mm256_mul_pd(_mm256_loadu_pd(g), d), b = _mm256_mul_pd(_mm256_loadu_pd(g + 4), d), c = _mm256_mul_pd(_mm256_loadu_pd(g + 8), d), e = _mm256_mul_pd(_mm256_loadu_pd(g + 12), d);
    const __m256d ab = _mm256_hadd_pd(a, b), ce = _mm256_hadd_pd(c, e);
    const __m256d sum = _mm256_add_pd(_mm256_permute2f128_pd(ab, ce, 0x21), _mm256_blend_pd(ab, ce, 0b1100));
    return f ? _mm256_add_pd(_mm256_loadu_pd(f), sum) : sum;
}

// SparseLU's factor without its queue: what lies before the diagonal is a sorted list, and it is short.
struct Thin {
    int n = 0;
    Ints step_of, lower_start, lower, upper_start, upper;
    std::vector<float> lower_value, upper_value, inverse, w;
    Vec work, pivots;
    Ints mark, next, above;
    bool factor(const Rows& rows, const double* values, const Ints& order, double cut) {
        n = rows.n;
        step_of.resize(n); inverse.resize(n); w.resize(n); work.resize(n); pivots.resize(n); mark.assign(n, -1); next.resize(n + 1); above.resize(n);
        lower_start.resize(n + 1); upper_start.resize(n + 1);
        for (int k = 0; k < n; k++) step_of[order[k]] = k;
        const size_t room = 16 * (size_t)n + 4096;
        if (lower.size() < room) { lower.resize(room); lower_value.resize(room); upper.resize(room); upper_value.resize(room); }
        int nl = 0, nu = 0;
        lower_start[0] = upper_start[0] = 0;
        for (int i = 0; i < n; i++) {
            int first = i, count = 0;                   // `i` ends the list
            mark[i] = i; work[i] = 0;
            const int u = order[i];
            for (int p = rows.start[u]; p < rows.start[u + 1]; p++) {
                const int j = step_of[rows.column[p]];
                if (mark[j] == i) { work[j] += values[p]; continue; }
                mark[j] = i; work[j] = values[p];
                if (j > i) { above[count++] = j; continue; }
                if (j < first) { next[j] = first; first = j; }
                else { int k = first; while (next[k] < j) k = next[k]; next[j] = next[k]; next[k] = j; }
            }
            for (int k = first; k < i; k = next[k]) {
                const double l = work[k] * pivots[k];
                if (std::fabs(l) < cut) continue;
                if (nl + 1 >= (int)lower.size()) { lower.resize(2 * nl + 64); lower_value.resize(2 * nl + 64); }
                lower[nl] = k; lower_value[nl++] = float(l);
                int at = k;
                for (int p = upper_start[k]; p < upper_start[k + 1]; p++) {
                    const int j = upper[p];
                    const double v = l * upper_value[p];
                    if (mark[j] == i) { work[j] -= v; continue; }
                    mark[j] = i; work[j] = -v;
                    if (j > i) { above[count++] = j; continue; }
                    if (at > j) at = k;
                    while (next[at] < j) at = next[at];
                    next[j] = next[at]; next[at] = j; at = j;
                }
            }
            const double pivot = work[i], least = cut * std::fabs(pivot);
            double largest = std::fabs(pivot);
            if (nu + count >= (int)upper.size()) { upper.resize(2 * nu + n + 64); upper_value.resize(2 * nu + n + 64); }
            for (int k = 0; k < count; k++) { const double v = work[above[k]]; largest = std::max(largest, std::fabs(v)); if (std::fabs(v) >= least && v != 0) { upper[nu] = above[k]; upper_value[nu++] = float(v); } }
            if (!std::isfinite(pivot) || !(std::fabs(pivot) > 1e-3 * largest)) return false;
            pivots[i] = 1 / pivot; inverse[i] = float(1 / pivot);
            lower_start[i + 1] = nl; upper_start[i + 1] = nu;
        }
        return true;
    }
    void solve(double* y) {
        for (int i = 0; i < n; i++) w[step_of[i]] = float(y[i]);
        for (int i = 0; i < n; i++) { float t = w[i]; for (int p = lower_start[i]; p < lower_start[i + 1]; p++) t -= lower_value[p] * w[lower[p]]; w[i] = t; }
        for (int i = n - 1; i >= 0; i--) { float t = w[i]; for (int p = upper_start[i]; p < upper_start[i + 1]; p++) t -= upper_value[p] * w[upper[p]]; w[i] = t * inverse[i]; }
        for (int i = 0; i < n; i++) y[i] = w[step_of[i]];
    }
};

struct Own {
    Run& run;
    const Circuit& c;
    const double tau, longest, wake, foresee, reject, settle, cut, edge, linear, slack, third, damping = 1. / 16, floor_length, least_length;
    const int damp = 2, ramp = 16, most_unit = 64, late_solves = 2;
    static const int fine = 1024;

    // Four terminals of a transistor, or two of a wire. `through`: the static charge up to `seen`; base, rate, beyond: what the
    // node there expects of it since the node's own solve (a mesh: since the element's last word, `from`).
    struct Four { double through[4], through0[4], current[4], current0[4], older[4], older0[4], base[4], rate[4], beyond[4], self[4]; double from, seen, seen0, step, step0; int node[4]; int slot[16]; unsigned same; int damped; bool meshed; };
    struct Wire { double g, through, through0, current, current0, older, older0, base[2], rate[2], beyond[2], seen, seen0, step, step0; int node[2]; int slot[4]; int damped; };
    struct Cap { double farads, base[2], rate[2], beyond[2]; int node[2]; int slot[4]; };
    // At the present iterate.
    struct Read { double i[4], q[4], part[4], h, w; long phase; };
    std::vector<Four> four; std::vector<Wire> wire; std::vector<Cap> cap;
    struct ReadWire { double i, part, h, w; long phase; };
    std::vector<Read> read4; std::vector<ReadWire> read2;
    struct Lists { Ints node, four, wire, cap, unit; };
    Lists in, aside;                                    // of this tick; of a tick that waits while others catch up
    std::vector<Ints> fours_at, wires_at, caps_at;      // by node; a mesh's without its transistors
    std::vector<Ints> all_fours_at;

    Lane lane;
    double* x = nullptr;
    std::vector<Curve> curve;
    ReplayBudget rule;

    struct Way { double t = 0, x = 0, d1 = 0, d2 = 0, t1 = 0; int points = 1, order = 0; };
    std::vector<Way> way;
    std::vector<std::vector<Knot>> knots;
    Vec debt, start_charge, since, imbalance, held_c, held_g, held_w, trial, slopes;
    Vec sum0, sum1, sums, off0, off1;
    std::vector<char> mesh, touched, fixed;             // by node; fixed: ground or a source
    Ints unit_of, moving, next_order, touched_nodes;
    std::vector<long> placed, sloped;                   // by node: the phase in which x, slope were set
    std::vector<char> seen4, seen_wire, seen_cap;       // on the list
    std::vector<Ints> unit;
    std::vector<char> hangs, in_unit, caught;
    std::vector<Tick> due;
    Vec want, net_c, net_g, ties;
    Ints asked, joining;
    Vec corner;
    std::vector<Tick> corner_tick;
    Ints order_of;
    double now = 0, last = 0;
    long phase = 1, phases = 1;
    long ticks = 0, taken_back = 0, node_visits = 0, device_visits = 0, catching_up = 0, caught_nodes = 0, device_iterations = 0, factors = 0, sweeps = 0, unit_visits = 0, rounds = 0, wakes = 0;

    explicit Own(Run& r) : run(r), c(r.circuit), tau(r.option("tau", 5e-4)), longest(r.option("longest", 8)), wake(r.option("wake", .5)), foresee(r.option("foresee", 1.5)),
        reject(r.option("reject", 3)), settle(r.option("settle", 1e-3)), cut(r.option("cut", .001)), edge(r.option("edge", 2e-2)), linear(r.option("linear", 1e-4)), slack(r.option("slack", 1e-6)), third(r.option("third", 3)),
        floor_length(r.longest_step), least_length(r.longest_step / r.option("least", 8)), rule(ReplayBudget::of(r)) {}

    // ---- time ----
    double time_of(Tick k) const {
        const size_t s = std::min<size_t>(std::upper_bound(corner_tick.begin(), corner_tick.end(), k) - corner_tick.begin(), corner.size() - 1);
        return corner[s - 1] + double(k - corner_tick[s - 1]) / double(corner_tick[s] - corner_tick[s - 1]) * (corner[s] - corner[s - 1]);
    }
    Tick tick_at(double t) const {
        if (t >= corner.back()) return corner_tick.back();
        const size_t s = std::max<size_t>(1, std::upper_bound(corner.begin(), corner.end(), t) - corner.begin());
        return corner_tick[s - 1] + Tick((t - corner[s - 1]) / (corner[s] - corner[s - 1]) * (corner_tick[s] - corner_tick[s - 1]));
    }
    Tick end_of_step(Tick at, double length) const {
        const Tick to = std::max(at + 1, tick_at(time_of(at) + length)), grain = Tick(1) << (63 - __builtin_clzll(to - at));
        return std::min(corner_tick.back(), to / grain * grain);
    }

    // ---- curves ----
    double source_value(int n, double t) const { return n == 0 ? 0 : run.source_at(c.source_of[n], t); }
    void aim(int n, double reach, int order) {
        auto& k = knots[n];
        const double gap = reach / 3;
        Way& w = way[n];
        w.t = k.back().t; w.x = k.back().x; w.d1 = w.d2 = w.t1 = 0; w.points = 1; w.order = 0;
        int j = k.size() - 1, one = -1, two = -1;
        while (j > 0 && !k[j].corner) { j--; if (one < 0) { if (w.t - k[j].t >= gap || k[j].corner || j == 0) one = j; } else if (k[one].t - k[j].t >= gap || k[j].corner || j == 0) { two = j; break; } }
        if (one >= 0) {
            w.points = 2; w.order = std::min(order, 1); w.t1 = k[one].t;
            w.d1 = (w.x - k[one].x) / (w.t - k[one].t);
            if (two >= 0 && k[one].t - k[two].t >= gap / 4) {
                w.points = 3; w.order = order;
                w.d2 = (w.d1 - (k[one].x - k[two].x) / (k[one].t - k[two].t)) / (w.t - k[two].t);
            }
        }
        Knot& to = k.back();
        to.d1 = w.d1; to.d2 = w.d2; to.t1 = w.t1; to.order = w.order;
    }
    static double along(const Way& w, int order, double t) { return w.x + (order > 0 ? w.d1 * (t - w.t) : 0) + (order > 1 ? w.d2 * (t - w.t) * (t - w.t1) : 0); }
    double ahead(int n, double t) const { return fixed[n] ? source_value(n, t) : along(way[n], way[n].order, t); }
    double slope(int n, double t) {
        if (sloped[n] == phases) return slopes[n];
        sloped[n] = phases;
        if (n == 0) return slopes[n] = 0;
        if (fixed[n]) { const Source& s = c.sources[c.source_of[n]]; if (s.is_dc) return slopes[n] = 0; const double d = 1e-15; return slopes[n] = (source_value(n, t + d) - source_value(n, t)) / d; }
        const Way& w = way[n];
        return slopes[n] = (w.order > 0 ? w.d1 : 0) + (w.order > 1 ? w.d2 * ((t - w.t) + (t - w.t1)) : 0);
    }

    // ---- the charge that passed in a step (r7a-clocks: rule_of) ----
    struct Rule { double w, old, older; };
    Rule rule_of(bool is_wire, double stiff, double h, double before, int damped) const {
        if (damped > 0) return {1, 0, 0};
        if (is_wire && stiff > 2 && before > 0) { const double b = std::min(damping, .25 * before / h); return {.5 + b, .5 - b * (1 + h / before), b * h / before}; }
        if (stiff < third && before > 0 && h <= 2.01 * before && before <= 4.01 * h) return {.5 - h / (6 * (h + before)), .5 + h / (6 * before), -h * h / (6 * before * (h + before))};
        return {.5, .5, 0};
    }
    void begin(int e) {                                 // what is known of this step before its end is
        Read& r = read4[e];
        r.phase = phase;
        const Four& s = four[e];
        const bool twice = s.seen == now;
        const double h = r.h = now - (twice ? s.seen0 : s.seen);
        double stiff = 0;
        for (int k : {0, 2}) if (!fixed[s.node[k]]) { const int u = unit_of[s.node[k]]; stiff = std::max(stiff, h * net_g[u] / std::max(net_c[u], 1e-19)); }
        const Rule k = rule_of(false, stiff, h, twice ? s.step0 : s.step, s.damped);
        r.w = h * k.w;
        const double *through = twice ? s.through0 : s.through, *current = twice ? s.current0 : s.current, *older = twice ? s.older0 : s.older;
        for (int j = 0; j < 4; j++) r.part[j] = through[j] + h * (k.old * current[j] + k.older * older[j]);
    }
    void begin_wire(int e) {
        ReadWire& r = read2[e];
        r.phase = phase;
        const Wire& s = wire[e];
        const bool twice = s.seen == now;
        const double h = r.h = now - (twice ? s.seen0 : s.seen);
        double stiff = 0;
        for (int n : s.node) if (!fixed[n]) stiff += h * s.g / std::max(held_c[n], 1e-19);
        const Rule k = rule_of(true, stiff, h, twice ? s.step0 : s.step, s.damped);
        r.w = h * k.w;
        r.part = (twice ? s.through0 : s.through) + h * (k.old * (twice ? s.current0 : s.current) + k.older * (twice ? s.older0 : s.older));
    }
    void read_one(int e) {
        const Four& s = four[e];
        const Linear& m = lane.device[e].model;
        const __m256d d = _mm256_sub_pd(_mm256_set_pd(x[s.node[3]], x[s.node[2]], x[s.node[1]], x[s.node[0]]), _mm256_loadu_pd(m.at));
        _mm256_storeu_pd(read4[e].i, along_rows(m.f, m.g, d));
        _mm256_storeu_pd(read4[e].q, along_rows(m.q, m.c, d));
    }
    void read_all() {
        In part(READ);
        const size_t F = in.four.size();
        for (size_t j = 0; j < F; j++) {
            if (j + 6 < F) { const int f = in.four[j + 6]; fetch(lane.device[f].model); fetch(read4[f]); fetch(four[f].node, 0, 16); }
            const int e = in.four[j];
            if (read4[e].phase != phase) begin(e);
            read_one(e);
        }
        for (int e : in.wire) { if (read2[e].phase != phase) begin_wire(e); read2[e].i = wire[e].g * (x[wire[e].node[0]] - x[wire[e].node[1]]); }
    }

    // ---- evaluation ----
    Ints awake;
    std::vector<std::array<double, 4>> points;
    std::vector<Linear> was;
    bool stand(bool limit) {
        In part(TEST);
        awake.clear(); points.clear();
        bool limited_any = false;
        for (size_t j = 0; j < in.four.size(); j++) {
            if (j + 6 < in.four.size()) { const int f = in.four[j + 6]; fetch(curve[f], 192, 240); fetch(lane.device[f], 0, 64); }
            const int e = in.four[j];
            const Four& s = four[e];
            DeviceState& d = lane.device[e];
            std::array<double, 4> point{x[s.node[0]], x[s.node[1]], x[s.node[2]], x[s.node[3]]};
            const __m256d now4 = _mm256_loadu_pd(point.data()), none = _mm256_set1_pd(-0.);
            const __m256d far = _mm256_andnot_pd(none, _mm256_sub_pd(now4, _mm256_loadu_pd(d.point)));
            bool limited = false;
            // Under 25 mV a terminal nothing of ngspice's limiting acts.
            if (limit && _mm256_movemask_pd(_mm256_cmp_pd(far, _mm256_set1_pd(.025), _CMP_GT_OQ))) limited = run.device_point(lane, e, point);
            limited_any |= limited;
            if (!limited && rule.replays(curve[e], point.data(), d.model.at)) { _mm256_storeu_pd(d.point, now4); continue; }
            awake.push_back(e);
            points.push_back(point);
        }
        run.count.tests += in.four.size();
        if (awake.empty()) return limited_any;
        was.resize(awake.size());
        for (size_t j = 0; j < awake.size(); j++) was[j] = lane.device[awake[j]].model;
        { In inside(EVALUATE); run.evaluate_devices(lane, awake, points); }
        for (size_t j = 0; j < awake.size(); j++) rule.learn(curve[awake[j]], lane.device[awake[j]].model, was[j]);
        for (int e : awake) if (read4[e].phase == phase) read_one(e);
        return limited_any;
    }

    // ---- set up ----
    void prepare() {
        run.lanes_made = 0;
        lane = run.make_lane();
        const Point& first = run.history.front();
        lane.x = first.x;
        lane.device = first.device;
        x = lane.x.data();
        rule.length = run.end;
        const int N = c.nodes, D = c.devices.size();
        curve.assign(D, Curve());
        fixed.assign(N, 0);
        for (int n = 0; n < N; n++) fixed[n] = n == 0 || c.source_of[n] >= 0;
        Ints root(N);
        for (int n = 0; n < N; n++) root[n] = n;
        std::function<int(int)> find = [&](int n) { while (root[n] != n) n = root[n] = root[root[n]]; return n; };
        for (const TwoTerminal& r : c.resistors) root[find(r.a)] = find(r.b);
        std::vector<char> tied(N, 0);
        for (int n = 0; n < N; n++) if (fixed[n]) tied[find(n)] = 1;
        unit_of.assign(N, -1);
        Ints made(N, -1);
        for (int n = 1; n < N; n++) {
            if (fixed[n]) continue;
            const int f = find(n);
            if (made[f] < 0) { made[f] = unit.size(); unit.push_back({}); hangs.push_back(tied[f]); }
            unit_of[n] = made[f];
            unit[made[f]].push_back(n);
        }
        const int U = unit.size();
        mesh.assign(N, 0);
        for (int n = 1; n < N; n++) if (!fixed[n]) mesh[n] = hangs[unit_of[n]] && (int)unit[unit_of[n]].size() > most_unit;
        for (auto* lists : {&fours_at, &wires_at, &caps_at, &all_fours_at}) lists->assign(N, {});
        auto hang = [&](std::vector<Ints>& at, int n, int e) { if (at[n].empty() || at[n].back() != e) at[n].push_back(e); };
        four.assign(D, Four()); read4.assign(D, Read()); seen4.assign(D, 0);
        for (int e = 0; e < D; e++) {
            Four& s = four[e];
            s = Four();
            s.damped = damp;
            for (int r = 0; r < 4; r++) {
                const int n = s.node[r] = c.devices[e].node[r];
                hang(all_fours_at, n, e);
                if (mesh[n]) s.meshed = true; else hang(fours_at, n, e);
                for (int k = 0; k < 4; k++) if (c.devices[e].node[k] == n) s.same |= 1u << (4 * r + k);
            }
            for (int k = 0; k < 16; k++) s.slot[k] = c.device_slots[e][k];
        }
        wire.assign(c.resistors.size(), Wire()); read2.assign(wire.size(), ReadWire()); seen_wire.assign(wire.size(), 0);
        for (size_t e = 0; e < wire.size(); e++) { Wire& s = wire[e]; s = Wire(); s.damped = damp; s.g = 1 / c.resistors[e].value; s.node[0] = c.resistors[e].a; s.node[1] = c.resistors[e].b; for (int k = 0; k < 4; k++) s.slot[k] = c.resistor_slots[e][k]; for (int n : s.node) hang(wires_at, n, e); }
        cap.assign(c.capacitors.size(), Cap()); seen_cap.assign(cap.size(), 0);
        for (size_t e = 0; e < cap.size(); e++) { Cap& s = cap[e]; s = Cap(); s.farads = c.capacitors[e].value; s.node[0] = c.capacitors[e].a; s.node[1] = c.capacitors[e].b; for (int k = 0; k < 4; k++) s.slot[k] = c.capacitor_slots[e][k]; for (int n : s.node) hang(caps_at, n, e); }

        corner = run.breakpoints;
        corner_tick.assign(1, 0);
        for (size_t s = 1; s < corner.size(); s++) corner_tick.push_back(corner_tick.back() + fine * Tick(std::max(1., std::ceil((corner[s] - corner[s - 1]) / run.longest_step - 1e-6))));
        std::vector<Ints> neighbours(c.unknowns);
        const Rows& rows = run.unknown_rows;
        for (int u = 0; u < c.unknowns; u++) for (int p = rows.start[u]; p < rows.start[u + 1]; p++) if (rows.column[p] != u) neighbours[u].push_back(rows.column[p]);
        const Ints order = StaticLU().order(neighbours);
        order_of.assign(N, -1);
        for (int k = 0; k < c.unknowns; k++) order_of[c.node_of[order[k]]] = k;

        knots.assign(N, {}); way.assign(N, Way()); next_order.assign(N, 0); moving.assign(N, -1); placed.assign(N, 0); sloped.assign(N, 0); touched.assign(N, 0);
        for (Vec* v : {&debt, &start_charge, &since, &imbalance, &held_c, &held_g, &held_w, &trial, &slopes, &sum0, &sum1, &sums, &off0, &off1}) v->assign(N, 0);
        for (Vec* v : {&net_c, &net_g, &ties}) v->assign(U, 0);
        in_unit.assign(U, 0); caught.assign(U, 0);
        due.assign(U, 0); want.assign(U, run.longest_step / 8);
        for (int u = 0; u < U; u++) due[u] = end_of_step(0, want[u]);
        for (const Wire& w : wire) { const int a = w.node[0], b = w.node[1]; if (fixed[a] && !fixed[b]) ties[unit_of[b]] += w.g; if (fixed[b] && !fixed[a]) ties[unit_of[a]] += w.g; }
        for (int n = 1; n < N; n++) if (!fixed[n]) { knots[n].reserve(512); knots[n].push_back({0, x[n], true}); aim(n, 0, 2); }
        for (int n = 0; n < N; n++) if (fixed[n]) x[n] = source_value(n, 0);
        for (int n = 1; n < N; n++) if (!fixed[n]) { moving[n] = in.node.size(); in.node.push_back(n); }
        for (int e = 0; e < D; e++) { in.four.push_back(e); read_one(e); for (int r = 0; r < 4; r++) { four[e].current[r] = read4[e].i[r]; start_charge[four[e].node[r]] += read4[e].q[r]; } }
        for (size_t e = 0; e < wire.size(); e++) { in.wire.push_back(e); wire[e].current = read2[e].i = wire[e].g * (x[wire[e].node[0]] - x[wire[e].node[1]]); }
        for (size_t e = 0; e < cap.size(); e++) { in.cap.push_back(e); const double q = cap[e].farads * (x[cap[e].node[0]] - x[cap[e].node[1]]); start_charge[cap[e].node[0]] += q; start_charge[cap[e].node[1]] -= q; }
        tell(0);
        std::fill(off0.begin(), off0.end(), 0); std::fill(off1.begin(), off1.end(), 0);
        clear();
    }
    void clear() {
        for (int e : in.four) seen4[e] = 0;
        for (int e : in.wire) seen_wire[e] = 0;
        for (int e : in.cap) seen_cap[e] = 0;
        for (int u : in.unit) in_unit[u] = 0;
        for (int n : in.node) moving[n] = -1;
        in.four.clear(); in.wire.clear(); in.cap.clear(); in.unit.clear(); in.node.clear();
    }

    // After a solve at t: every element that was read tells the nodes that were solved, and the meshes, how it goes on.
    void tell(double t) {
        phases++;                                       // slopes are of the new curves
        for (int n : in.node) { since[n] = t; imbalance[n] = 0; const int u = unit_of[n]; net_c[u] -= held_c[n]; net_g[u] -= held_g[n]; held_c[n] = held_g[n] = held_w[n] = 0; }
        for (int e : in.four) {
            Four& s = four[e];
            const Linear& m = lane.device[e].model;
            const Read& now4 = read4[e];
            alignas(32) double move[4], rate[4];
            for (int r = 0; r < 4; r++) move[r] = slope(s.node[r], t);
            _mm256_store_pd(rate, along_rows(now4.i, m.c, _mm256_load_pd(move)));
            for (int r = 0; r < 4; r++) {
                const int n = s.node[r];
                if (fixed[n]) continue;
                const double charge = now4.q[r] + s.through[r];
                if (mesh[n]) {
                    double self = 0;
                    for (int k = 0; k < 4; k++) if (s.same >> (4 * r + k) & 1) self += m.c[4 * r + k];
                    const double way1 = rate[r] - self * move[r], base = charge - self * x[n];
                    const double beyond = charge - s.base[r] - s.rate[r] * (t - s.from) - s.self[r] * x[n], faster = way1 - s.rate[r];
                    sums[n] += self - s.self[r];
                    off0[n] += beyond - faster * t; off1[n] += faster;
                    sum0[n] += (base - way1 * t) - (s.base[r] - s.rate[r] * s.from); sum1[n] += faster;
                    s.self[r] = self; s.base[r] = base; s.rate[r] = way1;
                } else if (moving[n] >= 0) {
                    s.base[r] = charge; s.rate[r] = rate[r]; s.beyond[r] = 0;
                    for (int k = 0; k < 4; k++) if (s.same >> (4 * r + k) & 1) { held_c[n] += m.c[4 * r + k]; held_g[n] += m.g[4 * r + k]; }
                }
            }
            s.from = t;
        }
        for (int e : in.wire) {
            Wire& s = wire[e];
            for (int r = 0; r < 2; r++) if (moving[s.node[r]] >= 0) { const double sign = r ? -1 : 1; s.base[r] = sign * s.through; s.rate[r] = sign * read2[e].i; s.beyond[r] = 0; held_w[s.node[r]] += s.g; }
        }
        for (int e : in.cap) {
            Cap& s = cap[e];
            const double q = s.farads * (x[s.node[0]] - x[s.node[1]]), rate = s.farads * (slope(s.node[0], t) - slope(s.node[1], t));
            for (int r = 0; r < 2; r++) if (moving[s.node[r]] >= 0) { const double sign = r ? -1 : 1; s.base[r] = sign * q; s.rate[r] = sign * rate; s.beyond[r] = 0; held_c[s.node[r]] += s.farads; }
        }
        for (int n : in.node) { const int u = unit_of[n]; net_c[u] += held_c[n]; net_g[u] += held_g[n]; }
    }

    // ---- who is in ----
    void place(int n) { if (placed[n] != phase) { placed[n] = phase; if (moving[n] < 0) x[n] = ahead(n, now); } }
    void take_elements(int n) {
        for (int e : fixed[n] ? all_fours_at[n] : fours_at[n]) if (!seen4[e]) { seen4[e] = 1; in.four.push_back(e); for (int m : four[e].node) place(m); }
        for (int e : wires_at[n]) if (!seen_wire[e]) { seen_wire[e] = 1; in.wire.push_back(e); for (int m : wire[e].node) place(m); }
        for (int e : caps_at[n]) if (!seen_cap[e]) { seen_cap[e] = 1; in.cap.push_back(e); for (int m : cap[e].node) place(m); }
    }
    void take_unit(int u) {
        In part(TAKE);
        in_unit[u] = 1;
        in.unit.push_back(u);
        for (int n : unit[u]) { place(n); moving[n] = in.node.size(); in.node.push_back(n); }
        for (int n : unit[u]) take_elements(n);
    }
    void join(int u) { wakes++; in_unit[u] = 1; joining.push_back(u); }
    void joined() { if (joining.empty()) return; catch_up(joining); for (int u : joining) take_unit(u); joining.clear(); }

    std::vector<std::pair<int, double>> kept;
    void catch_up(const Ints& asked_for) {
        Ints units;
        for (int u : asked_for) if (knots[unit[u][0]].back().t < last) units.push_back(u);
        if (units.empty()) return;
        In part(CATCH);
        const double other_now = now;
        const long other_phase = phase;
        // The tick that waits: off the marks, its lists aside.
        for (int e : in.four) seen4[e] = 0;
        for (int e : in.wire) seen_wire[e] = 0;
        for (int e : in.cap) seen_cap[e] = 0;
        for (int n : in.node) moving[n] = -1;
        std::swap(in, aside);
        in.four.clear(); in.wire.clear(); in.cap.clear(); in.unit.clear(); in.node.clear();
        now = last;
        phase = ++phases;
        std::swap(sys, side);
        kept.clear();
        auto keep = [&](int n) { if (placed[n] != phase) { placed[n] = phase; kept.push_back({n, x[n]}); x[n] = ahead(n, last); } };
        for (size_t have = 0; have < units.size();) {
            for (; have < units.size(); have++) {
                const int u = units[have];
                caught[u] = 1;
                for (int n : unit[u]) { keep(n); moving[n] = in.node.size(); in.node.push_back(n); }
                for (int n : unit[u]) {
                    for (int e : fours_at[n]) if (!seen4[e]) { seen4[e] = 1; in.four.push_back(e); for (int m : four[e].node) keep(m); }
                    for (int e : wires_at[n]) if (!seen_wire[e]) { seen_wire[e] = 1; in.wire.push_back(e); for (int m : wire[e].node) keep(m); }
                    for (int e : caps_at[n]) if (!seen_cap[e]) { seen_cap[e] = 1; in.cap.push_back(e); for (int m : cap[e].node) keep(m); }
                }
            }
            sys.shaped = 0;
            read_all();
            for (int it = 0; it < 3; it++) {
                stand(false);
                const double most = step();
                if (!(most < .3)) break;
                for (size_t k = 0; k < in.node.size(); k++) x[in.node[k]] += dx[k];
                read_all();
                if (most < settle) break;
            }
            weigh(false);
            for (int n : touched_nodes) { const int u = unit_of[n]; if (!caught[u] && knots[n].back().t < last && off_by(u, .5 * (other_now - last)) > wake * tau) { caught[u] = 1; units.push_back(u); } }
        }
        for (int u : units) caught[u] = 0;
        weigh(true);
        for (int n : in.node) debt[n] = left_owing(n);
        pass(last);
        catching_up += in.four.size();
        caught_nodes += in.node.size();
        for (int n : in.node) { knots[n].push_back({last, x[n], false}); aim(n, other_now - last, way[n].order); }
        tell(last);
        for (int n : in.node) { off0[n] = off1[n] = 0; moving[n] = -1; }
        for (auto& [n, v] : kept) x[n] = v;
        for (int e : in.four) { seen4[e] = 0; read4[e].phase = 0; }
        for (int e : in.wire) { seen_wire[e] = 0; read2[e].phase = 0; }
        for (int e : in.cap) seen_cap[e] = 0;
        std::swap(in, aside);
        now = other_now; phase = other_phase;
        for (int e : in.four) seen4[e] = 1;
        for (int e : in.wire) seen_wire[e] = 1;
        for (int e : in.cap) seen_cap[e] = 1;
        for (size_t k = 0; k < in.node.size(); k++) moving[in.node[k]] = k;
        for (auto& [n, v] : kept) placed[n] = 0;        // their curves are new
        std::swap(sys, side);
    }
    void pass(double t) {
        for (size_t j = 0; j < in.four.size(); j++) {
            if (j + 6 < in.four.size()) fetch(four[in.four[j + 6]]);
            const int e = in.four[j];
            Four& s = four[e];
            const Read& r = read4[e];
            const bool first = t > s.seen;
            if (first) {
                std::copy(s.through, s.through + 4, s.through0); std::copy(s.current, s.current + 4, s.current0); std::copy(s.older, s.older + 4, s.older0);
                s.step0 = s.step; s.seen0 = s.seen; s.seen = t; s.step = t - s.seen0;
            }
            for (int k = 0; k < 4; k++) {
                const double through = r.part[k] + r.w * r.i[k];
                const int n = s.node[k];
                if (!first && !fixed[n] && moving[n] < 0 && knots[n].back().t == t) debt[n] += through - s.through[k];
                s.through[k] = through; s.current[k] = r.i[k]; s.older[k] = s.current0[k];
            }
            if (first && s.damped > 0) s.damped--;
        }
        for (int e : in.wire) {
            Wire& s = wire[e];
            const ReadWire& r = read2[e];
            const bool first = t > s.seen;
            if (first) { s.through0 = s.through; s.current0 = s.current; s.older0 = s.older; s.step0 = s.step; s.seen0 = s.seen; s.seen = t; s.step = t - s.seen0; }
            const double through = r.part + r.w * r.i;
            if (!first) for (int k = 0; k < 2; k++) { const int n = s.node[k]; if (!fixed[n] && moving[n] < 0 && knots[n].back().t == t) debt[n] += (k ? -1 : 1) * (through - s.through); }
            s.through = through; s.current = r.i; s.older = s.current0;
            if (first && s.damped > 0) s.damped--;
        }
    }

    double left_owing(int n) const {
        if (debt[n] == 0) return 0;
        const double most = tau * (held_c[n] + .5 * (now - knots[n].back().t) * (held_g[n] + held_w[n]));
        return debt[n] - std::clamp(debt[n], -most, most);
    }

    // ---- the solve ----
    struct System {
        Rows m;
        Ints spot, diagonal, elimination;               // pattern slot -> entry of m
        size_t shaped = 0, factored = 0;                // rows that the shape, the factor are of; 0: none
        Thin lu;
    } sys, side;                                        // of the tick; of a net that catches up
    Vec a, b, dx, weight;
    void shape() {
        const int n = in.node.size();
        const Pattern& p = c.pattern;
        sys.spot.resize(p.entries());
        sys.m.n = n;
        sys.m.start.resize(n + 1); sys.m.start[0] = 0;
        sys.m.column.clear();
        sys.diagonal.resize(n);
        for (int k = 0; k < n; k++) {
            const int row = in.node[k];
            for (int s = p.row_start[row]; s < p.row_start[row + 1]; s++) {
                const int to = moving[p.column[s]];
                if (to == k) sys.diagonal[k] = sys.m.column.size();
                sys.spot[s] = to >= 0 ? (int)sys.m.column.size() : -1;
                if (to >= 0) sys.m.column.push_back(to);
            }
            sys.m.start[k + 1] = sys.m.column.size();
        }
        sys.shaped = n;
    }
    double step() {
        In part(ASSEMBLE);
        const int n = in.node.size();
        if ((int)sys.shaped != n) { if (sys.shaped == 0) sys.factored = 0; shape(); }
        a.assign(sys.m.column.size() + 1, 0);
        b.resize(n);
        double* to = a.data();
        const int sink = sys.m.column.size();
        for (int k = 0; k < n; k++) { const int r = in.node[k]; b[k] = start_charge[r] + left_owing(r) - sum0[r] - sum1[r] * now - sums[r] * x[r]; to[sys.diagonal[k]] += sums[r]; }
        for (size_t j = 0; j < in.four.size(); j++) {
            if (j + 6 < in.four.size()) { const int f = in.four[j + 6]; fetch(lane.device[f].model); fetch(read4[f]); fetch(four[f].node, 0, 80); }
            const int e = in.four[j];
            const Four& s = four[e];
            const Read& r = read4[e];
            const Linear& d = lane.device[e].model;
            const __m256d w = _mm256_set1_pd(r.w);
            for (int k = 0; k < 4; k++) {
                const int row = moving[s.node[k]];
                if (row < 0) continue;
                b[row] -= r.q[k] + r.part[k] + r.w * r.i[k];
                alignas(32) double line[4];
                _mm256_store_pd(line, _mm256_add_pd(_mm256_loadu_pd(d.c + 4 * k), _mm256_mul_pd(w, _mm256_loadu_pd(d.g + 4 * k))));
                if (mesh[s.node[k]]) { b[row] += s.base[k] + s.rate[k] * (now - s.from) + s.self[k] * x[s.node[k]]; line[k] -= s.self[k]; }
                for (int l = 0; l < 4; l++) { const int at = sys.spot[s.slot[4 * k + l]]; to[at < 0 ? sink : at] += line[l]; }
            }
        }
        device_iterations += in.four.size();
        for (int e : in.wire) {
            const Wire& s = wire[e];
            const double moved = read2[e].part + read2[e].w * read2[e].i, y = read2[e].w * s.g;
            const int one = moving[s.node[0]], two = moving[s.node[1]];
            if (one >= 0) { b[one] -= moved; to[sys.spot[s.slot[0]]] += y; if (two >= 0) to[sys.spot[s.slot[1]]] -= y; }
            if (two >= 0) { b[two] += moved; to[sys.spot[s.slot[3]]] += y; if (one >= 0) to[sys.spot[s.slot[2]]] -= y; }
        }
        for (int e : in.cap) {
            const Cap& s = cap[e];
            const double q = s.farads * (x[s.node[0]] - x[s.node[1]]);
            const int one = moving[s.node[0]], two = moving[s.node[1]];
            if (one >= 0) { b[one] -= q; to[sys.spot[s.slot[0]]] += s.farads; if (two >= 0) to[sys.spot[s.slot[1]]] -= s.farads; }
            if (two >= 0) { b[two] += q; to[sys.spot[s.slot[3]]] += s.farads; if (one >= 0) to[sys.spot[s.slot[2]]] -= s.farads; }
        }
        solve();
        double most = 0;
        for (double d : dx) most = std::max(most, std::fabs(d));
        return most;
    }

    void make_factor(double keep) {
        In part(FACTOR);
        const int n = sys.m.n;
        sys.elimination.resize(n);
        for (int k = 0; k < n; k++) sys.elimination[k] = k;
        std::sort(sys.elimination.begin(), sys.elimination.end(), [&](int i, int j) { return order_of[in.node[i]] < order_of[in.node[j]]; });
        if (!sys.lu.factor(sys.m, a.data(), sys.elimination, keep) && (keep == 0 || !sys.lu.factor(sys.m, a.data(), sys.elimination, 0))) refuse("a tick's matrix is singular");
        sys.factored = n;
        factors++;
    }
    std::vector<Vec> ps, as;
    Vec r, z, az;
    static double dot(const double* u, const double* v, const double* w, int n) { double s = 0;
#pragma omp simd reduction(+ : s)
        for (int k = 0; k < n; k++) s += u[k] * v[k] * w[k]; return s; }
    static void add(double* y, double f, const double* u, int n) {
#pragma omp simd
        for (int k = 0; k < n; k++) y[k] += f * u[k]; }
    void dense(int n) {                                 // Gauss, pivots on the diagonal's column
        double t[12][13];
        for (int k = 0; k < n; k++) { for (int l = 0; l < n; l++) t[k][l] = 0; for (int p = sys.m.start[k]; p < sys.m.start[k + 1]; p++) t[k][sys.m.column[p]] += a[p]; t[k][n] = b[k]; }
        dx.resize(n);
        for (int k = 0; k < n; k++) {
            int best = k;
            for (int l = k + 1; l < n; l++) if (std::fabs(t[l][k]) > std::fabs(t[best][k])) best = l;
            if (best != k) std::swap_ranges(t[k], t[k] + n + 1, t[best]);
            const double inverse = 1 / t[k][k];
            for (int l = k + 1; l < n; l++) { const double f = t[l][k] * inverse; if (f != 0) for (int j = k + 1; j <= n; j++) t[l][j] -= f * t[k][j]; }
        }
        for (int k = n - 1; k >= 0; k--) { double v = t[k][n]; for (int l = k + 1; l < n; l++) v -= t[k][l] * dx[l]; dx[k] = v / t[k][k]; }
    }
    void solve() {
        In part(PRODUCT);
        const int n = sys.m.n;
        if (n <= 12) { dense(n); return; }
        if (sys.factored == 0 || n > sys.factored * 1.3) make_factor(cut);
        weight.resize(n);
        for (int k = 0; k < n; k++) { const double d = 1 / a[sys.diagonal[k]]; weight[k] = d * d; }
        for (int tried = 0;; tried++) {
            dx.assign(n, 0);
            r = b;
            for (int it = 0; it < 40; it++) {
                z = r;
                { In inside(SWEEP); sys.lu.solve(z.data()); }
                for (int k = sys.factored; k < n; k++) z[k] = r[k] / a[sys.diagonal[k]];
                sweeps++;
                double most = 0, all = 0;
#pragma omp simd reduction(max : most, all)
                for (int k = 0; k < n; k++) { most = std::max(most, std::fabs(z[k])); all = std::max(all, std::fabs(dx[k])); }
                if (!std::isfinite(most)) break;
                if (it && most <= std::max(linear * all, slack)) { add(dx.data(), 1, z.data(), n); return; }
                az.resize(n);
                for (int k = 0; k < n; k++) { double t = 0; for (int p = sys.m.start[k]; p < sys.m.start[k + 1]; p++) t += a[p] * z[sys.m.column[p]]; az[k] = t; }
                if ((int)as.size() <= it) { as.push_back({}); ps.push_back({}); }
                for (int j = 0; j < it; j++) { const double f = dot(az.data(), as[j].data(), weight.data(), n); add(az.data(), -f, as[j].data(), n); add(z.data(), -f, ps[j].data(), n); }
                const double norm = std::sqrt(dot(az.data(), az.data(), weight.data(), n));
                if (!(norm > 0)) return;
                const double f = dot(r.data(), az.data(), weight.data(), n) / norm, inverse = 1 / norm;
                as[it].resize(n); ps[it].resize(n);
#pragma omp simd
                for (int k = 0; k < n; k++) { as[it][k] = az[k] * inverse; ps[it][k] = z[k] * inverse; }
                add(dx.data(), f, ps[it].data(), n);
                add(r.data(), -f, as[it].data(), n);
            }
            if (tried > 1) return;
            make_factor(tried ? 0 : cut);
        }
    }

    // ---- who must join ----
    void weigh(bool commit) {
        In part(WEIGH);
        for (int n : touched_nodes) touched[n] = 0;
        touched_nodes.clear();
        auto touch = [&](int n) { if (!touched[n]) { touched[n] = 1; touched_nodes.push_back(n); trial[n] = imbalance[n] + (commit ? 0 : off0[n] + off1[n] * now); } };
        for (int e : in.four) {
            Four& s = four[e];
            const Read& r = read4[e];
            for (int k = 0; k < 4; k++) {
                const int n = s.node[k];
                if (moving[n] >= 0 || fixed[n]) continue;
                touch(n);
                const double charge = r.q[k] + r.part[k] + r.w * r.i[k];
                if (mesh[n]) { if (!commit) trial[n] += charge - s.base[k] - s.rate[k] * (now - s.from) - s.self[k] * x[n]; continue; }
                const double beyond = charge - s.base[k] - s.rate[k] * (now - since[n]);
                trial[n] += beyond - s.beyond[k];
                if (commit) s.beyond[k] = beyond;
            }
        }
        for (int e : in.wire) {
            Wire& s = wire[e];
            for (int k = 0; k < 2; k++) {
                const int n = s.node[k];
                if (moving[n] >= 0 || fixed[n]) continue;
                touch(n);
                const double beyond = (k ? -1 : 1) * (read2[e].part + read2[e].w * read2[e].i) - s.base[k] - s.rate[k] * (now - since[n]);
                trial[n] += beyond - s.beyond[k];
                if (commit) s.beyond[k] = beyond;
            }
        }
        for (int e : in.cap) {
            Cap& s = cap[e];
            for (int k = 0; k < 2; k++) {
                const int n = s.node[k];
                if (moving[n] >= 0 || fixed[n]) continue;
                touch(n);
                const double beyond = (k ? -1 : 1) * s.farads * (x[s.node[0]] - x[s.node[1]]) - s.base[k] - s.rate[k] * (now - since[n]);
                trial[n] += beyond - s.beyond[k];
                if (commit) s.beyond[k] = beyond;
            }
        }
        if (commit) for (int n : touched_nodes) imbalance[n] = trial[n];
    }
    double off_by(int u, double span) const {
        double sum = 0, cs = 0, gs = 0, local = 0;
        for (int k : unit[u]) {
            const double d = touched[k] ? trial[k] : imbalance[k] + off0[k] + off1[k] * now;
            sum += d; cs += held_c[k]; gs += held_g[k];
            local = std::max(local, std::fabs(d) / (held_c[k] + span * (held_g[k] + held_w[k])));
        }
        if (hangs[u]) return std::max(local, std::fabs(sum) / (cs + span * ties[u]));
        return unit[u].size() > 1 ? std::max(local, std::fabs(sum) / (cs + span * gs)) : local;
    }
    std::vector<long> asked_at;
    bool call(double patience) {
        In part(WEIGH);
        const double span = .5 * (now - last), limit = wake * tau;
        asked_at.resize(unit.size(), 0);
        const long turn = ++phases;
        for (int n : touched_nodes) {
            const int u = unit_of[n];
            if (in_unit[u] || asked_at[u] == turn) continue;
            asked_at[u] = turn;
            const double local = off_by(u, span);
            if (local <= limit) continue;
            if (local <= patience * limit) { asked.push_back(u); continue; }
            join(u);
        }
        if (joining.empty()) return false;
        joined();
        return true;
    }

    double reach_of(int n, double h, double limit, int& best) const {
        const Way& w = way[n];
        double most = 0;
        best = 0;
        for (int order = 0; order < w.points; order++) {
            const double off = std::fabs(x[n] - along(w, order, now)), miss = off / (order == 2 ? foresee : order == 1 ? foresee / 2 : 1) + 1e-15;
            if (order == 0 && off > tau && w.points > 1) continue;
            const double u = limit / miss, r = h * (order == 0 ? std::min(u, 4.) : order == 1 ? std::sqrt(u) : std::cbrt(u));
            if (r > 1.05 * most) { most = r; best = order; }
        }
        if (w.points == 1 && most < h) most = h;
        return most;
    }

    void loop() {
        prepare();
        const Tick end = corner_tick.back();
        Tick before = 0;
        size_t next_corner = 1;
        const size_t S = c.sources.size();
        Vec bend(S, 0), bent_to(S, 0), length;
        std::vector<char> bent(S, 0);
        auto slope_after = [&](size_t s, double t) { const double d = 1e-6 * run.longest_step; return (run.source_at(s, t + 2 * d) - run.source_at(s, t + d)) / d; };
        for (size_t s = 0; s < S; s++) bend[s] = slope_after(s, 0);
        Ints bent_nodes, failed;
        while (before < end) {
            meter.turn(SCAN);
            Tick to = std::min(end, corner_tick[next_corner]);
            for (Tick d : due) to = std::min(to, d);
            bool ramps = false;
            for (size_t s = 0; s < S; s++) ramps |= bend[s] != 0;
            if (ramps) {
                const Tick piece = corner_tick[next_corner] - corner_tick[next_corner - 1];
                Tick grain = fine;
                while (grain > 1 && grain * ramp > piece) grain /= 2;
                to = std::min(to, (before / grain + 1) * grain);
            }
            now = time_of(to); last = time_of(before);
            const bool at_corner = to == corner_tick[next_corner];
            if (++ticks > 20000 + 20 * run.end / run.longest_step) refuse("over 20 ticks to one of ngspice's steps");
            clear();
            phase = ++phases;
            sys.shaped = 0;
            bent_nodes.clear();
            if (ramps || at_corner) for (size_t s = 0; s < S; s++) {
                const int n = c.sources[s].node;
                bent[s] = 0;
                if (at_corner) { bent_to[s] = slope_after(s, now); const double most = std::max(std::fabs(bend[s]), std::fabs(bent_to[s])); bent[s] = most > 0 && std::fabs(bent_to[s] - bend[s]) > 1e-3 * most; }
                if (bend[s] != 0 || bent[s]) take_elements(n);
                if (bent[s]) {
                    for (int e : all_fours_at[n]) for (int k : four[e].node) if (!fixed[k]) bent_nodes.push_back(k);
                    for (int e : wires_at[n]) for (int k : wire[e].node) if (!fixed[k]) bent_nodes.push_back(k);
                    for (int e : caps_at[n]) for (int k : cap[e].node) if (!fixed[k]) bent_nodes.push_back(k);
                }
            }
            for (size_t u = 0; u < unit.size(); u++) if (due[u] <= to) take_unit(u);
            for (int n : bent_nodes) if (!in_unit[unit_of[n]]) join(unit_of[n]);
            joined();
            asked.clear();
            meter.turn(OTHER);
            bool good = true, again = false;
            int fresh = 0;
            read_all();
            for (int it = 0;; it++) {
                if (it - fresh > 25) { good = false; break; }
                rounds++;
                const bool limited = it && stand(true);
                if (it && !limited && !again && awake.empty()) break;
                double most = 0;
                if (!in.node.empty()) { most = step(); for (size_t k = 0; k < in.node.size(); k++) x[in.node[k]] += dx[k]; read_all(); }
                again = false;
                if (most < .1) { weigh(false); again = call(it - 1 > late_solves ? 4 : 1); }
                if (again) { fresh = it; read_all(); }
                if (it && !again && !limited && most <= settle) break;
            }
            meter.turn(LENGTH);
            node_visits += in.node.size(); device_visits += in.four.size(); unit_visits += in.unit.size();
            length.resize(in.unit.size());
            failed.clear();
            for (size_t k = 0; k < in.unit.size(); k++) {
                const int u = in.unit[k];
                double worst = 0, far = 1e300;
                const double h = now - way[unit[u][0]].t, full = std::max(h, std::min(want[u], 4 * h));
                for (int n : unit[u]) {
                    worst = std::max(worst, std::fabs(x[n] - ahead(n, now)) / (way[n].points == 1 ? 50 : foresee));
                    far = std::min(far, reach_of(n, h, tau, next_order[n]));
                }
                length[k] = std::min({.9 * far, 2 * full, longest * run.longest_step});
                if (length[k] < floor_length) {
                    double edge_far = 1e300;
                    int best;
                    for (int n : unit[u]) edge_far = std::min(edge_far, reach_of(n, h, edge, best));
                    length[k] = std::max(length[k], std::min(std::max(.9 * edge_far, least_length), std::min(floor_length, 2 * full)));
                }
                if (worst > reject * (now - last > floor_length * (1 + 1e-9) ? tau : now - last > least_length * (1 + 1e-9) ? edge : 1e9)) failed.push_back(u);
            }
            if ((!good || !failed.empty()) && to - before > 1) {
                taken_back++;
                const Tick half = std::max(before + 1, before + (now - last > floor_length * (1 + 1e-9) ? std::min((to - before) / 2, end_of_step(before, floor_length) - before) : (to - before) / 2));
                if (!good) failed = in.unit;
                if (failed.empty()) refuse("a tick without rows does not settle");
                catch_up(failed);
                for (int u : failed) due[u] = half;
                continue;
            }
            if (!good) refuse("Newton fails at the finest tick");
            meter.turn(KEEP);
            weigh(true);
            for (int n : in.node) if (debt[n] != 0) debt[n] = left_owing(n);
            pass(now);
            for (int n : in.node) knots[n].push_back({now, x[n], false});
            for (int n : bent_nodes) for (int k : unit[unit_of[n]]) knots[k].back().corner = true;
            if (at_corner) { bend = bent_to; next_corner++; }
            for (size_t k = 0; k < in.unit.size(); k++) { const int u = in.unit[k]; want[u] = length[k]; due[u] = end_of_step(to, want[u]); }
            for (int n : bent_nodes) { const int u = unit_of[n]; want[u] = std::min(run.longest_step / 8, next_corner < corner.size() ? (corner[next_corner] - corner[next_corner - 1]) / ramp : 1); due[u] = end_of_step(to, want[u]); }
            for (int u : asked) if (!in_unit[u]) due[u] = std::min(due[u], end_of_step(to, floor_length));
            for (int u : in.unit) { const double reach = time_of(due[u]) - now; for (int n : unit[u]) aim(n, reach, next_order[n]); }
            tell(now);
            for (int n : in.node) off0[n] = off1[n] = 0;
            before = to;
        }
        meter.turn(WRITE);
        publish();
        meter.turn(OTHER);
        if (run.option("clock", 0)) { double all = 0; for (double v : meter.spent) all += v; for (int k = 0; k < PARTS; k++) run.count.notes[std::string("cycles_") + PART[k]] = meter.spent[k]; run.count.notes["cycles"] = all; }
    }

    void publish() {
        run.published.clear();
        std::vector<size_t> place(c.nodes, 0);
        double t0 = 0;
        const int points = run.option("points", 1);
        const size_t count = corner_tick.back() / (fine / points);
        run.published.resize(count);
        for (size_t at = 0; at < count; at++) { Point& p = run.published[at]; p.time = time_of((at + 1) * (fine / points)); p.h = p.time - t0; t0 = p.time; p.x.assign(c.nodes, 0); }
        for (int n = 1; n < c.nodes; n++) {
            if (fixed[n]) { for (Point& p : run.published) p.x[n] = source_value(n, p.time); continue; }
            const auto& s = knots[n];
            size_t j = 0;
            for (Point& p : run.published) {
                while (j + 2 < s.size() && s[j + 1].t < p.time) j++;
                const Knot &from = s[j], &to = s[std::min(j + 1, s.size() - 1)];
                if (to.t == p.time) { p.x[n] = to.x; continue; }
                auto on = [&](double t) { return from.x + (from.order > 0 ? from.d1 * (t - from.t) : 0) + (from.order > 1 ? from.d2 * (t - from.t) * (t - from.t1) : 0); };
                double v = to.x;
                if (to.t > from.t) { const double u = (p.time - from.t) / (to.t - from.t); v = on(p.time) + (to.x - on(to.t)) * (from.order == 0 ? u : from.order == 1 ? u * u : u * u * u); }
                if (j > 0 && j + 2 < s.size() && !from.corner && !to.corner) {
                    const Knot* k = &s[j - 1];
                    const double wide = k[2].t - k[1].t, before = k[1].t - k[0].t, after = k[3].t - k[2].t;
                    if (std::min(before, after) > .24 * wide && std::max(before, after) < 4.1 * wide) {
                        v = 0;
                        for (int a = 0; a < 4; a++) { double w = 1; for (int b = 0; b < 4; b++) if (b != a) w *= (p.time - k[b].t) / (k[a].t - k[b].t); v += w * k[a].x; }
                    }
                }
                p.x[n] = v;
            }
        }
        auto& note = run.count.notes;
        run.count.steps = ticks - taken_back;
        run.count.rejected = taken_back;
        run.count.iterations = rounds;
        note["ticks"] = ticks; note["taken_back"] = taken_back; note["node_visits"] = node_visits; note["device_visits"] = device_visits; note["catching_up"] = catching_up; note["caught_nodes"] = caught_nodes;
        note["device_iterations"] = device_iterations; note["factors"] = factors; note["sweeps"] = sweeps; note["unit_visits"] = unit_visits; note["wakes"] = wakes; note["rounds"] = rounds;
    }
};

} // namespace

IDEA(own, "r7a-own") {
    run.hooks.transient.replace(idea, [](Run& run) { meter = Meter(); auto s = std::make_unique<Own>(run); s->loop(); });
}
