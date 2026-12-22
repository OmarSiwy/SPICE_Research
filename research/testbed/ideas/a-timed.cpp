// idea: a-timed
// name: Candidate A as a program to be timed
// changes: ngspice's steps, one at a time: every device tested (engine/budget.hpp), those that moved evaluated by eights, all
//          devices' own linear models summed into the matrix and the right side, the system solved on a held sparse L in f32
//          with GCR on the exact matrix (mx-incomplete), the point after the last update published (ce-publish). The same
//          arithmetic as ce-budget, ce-publish and mx-incomplete in the testbed's loop, on arrays laid out for it; partials
//          are kept in f32. ce-certify is left out: it saves the assembly of one round in 25
// class: no worse
// bench: tran
// hooks: transient
// term: time_1
// options: direct=0: 1 factors every system exactly (engine/linear.hpp's StaticLU), for circuits whose factor stays thin. volts=0 share=1e-5 relative=1 incomplete=1e-3 (engine/stale.hpp), those of engine/budget.hpp; profile=0: 1 notes the
//          seconds of each part, 2 those inside a solve too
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
#include "../engine/device_free.hpp"
#include <chrono>
#include <cmath>
#include <cstring>
#include <ctime>
#include <functional>
#include <memory>

extern "C" void evaluate_to(const double* card, int kind, size_t count, const double (*points)[4], double* const* out);   // model/lib.zig

namespace {

double cpu_now() { timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }     // the parts: a busy machine does not enter
double seconds_now() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

// The held factor's solver, which asks for the devices' models only when it makes a factor.
struct Solver : DeviceFree {
    std::function<void(Lane&)> fill;
    using DeviceFree::DeviceFree;
    void held_values(const Lane* lane, const Vec& values, Vec& held) override {
        if (lane) fill(const_cast<Lane&>(*lane));
        DeviceFree::held_values(lane, values, held);
    }
};

const int W = 8;
// Terminals: drain, gate, bulk, each against the source; the source's row and column are minus the sums of the others.
struct alignas(64) Asked { double at[3][W]; float weight[3][W], travelled[3][W]; int node[4][W]; };     // node: d, g, b, s
struct alignas(64) Cells { double f[3][W], q[3][W]; float g[9][W], c[9][W]; };                         // f, q: at zero volts of the line

struct Program {
    Run& run;
    const Circuit& c;
    const int N, D, blocks;
    ReplayBudget rule;
    Solver& solver;
    const bool profile, direct;
    StaticLU lu;
    Vec lu_factor;
    std::vector<Asked> asked;
    std::vector<Cells> cells;
    std::vector<Curve> curve;
    Ints device_at;                             // lane of the blocks -> device, devices of one card together
    std::vector<int> stamp_start, stamp_slot, stamp_from;       // by block: where each value of its eight 4 x 4 goes
    int unknown_entries = 0;                    // slots under this are the matrix; the rest the source nodes' rows
    Ints source_row, source_column;             // of those: the source and the unknown
    Vec A;
    struct Past_ { double h = 0; Vec x, Q, I, charge, current; };
    std::vector<Past_> past;                    // newest first, four
    Vec x, target, dx, sum, charge, node_charge, previous;
    std::vector<std::array<double, 4>> limited_at;              // points of devices that did not stand at the iterate
    std::vector<char> was_limited;
    Ints limited_now;
    bool junction = false;
    std::vector<std::vector<int>> wake;         // by card: places
    std::vector<std::vector<std::array<double, 4>>> points;
    std::vector<std::array<double, 40>> made;
    std::vector<double*> out;
    double spent[6] = {};                       // test, evaluate, assemble, solve, publish, bound

    Program(Run& r, Solver& s) : run(r), c(r.circuit), N(c.nodes), D(c.devices.size()), blocks((D + W - 1) / W), rule(ReplayBudget::of(r)), solver(s), profile(r.option("profile", 0)), direct(r.option("direct", 0)),
        asked(blocks), cells(blocks), curve(D), past(4), x(N), target(N), dx(N), sum(N), charge(3 * (size_t)blocks * W + c.capacitors.size()), node_charge(N), previous(N), limited_at(D), was_limited(D), wake(c.cards.size()), points(c.cards.size()) {
        rule.length = r.end;
        if (direct) lu.analyse(run.unknown_rows, run.count);
        for (size_t k = 0; k < c.cards.size(); k++) for (int i = 0; i < D; i++) if (c.devices[i].card == (int)k) device_at.push_back(i);
        for (int b = 0; b < blocks; b++) for (int l = 0; l < W; l++) {
            const int p = b * W + l;
            const int* node = c.devices[device_at[std::min(p, D - 1)]].node;
            const int order[4] = {node[0], node[1], node[3], node[2]};
            for (int k = 0; k < 4; k++) asked[b].node[k][l] = p < D ? order[k] : 0;
        }
        // The matrix is the solver's pattern over the unknowns; behind it the rows of the source nodes.
        const Rows& rows = run.unknown_rows;
        unknown_entries = rows.column.size();
        std::map<std::pair<int, int>, int> extra;
        auto slot = [&](int row, int column) {
            const int v = c.unknown_of[column];
            if (row == 0 || column == 0 || v < 0) return -1;
            const int u = c.unknown_of[row];
            if (u >= 0) return int(std::lower_bound(&rows.column[rows.start[u]], &rows.column[rows.start[u + 1] - 1] + 1, v) - rows.column.data());
            auto [at, fresh] = extra.insert({{c.source_of[row], v}, unknown_entries + (int)extra.size()});
            if (fresh) { source_row.push_back(c.source_of[row]); source_column.push_back(v); }
            return at->second;
        };
        stamp_start = {0};
        for (int b = 0; b < blocks; b++) {
            for (int l = 0; l < W; l++) for (int i = 0; i < 4; i++) for (int k = 0; k < 4; k++) {
                const int s = slot(asked[b].node[i][l], asked[b].node[k][l]);
                if (s >= 0) { stamp_slot.push_back(s); stamp_from.push_back((4 * i + k) * W + l); }
            }
            stamp_start.push_back(stamp_slot.size());
        }
        pair_slot.resize(4 * (c.resistors.size() + c.capacitors.size()));
        size_t at = 0;
        for (const auto* list : {&c.resistors, &c.capacitors}) for (const TwoTerminal& e : *list) for (auto [i, k] : {std::pair<int, int>{e.a, e.a}, {e.a, e.b}, {e.b, e.a}, {e.b, e.b}}) pair_slot[at++] = slot(i, k);
        A.assign(unknown_entries + extra.size(), 0);
        const Point& first = run.history.front();
        for (int p = 0; p < D; p++) keep(p, first.device[device_at[p]].model);
        for (Past_& q : past) {
            q.h = first.h; q.x = first.x; q.I.assign(N, 0); q.current.assign(charge.size(), 0);
            sum_charges(first.x, q.charge, q.Q);
        }
        previous = first.x;
        solver.fill = [this](Lane& lane) { for (int p = 0; p < D; p++) lane.device[device_at[p]].model = whole(p); };
    }
    Ints pair_slot;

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
    Linear whole(int p) const {
        const Asked& a = asked[p / W];
        const Cells& e = cells[p / W];
        const int l = p % W, t[3] = {0, 1, 3};
        Linear m{};
        const double source = 0;
        m.at[2] = source;
        for (int k = 0; k < 3; k++) m.at[t[k]] = a.at[k][l];
        for (int r = 0; r < 3; r++) for (int k = 0; k < 3; k++) {
            const double g = e.g[3 * r + k][l], cc = e.c[3 * r + k][l];
            m.g[4 * t[r] + t[k]] = g; m.g[4 * t[r] + 2] -= g; m.g[8 + t[k]] -= g; m.g[10] += g;
            m.c[4 * t[r] + t[k]] = cc; m.c[4 * t[r] + 2] -= cc; m.c[8 + t[k]] -= cc; m.c[10] += cc;
        }
        return m;
    }

    // Which devices must be evaluated at x: their places, by card.
    void test() {
        for (auto& list : wake) list.clear();
        for (auto& list : points) list.clear();
        limited_now.clear();
        junction = false;
        const float cap = rule.cap;
        const double volt = run.tolerance.volt;
        for (int b = 0; b < blocks; b++) {
            const Asked& a = asked[b];
            double d[3][W];
            for (int l = 0; l < W; l++) { const double s = x[a.node[3][l]]; for (int k = 0; k < 3; k++) d[k][l] = x[a.node[k][l]] - s; }
            unsigned char awake[W];
            for (int l = 0; l < W; l++) {
                float m0 = std::fabs(float(d[0][l] - a.at[0][l])), m1 = std::fabs(float(d[1][l] - a.at[1][l])), m2 = std::fabs(float(d[2][l] - a.at[2][l]));
                const float most = std::max(m0, std::max(m1, m2));
                const bool far = (m0 > volt && a.travelled[0][l] + most > cap) | (m1 > volt && a.travelled[1][l] + most > cap) | (m2 > volt && a.travelled[2][l] + most > cap);
                const float used = (m0 > volt ? a.weight[0][l] * m0 : 0) + (m1 > volt ? a.weight[1][l] * m1 : 0) + (m2 > volt ? a.weight[2][l] * m2 : 0);
                awake[l] = far | !(most <= cap) | !(used * most <= 1) | ((d[0][l] >= 0) != (a.at[0][l] >= 0));
            }
            unsigned long any;
            std::memcpy(&any, awake, 8);
            if (!any) continue;
            for (int l = 0; l < W; l++) if (awake[l] && b * W + l < D) {
                const int p = b * W + l, i = device_at[p];
                const Device& device = c.devices[i];
                std::array<double, 4> before, now, point;
                for (int k = 0; k < 4; k++) { now[k] = x[device.node[k]]; before[k] = was_limited[p] ? limited_at[p][k] : previous[device.node[k]]; }
                double gate = 0;
                for (int k : {0, 2}) gate = std::max(gate, std::fabs((now[1] - now[k]) - (before[1] - before[k])));
                const Limited limited = limit_point(device.sign, gate > .5 ? threshold_at(c.cards[device.card], before.data()) : 0, now.data(), before.data(), point.data());
                junction |= limited.junction;
                if (limited.moved) { limited_now.push_back(p); limited_at[p] = point; run.count.limited++; }
                wake[device.card].push_back(p);
                points[device.card].push_back(point);
            }
        }
        run.count.tests += D;
    }

    void evaluate() {
        for (size_t card = 0; card < wake.size(); card++) {
            const auto& list = wake[card];
            if (list.empty()) continue;
            if (made.size() < list.size()) made.resize(list.size());
            out.resize(list.size());
            for (size_t j = 0; j < list.size(); j++) out[j] = made[j].data();
            evaluate_to(c.cards[card].words, c.cards[card].kernel, list.size(), (const double(*)[4])points[card].data(), out.data());
            for (size_t j = 0; j < list.size(); j++) {
                Linear now, before = whole(list[j]);
                std::memcpy(now.at, points[card][j].data(), 32);
                std::memcpy(now.f, made[j].data(), 320);        // f, g, q, c, as the kernel writes them
                rule.learn(curve[list[j]], now, before);
                keep(list[j], now);
            }
            run.count.evaluations += list.size();
        }
        std::fill(was_limited.begin(), was_limited.end(), 0);
        for (int p : limited_now) was_limited[p] = 1;
    }

    // A = G + a C, and into each node the devices' currents and `a` times their charges at `target`, along their own lines.
    void assemble(double a) {
        std::fill(A.begin(), A.end(), 0);
        std::fill(sum.begin(), sum.end(), 0);
        for (int b = 0; b < blocks; b++) {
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
            for (int k = 0; k < 4; k++) for (int l = 0; l < W; l++) sum[q.node[k][l]] += flow[k][l];
            const double* from = &m[0][0];
            for (int s = stamp_start[b]; s < stamp_start[b + 1]; s++) A[stamp_slot[s]] += from[stamp_from[s]];
        }
        size_t at = 0;
        auto pair = [&](const TwoTerminal& e, double v) {
            const double u = v * (target[e.a] - target[e.b]);
            sum[e.a] += u; sum[e.b] -= u;
            for (double s : {v, -v, -v, v}) { if (pair_slot[at] >= 0) A[pair_slot[at]] += s; at++; }
        };
        for (const TwoTerminal& e : c.resistors) pair(e, 1 / e.value);
        for (const TwoTerminal& e : c.capacitors) pair(e, a * e.value);
    }

    // The charges of every site at `at`, along the devices' lines, and their sums into the nodes.
    void sum_charges(const Vec& at, Vec& site, Vec& node) {
        site.resize(charge.size());
        node.assign(N, 0);
        for (int b = 0; b < blocks; b++) {
            const Asked& q = asked[b];
            const Cells& e = cells[b];
            double* s = &site[3 * W * (size_t)b];
            double d[3][W], rest[W] = {};
            for (int l = 0; l < W; l++) { const double v = at[q.node[3][l]]; for (int k = 0; k < 3; k++) d[k][l] = at[q.node[k][l]] - v; }
            for (int r = 0; r < 3; r++) {
                for (int l = 0; l < W; l++) { double v = e.q[r][l]; for (int k = 0; k < 3; k++) v += e.c[3 * r + k][l] * d[k][l]; s[r * W + l] = v; rest[l] -= v; }
                for (int l = 0; l < W; l++) node[q.node[r][l]] += s[r * W + l];
            }
            for (int l = 0; l < W; l++) node[q.node[3][l]] += rest[l];
        }
        const size_t first = 3 * W * (size_t)blocks;
        for (size_t k = 0; k < c.capacitors.size(); k++) { const TwoTerminal& e = c.capacitors[k]; const double v = e.value * (at[e.a] - at[e.b]); site[first + k] = v; node[e.a] += v; node[e.b] -= v; }
    }

    // ngspice's truncation bound (cktterr.c) over every site: the least, by eights; the roots are taken once at the end.
    Bound bound(const Vec& now, const Vec& current, double h, int order) {
        const Tolerances& t = run.tolerance;
        const double h1 = past[0].h, h2 = past[1].h;
        const Vec &q1 = past[0].charge, &q2 = past[1].charge, &q3 = past[2].charge, &i1 = past[0].current;
        const size_t n = now.size();
        double first[W], second[W];
        std::fill(first, first + W, 1e300); std::fill(second, second + W, 1e300);
        auto site = [&](size_t s, int l) {
            const double limit = t.current + t.rel * std::max(std::fabs(current[s]), std::fabs(i1[s]));
            const double held = t.rel * std::max(std::max(std::fabs(now[s]), std::fabs(q1[s])), t.charge) / h;
            const double tolerance = t.truncation * std::max(limit, held);
            const double a = (now[s] - q1[s]) / h, b = (q1[s] - q2[s]) / h1, e = (q2[s] - q3[s]) / h2;
            const double ab = (a - b) / (h + h1), be = (b - e) / (h1 + h2);
            const double two = tolerance / std::max(t.current, .08333333333 * std::fabs((ab - be) / (h + h1 + h2)));
            second[l] = two < second[l] ? two : second[l];
            if (order == 1) { const double one = tolerance / std::max(t.current, .5 * std::fabs(ab)); first[l] = one < first[l] ? one : first[l]; }
        };
        size_t s = 0;
        for (; s + W <= n; s += W) for (int l = 0; l < W; l++) site(s + l, l);
        for (; s < n; s++) site(s, 0);
        run.count.step_charges += n;
        Bound out;
        for (int l = 0; l < W; l++) { out.first = std::min(out.first, first[l]); out.second = std::min(out.second, second[l]); }
        out.second = std::sqrt(out.second);
        return out;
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

    void go() {
        const Tolerances& t = run.tolerance;
        std::vector<Lane> hold(1, run.make_lane());
        hold[0].A.assign(unknown_entries, 0);
        Vec y(c.unknowns), history(N), source_current(c.sources.size()), site_current(charge.size()), next_x(N);
        double clock = 0;
        auto lap = [&](int part) { if (profile) { const double now = cpu_now(); spent[part] += now - clock; clock = now; } };
        while (true) {
            Clock before = run.clock;
            const Step step = run.hooks.propose(run, before);
            const double h = step.h, time = before.time + h, a = step.order == 1 ? 1 / h : 2 / h, q1 = -a, i1 = step.order == 1 ? 0 : -1;
            Lane& lane = hold[0];
            lane.formula = {};
            lane.formula.a = a;
            const Past_ &one = past[0], &two = past[1];
            const double slope = h / one.h;
            for (int n = 0; n < N; n++) x[n] = one.x[n] + slope * (one.x[n] - two.x[n]);
            for (int n = 0; n < N; n++) history[n] = q1 * one.Q[n] + i1 * one.I[n];
            int iterations = 0;
            bool good = false;
            if (profile) clock = cpu_now();
            while (true) {
                test();
                lap(0);
                evaluate();
                lap(1);
                target = x;
                for (size_t s = 0; s < c.sources.size(); s++) target[c.sources[s].node] = run.source_at(s, time);
                assemble(a);
                std::copy(A.begin(), A.begin() + unknown_entries, lane.A.begin());
                std::copy(x.begin(), x.end(), lane.x.begin());
                for (int u = 0; u < c.unknowns; u++) { const int n = c.node_of[u]; y[u] = -(sum[n] + history[n]); }
                lap(2);
                std::swap(run.window, hold);
                if (direct) {
                    if (!lu.factor(run.window[0].A, lu_factor, run.count)) refuse("singular matrix");
                    lu.solve(run.window[0].A, lu_factor, y, run.count);
                } else {
                    if (!solver.factor(run.window[0].A, run.window[0].factor, run.count)) refuse("singular matrix");
                    solver.solve(run.window[0].A, run.window[0].factor, y, run.count);
                }
                std::swap(run.window, hold);
                iterations++;
                run.count.iterations++;
                run.count.rounds++;
                lap(3);
                std::fill(dx.begin(), dx.end(), 0);
                for (size_t s = 0; s < c.sources.size(); s++) { const int n = c.sources[s].node; dx[n] = target[n] - x[n]; }
                for (int u = 0; u < c.unknowns; u++) dx[c.node_of[u]] = y[u];
                double worst = 0;
                for (int n = 1; n < N; n++) {
                    next_x[n] = x[n] + dx[n];
                    const double over = std::fabs(dx[n]) / (t.rel * std::max(std::fabs(next_x[n]), std::fabs(x[n])) + t.volt);
                    if (!(over <= worst)) worst = over;
                }
                Vec into(c.sources.size());
                for (size_t s = 0; s < c.sources.size(); s++) into[s] = sum[c.sources[s].node] + history[c.sources[s].node];
                for (size_t k = 0; k < source_row.size(); k++) into[source_row[k]] += A[unknown_entries + k] * y[source_column[k]];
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
            sum_charges(x, charge, node_charge);
            for (size_t s = 0; s < charge.size(); s++) site_current[s] = a * charge[s] + q1 * past[0].charge[s] + i1 * past[0].current[s];
            lap(4);
            const Bound limit = bound(charge, site_current, h, before.order);
            Clock after = before;
            const bool kept = run.hooks.judge(run, after, step, limit);
            lap(5);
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
    }
};

} // namespace

IDEA(program, "a-timed") {
    StaleOptions o = StaleOptions::device_free();
    o.volts = 0; o.share = 1e-5; o.relative = true; o.incomplete = 1e-3;
    auto solver = std::make_shared<Solver>(run, StaleOptions::from(run, o));
    run.install_solver(idea, solver);
    run.hooks.transient.replace(idea, [solver](Run& run) {
        static std::function<void(Run&)> kept;  // its formulas are ngspice's: the converged judge may follow it
        kept = std::move(run.hooks.transient.call);
        run.hooks.transient.call = nullptr;
        const std::shared_ptr<Solver> held = solver;
        stale_parts = run.option("profile", 0) > 1;
        const double from = seconds_now();
        Program program(run, *held);
        const double begun = seconds_now();
        program.go();
        auto& notes = run.count.notes;
        notes["loop_s"] = seconds_now() - begun;
        notes["setup_s"] = begun - from;
        const char* names[6] = {"test_s", "evaluate_s", "assemble_s", "linear_s", "publish_s", "bound_s"};
        if (program.profile) for (int k = 0; k < 6; k++) notes[names[k]] = program.spent[k];
    });
}
