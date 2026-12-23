// idea: r7a-clocks
// name: Every wire net on its own step, on one balance of charge
// changes: the whole time loop. A row is the integral of ngspice's: charge at the node plus the static charge that left it since
//          the start. Only nets that are due, or that their neighbours' charge has moved by over `tau`, are solved at a tick;
//          the others are read off their curves. Lengths come from each node's own third difference, ends lie on powers of two
//          of the finest tick
// class: accuracy
// bench: tran
// hooks: transient
// term: evaluations, factor, solve, assembly, bound
// options: tau=5e-4 (V); longest=8 (in ngspice's longest steps); wake=0.5 (of tau); foresee=1.5 (a curve may miss its next point by
//          so many tau); reject=3; edge=0.02 (V, the same as tau for steps under floor: ngspice's longest step over floor=1); 
//          least=8 (no step under 1/8 of ngspice's longest for an edge's sake); settle=1e-3 (V, Newton's last update); damp=2; grip=1 (0: a resting net is taken as held by
//          nothing); cut=0.001 (of the thinned factor); ramp=16 (ticks from corner to corner of a moving
//          source, at least); unit=64 (nodes of a
//          net that steps as one); fit=1 (damped rule for stiff wires; 2: for channels too;
//          0: none); damping=0.0625; gain=0 (1: a net is told more
//          closely by gain times what the gates on it amplify, to the gain_power=1); third=3 (stiffness up to
//          which currents are integrated to third order; 0: the trapezoid);
//          together=0 (1: every net on the shortest step of all, as ngspice);
//          under_way=1 (up to so many times closer a net that moves by over 10 tau a step);
//          linear=1e-5 (of the largest update, where a tick's solve stops); doubt=0 (share of the last miss that a smaller one cannot undo); mesh_tau=1 (of tau, for the curves of a supply mesh); mesh=1 (0: every node of a supply mesh on its own step); held=1 (0: evaluate before the first solve
//          of a tick); forecast=2 (1: without their own capacitance; 0: a mesh visits its
//          transistors);
//          rounds_of_wakes=2 (after so many solves of a tick a net joins only when it is 4 times further off)
// kill: research/round7/a/B.md, Line
// record: research/round7/a/B.md, Result: visits 0.33 and 0.26 on the layouts at 0.55 of ngspice's error; at the edge on amplifiers
#include "../engine/budget.hpp"
#include "../engine/sparse_factor.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <memory>

#include <x86intrin.h>
namespace {

// Cycles by part, exclusive of the parts inside; read when clock=1.
struct Meter {
    double spent[16] = {};
    int at = 0;
    unsigned long long since = __rdtsc();
    int turn(int to) { const unsigned long long t = __rdtsc(); spent[at] += t - since; since = t; const int was = at; at = to; return was; }
};
Meter meter;
struct In { int was; explicit In(int part) : was(meter.turn(part)) {} ~In() { meter.turn(was); } };
enum { OTHER, SCAN, TAKE, CATCH, TEST, EVALUATE, ASSEMBLE, FACTOR, SWEEP, PRODUCT, WEIGH, LENGTH, KEEP, EXPECT, WRITE, PARTS };
const char* const PART[PARTS] = {"other", "scan", "take", "catch", "test", "evaluate", "assemble", "factor", "sweep", "product", "weigh", "length", "keep", "expect", "write"};

typedef int64_t Tick;

struct Knot { double t, x; bool corner; double d1 = 0, d2 = 0, t1 = 0; int order = 0; };    // corner: a new curve begins here; then the curve drawn from here on

struct Clocks {
    Run& run;
    const Circuit& c;
    const double tau, longest, wake, foresee, reject, settle, grip, cut, edge, floor_length, least_length, repay, mesh_tau, doubt, linear, third, damping, weigh_gain, gain_power, under_way;
    const bool together;
    const int damp, ramp, most_unit, fit, whole_mesh, first_held, forecast, rounds;
    static const int fine = 1024;                       // ticks in ngspice's longest step

    // An element is a transistor, a resistor or a capacitor. Of each terminal: the static charge that went through it up to
    // `seen`, the static current then, and what its node expects of it from the node's last solve on.
    struct Leg { double through = 0, current = 0, through0 = 0, current0 = 0, older = 0, older0 = 0, base = 0, rate = 0, beyond = 0, from = 0, self = 0; };
    struct Element { double seen = 0, seen0 = 0, step = 0, step0 = 0; int damped = 0; int legs = 0; int first = 0; };
    std::vector<Element> element;
    std::vector<Leg> leg;
    Ints node_of_leg;
    std::vector<Ints> at;                               // node -> elements
    std::vector<Ints> reads;                            // the same less a mesh's transistors: what a solve of the node visits
    int devices, resistors;

    Lane lane;                                          // holds the transistors' models and x
    std::vector<Curve> curve;
    ReplayBudget rule;

    std::vector<std::vector<Knot>> knots;               // by node
    Vec debt;                                           // by node: charge its balance still owes, repaid by no more than tau a step
    Vec start_charge, since, imbalance, held_c, held_g, held_w;
    Ints unit_of, moving;                               // node -> unit or -1; node -> slot in the trial
    std::vector<Ints> unit;
    // A supply mesh does not visit its transistors: each leaves there what it will bring (its charge at its own last visit, and
    // the rate), summed by node: sum0 + sum1 t. What a visit brings beyond that is the mesh's imbalance, off0 + off1 t.
    std::vector<char> mesh;                             // by node
    Vec sum0, sum1, sums, off0, off1;               // and sums x: the transistors' own capacitance there follows the node
    std::vector<char> hangs;                            // by unit: the net is tied to a source by wires
    std::vector<Tick> due;
    Vec want;                                           // by unit, seconds
    std::vector<char> source_bends;

    Vec corner;                                         // breakpoints and the ticks they lie on
    std::vector<Tick> corner_tick;
    Ints order_of;                                      // node -> place in the order of elimination

    long ticks = 0, taken_back = 0, node_visits = 0, device_visits = 0, wire_visits = 0, catching_up = 0, wakes = 0, late = 0, mesh_visits = 0, caught_nodes = 0, device_iterations = 0, node_iterations = 0;
    double lu_products = 0, lu_entries = 0, sweep_entries = 0, product_entries = 0, vector_entries = 0, unit_visits = 0;
    long sweeps = 0, factors = 0, unsettled = 0;

    explicit Clocks(Run& r) : run(r), c(r.circuit), tau(r.option("tau", 5e-4)), longest(r.option("longest", 8)), wake(r.option("wake", .5)),
        foresee(r.option("foresee", 1.5)), reject(r.option("reject", 3)), settle(r.option("settle", 1e-3)), grip(r.option("grip", 1)), cut(r.option("cut", .001)), edge(r.option("edge", 2e-2)), floor_length(r.longest_step / r.option("floor", 1)), least_length(r.longest_step / r.option("least", 8)), repay(r.option("repay", 1)), mesh_tau(r.option("mesh_tau", 1)), doubt(r.option("doubt", 0)), linear(r.option("linear", 1e-5)), third(r.option("third", 3)), damping(r.option("damping", 1. / 16)), weigh_gain(r.option("gain", 0)), gain_power(r.option("gain_power", 1)), under_way(r.option("under_way", 1)), together(r.option("together", 0)),
        damp(r.option("damp", 2)), ramp(r.option("ramp", 16)), most_unit(r.option("unit", 64)), fit(r.option("fit", 1)), whole_mesh(r.option("mesh", 1)), first_held(r.option("held", 1)), forecast(r.option("forecast", 2)), rounds(r.option("rounds_of_wakes", 2)), rule(ReplayBudget::of(r)) {}

    // ---- time ----
    double time_of(Tick k) const {
        const size_t s = std::min<size_t>(std::upper_bound(corner_tick.begin(), corner_tick.end(), k) - corner_tick.begin(), corner.size() - 1);
        const double u = double(k - corner_tick[s - 1]) / double(corner_tick[s] - corner_tick[s - 1]);
        return corner[s - 1] + u * (corner[s] - corner[s - 1]);
    }
    Tick tick_at(double t) const {                      // the last tick not after t
        if (t >= corner.back()) return corner_tick.back();
        const size_t s = std::max<size_t>(1, std::upper_bound(corner.begin(), corner.end(), t) - corner.begin());
        return corner_tick[s - 1] + Tick((t - corner[s - 1]) / (corner[s] - corner[s - 1]) * (corner_tick[s] - corner_tick[s - 1]));
    }
    Tick end_of_step(Tick now, double length) const {
        const Tick to = std::max(now + 1, tick_at(time_of(now) + length));
        Tick grain = 1;
        while (2 * grain <= to - now) grain *= 2;
        return std::min(corner_tick.back(), to / grain * grain);
    }

    // ---- curves ----
    double source_value(int n, double t) const { return n == 0 ? 0 : run.source_at(c.source_of[n], t); }
    bool known(int n) const { return unit_of[n] < 0; }
    // What a node does until its next solve: the parabola through its last knot and two before it, each a good part of the
    // coming step away from the next, so that the noise of two near ones is not carried far.
    struct Way { double t = 0, x = 0, d1 = 0, d2 = 0, t1 = 0; int points = 1, order = 0; };   // order: 0 the last value, 1 the line, 2 the parabola
    std::vector<Way> way;
    Ints next_order;
    void aim(int n, double reach, int order = 2) {
        const auto& k = knots[n];
        const double gap = reach / 3;
        Way& w = way[n];
        w = Way();
        w.t = k.back().t; w.x = k.back().x;
        int j = k.size() - 1, one = -1, two = -1;
        while (j > 0 && !k[j].corner) { j--; if (one < 0) { if (w.t - k[j].t >= gap || k[j].corner || j == 0) one = j; } else if (k[one].t - k[j].t >= gap || k[j].corner || j == 0) { two = j; break; } }
        if (one < 0) return;
        w.points = 2; w.order = std::min(order, 1);
        w.t1 = k[one].t;
        w.d1 = (w.x - k[one].x) / (w.t - k[one].t);
        // The first interval of a curve can be far shorter than the reach: then its slope alone is used.
        if (two < 0 || k[one].t - k[two].t < gap / 4) return;
        w.points = 3; w.order = order;
        w.d2 = (w.d1 - (k[one].x - k[two].x) / (k[one].t - k[two].t)) / (w.t - k[two].t);
    }
    void draw(int n) { Knot& k = knots[n].back(); const Way& w = way[n]; k.d1 = w.d1; k.d2 = w.d2; k.t1 = w.t1; k.order = w.order; }
    double ahead(int n, double t) const {               // a node's curve at t, which is not before its last knot
        if (known(n)) return source_value(n, t);
        const Way& w = way[n];
        return along(w, w.order, t);
    }
    static double along(const Way& w, int order, double t) {
        return w.x + (order > 0 ? w.d1 * (t - w.t) : 0) + (order > 1 ? w.d2 * (t - w.t) * (t - w.t1) : 0);
    }
    double slope(int n, double t) const {
        if (known(n)) { if (n == 0) return 0; const double d = 1e-15; return (source_value(n, t + d) - source_value(n, t)) / d; }
        const Way& w = way[n];
        return (w.order > 0 ? w.d1 : 0) + (w.order > 1 ? w.d2 * ((t - w.t) + (t - w.t1)) : 0);
    }

    // ---- elements ----
    int node(int e, int r) const { return node_of_leg[element[e].first + r]; }
    double conductance(int e) const { return 1 / c.resistors[e - devices].value; }
    double farads(int e) const { return c.capacitors[e - devices - resistors].value; }
    // Static current and charge into each terminal at voltages v, by the model that the element holds.
    void values(int e, const double* v, double* i, double* q) const {
        if (e < devices) {
            const Linear& m = lane.device[e].model;
            for (int r = 0; r < 4; r++) {
                i[r] = m.f[r]; q[r] = m.q[r];
                for (int k = 0; k < 4; k++) { i[r] += m.g[4 * r + k] * (v[k] - m.at[k]); q[r] += m.c[4 * r + k] * (v[k] - m.at[k]); }
            }
        } else if (e < devices + resistors) { i[0] = conductance(e) * (v[0] - v[1]); i[1] = -i[0]; q[0] = q[1] = 0; }
        else { i[0] = i[1] = 0; q[0] = farads(e) * (v[0] - v[1]); q[1] = -q[0]; }
    }
    double partial(int e, int r, int k, double weight) const {       // of charge plus weight * current
        if (e < devices) { const Linear& m = lane.device[e].model; return m.c[4 * r + k] + weight * m.g[4 * r + k]; }
        const double y = e < devices + resistors ? weight * conductance(e) : farads(e);
        return r == k ? y : -y;
    }
    // The charge that passed in h: h (w i(t) + old i(t - h) + older i(before that)).
    // Over an edge the parabola through the three currents (Adams and Moulton's third order), which costs no more than the
    // trapezoid and leaves out its error, h^3 / 12 i''. It is stable to s = 6 (s: h times conductance over capacitance), so it is
    // used up to s = `third`. A wire's two ends relax onto each other far faster than any step, and so does a node that a
    // strong channel holds; there the trapezoid swings for ever. 9/16, 3/8 and 1/16 of the three currents (Ascher, Ruuth and
    // Wetton's MCNAB) are of second order too and leave a third of a swing after a step.
    struct Rule { double w, old, older; };
    Vec net_c, net_g;                                   // by unit: capacitance, and what its transistors conduct
    double stiffness(int e, double h) const {
        double s = 0;
        if (e < devices) { for (int r : {0, 2}) { const int n = node(e, r); if (!known(n)) s = std::max(s, h * net_g[unit_of[n]] / std::max(net_c[unit_of[n]], 1e-19)); } }    // of the net: its wires move it as one
        else for (int r = 0; r < 2; r++) { const int n = node(e, r); if (!known(n)) s += h * conductance(e) / std::max(held_c[n], 1e-19); }
        return s;
    }
    Rule rule_of(int e, double h, bool twice = false) const {
        const Element& s = element[e];
        if (e >= devices + resistors) return {.5, .5, 0};
        if (s.damped > 0) return {1, 0, 0};
        const double before = twice ? s.step0 : s.step, stiff = stiffness(e, h);
        if (before > 0 && (e >= devices ? fit && stiff > 2 : fit > 1 && stiff > third)) {
            const double b = std::min(damping, .25 * before / h);
            return {.5 + b, .5 - b * (1 + h / before), b * h / before};
        }
        if (stiff < third && before > 0 && h <= 2.01 * before && before <= 4.01 * h) return {.5 - h / (6 * (h + before)), .5 + h / (6 * before), -h * h / (6 * before * (h + before))};
        return {.5, .5, 0};
    }
    // What an error of a net does to the nets behind it in a step of h: a gate's transconductance over what holds the drain's
    // net. A net is told as much more closely as it is amplified; to most of a digital circuit that is by nothing.
    Vec gain;                                           // by unit, at least 1
    double gain_of(int u, double h) const {
        double most = 1;
        for (int n : unit[u]) if (!mesh[n]) for (int e : at[n]) if (e < devices && node(e, 1) == n) {
            for (int r : {0, 2}) {
                const int m = node(e, r);
                if (known(m) || mesh[m] || unit_of[m] == u) continue;
                most = std::max(most, h * std::fabs(partial(e, r, 1, 1) - partial(e, r, 1, 0)) / (net_c[unit_of[m]] + h * net_g[unit_of[m]]));
            }
        }
        return most;
    }
    // What does not wait for the new current.
    static double old_part(const Rule& k, const Leg& l, double h, bool twice) {
        return (twice ? l.through0 : l.through) + h * (k.old * (twice ? l.current0 : l.current) + k.older * (twice ? l.older0 : l.older));
    }

    // The transistors of `list` stand at lane.x from now on: replayed where the budget allows. `limit` false: no limiting.
    bool stand(const Ints& list, bool limit = true) {
        In part(TEST);
        Ints awake;
        std::vector<std::array<double, 4>> points;
        bool limited_any = false;
        for (int e : list) {
            if (e >= devices) continue;
            std::array<double, 4> point;
            bool limited = false;
            if (limit) limited = run.device_point(lane, e, point);
            else for (int k = 0; k < 4; k++) point[k] = lane.x[c.devices[e].node[k]];
            limited_any |= limited;
            DeviceState& d = lane.device[e];
            run.count.tests++;
            if (!limited && rule.replays(curve[e], point.data(), d.model.at)) { std::copy(point.begin(), point.end(), d.point); continue; }
            awake.push_back(e);
            points.push_back(point);
        }
        std::vector<Linear> before(awake.size());
        for (size_t j = 0; j < awake.size(); j++) before[j] = lane.device[awake[j]].model;
        { In inside(EVALUATE); run.evaluate_devices(lane, awake, points); }
        for (size_t j = 0; j < awake.size(); j++) rule.learn(curve[awake[j]], lane.device[awake[j]].model, before[j]);
        return limited_any;
    }

    // ---- set up ----
    void prepare() {
        run.lanes_made = 0;
        lane = run.make_lane();
        const Point& first = run.history.front();
        lane.x = first.x;
        lane.device = first.device;
        rule.length = run.end;
        curve.assign(c.devices.size(), Curve());
        devices = c.devices.size(); resistors = c.resistors.size();
        const int all = devices + resistors + c.capacitors.size();
        element.resize(all);
        at.assign(c.nodes, {});
        auto join = [&](int e, const int* n, int legs) {
            element[e].legs = legs; element[e].first = node_of_leg.size(); element[e].damped = damp;
            for (int r = 0; r < legs; r++) { node_of_leg.push_back(n[r]); if (at[n[r]].empty() || at[n[r]].back() != e) at[n[r]].push_back(e); }
        };
        for (int e = 0; e < devices; e++) join(e, c.devices[e].node, 4);
        for (int e = 0; e < resistors; e++) { const int n[2] = {c.resistors[e].a, c.resistors[e].b}; join(devices + e, n, 2); }
        for (size_t e = 0; e < c.capacitors.size(); e++) { const int n[2] = {c.capacitors[e].a, c.capacitors[e].b}; join(devices + resistors + e, n, 2); }
        leg.assign(node_of_leg.size(), Leg());
        // Units: nodes tied by resistors, except where the net hangs on a source or is a mesh.
        Ints root(c.nodes);
        for (int n = 0; n < c.nodes; n++) root[n] = n;
        std::function<int(int)> find = [&](int n) { while (root[n] != n) n = root[n] = root[root[n]]; return n; };
        for (const TwoTerminal& r : c.resistors) root[find(r.a)] = find(r.b);
        Ints size(c.nodes, 0);
        std::vector<char> tied(c.nodes, 0);
        for (int n = 0; n < c.nodes; n++) { size[find(n)]++; if (n == 0 || c.source_of[n] >= 0) tied[find(n)] = 1; }
        unit_of.assign(c.nodes, -1);
        Ints made(c.nodes, -1);
        for (int n = 1; n < c.nodes; n++) {
            if (c.source_of[n] >= 0) continue;
            const int f = find(n);
            const bool own = !whole_mesh && (tied[f] || size[f] > most_unit);
            if (own || made[f] < 0) { made[f] = unit.size(); unit.push_back({}); hangs.push_back(tied[f]); }
            unit_of[n] = made[f];
            unit[made[f]].push_back(n);
        }
        mesh.assign(c.nodes, 0);
        for (Vec* v : {&sum0, &sum1, &sums, &off0, &off1}) v->assign(c.nodes, 0);
        for (int n = 1; n < c.nodes; n++) if (unit_of[n] >= 0 && forecast) mesh[n] = hangs[unit_of[n]] && (int)unit[unit_of[n]].size() > most_unit;
        reads = at;
        for (int n = 1; n < c.nodes; n++) if (mesh[n]) reads[n].erase(std::remove_if(reads[n].begin(), reads[n].end(), [&](int e) { return e < devices; }), reads[n].end());
        // Corners, and the ticks between them.
        corner = run.breakpoints;
        corner_tick.assign(1, 0);
        for (size_t s = 1; s < corner.size(); s++) corner_tick.push_back(corner_tick.back() + fine * Tick(std::max(1., std::ceil((corner[s] - corner[s - 1]) / run.longest_step - 1e-6))));
        // Order of elimination: once, on the whole pattern.
        std::vector<Ints> neighbours(c.unknowns);
        const Rows& rows = run.unknown_rows;
        for (int u = 0; u < c.unknowns; u++) for (int p = rows.start[u]; p < rows.start[u + 1]; p++) if (rows.column[p] != u) neighbours[u].push_back(rows.column[p]);
        const Ints order = StaticLU().order(neighbours);
        order_of.assign(c.nodes, -1);
        for (int k = 0; k < c.unknowns; k++) order_of[c.node_of[order[k]]] = k;

        knots.resize(c.nodes); way.resize(c.nodes); bend_was.assign(c.nodes, {0, 0, 0}); next_order.assign(c.nodes, 0);
        debt.assign(c.nodes, 0); start_charge.assign(c.nodes, 0); since.assign(c.nodes, 0); imbalance.assign(c.nodes, 0);
        held_c.assign(c.nodes, 0); held_g.assign(c.nodes, 0); held_w.assign(c.nodes, 0);
        for (int n = 1; n < c.nodes; n++) if (!known(n)) { knots[n].push_back({0, lane.x[n], true}); aim(n, 0); draw(n); }
        for (int n = 0; n < c.nodes; n++) if (known(n)) lane.x[n] = source_value(n, 0);
        due.assign(unit.size(), 0);
        want.assign(unit.size(), run.longest_step / 8);
        for (size_t u = 0; u < unit.size(); u++) due[u] = end_of_step(0, want[u]);
        for (int e = 0; e < all; e++) {
            double v[4] = {}, i[4] = {}, q[4] = {};
            for (int r = 0; r < element[e].legs; r++) v[r] = lane.x[node(e, r)];
            values(e, v, i, q);
            for (int r = 0; r < element[e].legs; r++) { leg[element[e].first + r].current = i[r]; start_charge[node(e, r)] += q[r]; }
        }
        gain.assign(unit.size(), 1);
        net_c.assign(unit.size(), 0); net_g.assign(unit.size(), 0);
        for (int n = 1; n < c.nodes; n++) if (!known(n)) expect(n, 0);
        for (int e = 0; e < devices; e++) leave_word(e, 0);
        for (int n = 0; n < c.nodes; n++) off0[n] = off1[n] = 0;
    }

    // After a solve of node n at t: what each element will bring it if everything goes on as it goes now.
    void expect(int n, double t) {
        In part(EXPECT);
        since[n] = t; imbalance[n] = 0;
        const int u = unit_of[n];
        net_c[u] -= held_c[n]; net_g[u] -= held_g[n];
        held_c[n] = held_g[n] = held_w[n] = 0;
        for (int e : reads[n]) {
            const int legs = element[e].legs;
            double v[4], i[4], q[4], move[4];
            for (int r = 0; r < legs; r++) { v[r] = lane.x[node(e, r)]; move[r] = slope(node(e, r), t); }
            values(e, v, i, q);
            for (int r = 0; r < legs; r++) if (node(e, r) == n) {
                Leg& l = leg[element[e].first + r];
                l.base = q[r] + l.through; l.rate = i[r]; l.beyond = 0;
                for (int k = 0; k < legs; k++) {
                    l.rate += partial(e, r, k, 0) * move[k];
                    if (node(e, k) != n) continue;
                    held_c[n] += partial(e, r, k, 0);
                    (e < devices ? held_g : held_w)[n] += partial(e, r, k, 1) - partial(e, r, k, 0);
                }
            }
        }
        net_c[u] += held_c[n]; net_g[u] += held_g[n];
    }

    // A transistor visited at t tells the meshes it hangs on what it will bring them.
    void leave_word(int e, double t) {
        In part(EXPECT);
        bool any = false;
        for (int r = 0; r < 4; r++) any |= mesh[node(e, r)];
        if (!any) return;
        double v[4], i[4], q[4], move[4];
        for (int r = 0; r < 4; r++) { v[r] = lane.x[node(e, r)]; move[r] = slope(node(e, r), t); }
        values(e, v, i, q);
        for (int r = 0; r < 4; r++) {
            const int n = node(e, r);
            if (!mesh[n]) continue;
            Leg& l = leg[element[e].first + r];
            double rate = i[r], self = 0;
            for (int k = 0; k < 4; k++) if (node(e, k) == n && forecast > 1) self += partial(e, r, k, 0); else rate += partial(e, r, k, 0) * move[k];
            const double base = q[r] + l.through - self * v[r];
            const double beyond = q[r] + l.through - l.base - l.rate * (t - l.from) - l.self * v[r], faster = rate - l.rate;
            sums[n] += self - l.self;
            l.self = self;
            off0[n] += beyond - faster * t; off1[n] += faster;
            sum0[n] += (base - rate * t) - (l.base - l.rate * l.from); sum1[n] += faster;
            l.base = base; l.rate = rate; l.from = t;
        }
    }

    // ---- a tick ----
    Ints rows_, active;                                 // the nodes that are solved; the elements that are read
    std::vector<char> in_active, in_unit, listed, caught;
    Vec ties;                                           // by unit: conductance to its sources
    Ints units_in, touched_nodes;
    Vec trial;                                          // imbalance by node in this trial
    std::vector<char> is_touched;
    Ints asked;                                         // nets that wait for the next tick

    void take_elements(int n) { In part(TAKE); for (int e : reads[n]) if (!in_active[e]) { in_active[e] = 1; active.push_back(e); for (int r = 0; r < element[e].legs; r++) { const int m = node(e, r); if (moving[m] < 0) lane.x[m] = ahead(m, now); } } }
    double now = 0, last = 0;                           // of this tick and of the one before

    void take_unit(int u) {
        in_unit[u] = 1;
        units_in.push_back(u);
        for (int n : unit[u]) { lane.x[n] = ahead(n, now); moving[n] = rows_.size(); rows_.push_back(n); }
        for (int n : unit[u]) take_elements(n);
    }

    // A net that was at rest: its curve held up to the last tick, so its step begins there. The long step up to that tick is
    // solved for this net alone, its neighbours on their curves: a curve that was a little wrong for long has let a charge
    // through a strong channel that is no error of the node now, and repaying it later would move the node.
    void catch_up(int u) { catch_up(Ints{u}); }
    void catch_up(const Ints& asked_for) {
        Ints units;
        for (int u : asked_for) if (knots[unit[u][0]].back().t < last) units.push_back(u);
        if (units.empty()) return;
        In part(CATCH);
        const Ints other_rows = std::move(rows_), other_active = std::move(active);
        const double other_now = now;
        for (int n : other_rows) moving[n] = -1;
        rows_.clear(); active.clear();
        now = last;
        std::vector<std::pair<int, double>> kept;
        // A net that this disturbs, one behind a strong channel, is caught up with it.
        for (size_t have = 0; have < units.size();) {
        for (; have < units.size(); have++) { rows_.insert(rows_.end(), unit[units[have]].begin(), unit[units[have]].end()); caught[units[have]] = 1; }
        for (int e : active) listed[e] = 1;
        const size_t had = kept.size();
        for (int n : rows_) for (int e : reads[n]) if (!listed[e]) { listed[e] = 1; active.push_back(e); for (int r = 0; r < element[e].legs; r++) kept.push_back({node(e, r), lane.x[node(e, r)]}); }
        for (int e : active) listed[e] = 0;
        for (size_t k = had; k < kept.size(); k++) if (moving[kept[k].first] < 0) lane.x[kept[k].first] = ahead(kept[k].first, last);
        for (size_t k = 0; k < rows_.size(); k++) moving[rows_[k]] = k;
        Vec dx;
        for (int it = 0; it < 3; it++) {
            stand(active, false);
            const double most = step(dx);
            if (!(most < .3)) break;
            for (size_t k = 0; k < rows_.size(); k++) lane.x[rows_[k]] += dx[k];
            if (most < settle) break;
        }
        weigh(false);
        const Ints list = touched_nodes;
        for (int n : list) { const int u = unit_of[n]; if (!caught[u] && knots[n].back().t < last && off_by(u, .5 * (other_now - last)) > wake * tau / gain[u]) { caught[u] = 1; units.push_back(u); } }
        }
        for (int u : units) caught[u] = 0;
        weigh(true);
        for (int n : rows_) debt[n] = left_owing(n);
        for (int e : active) {
            double v[4] = {}, i[4] = {}, q[4] = {};
            for (int r = 0; r < element[e].legs; r++) v[r] = lane.x[node(e, r)];
            values(e, v, i, q);
            pass(e, last, i);
            if (e < devices) { leave_word(e, last); catching_up++; }
        }
        caught_nodes += rows_.size();
        for (int n : rows_) { moving[n] = -1; knots[n].push_back({last, lane.x[n], false}); }
        for (int n : rows_) { aim(n, other_now - last, way[n].order); draw(n); }
        for (int n : rows_) expect(n, last);
        for (int n : rows_) if (mesh[n]) off0[n] = off1[n] = 0;
        for (size_t k = kept.size(); k-- > 0;) lane.x[kept[k].first] = kept[k].second;
        rows_ = other_rows; active = other_active; now = other_now;
        for (size_t k = 0; k < rows_.size(); k++) moving[rows_[k]] = k;
    }
    // The ledger: static charge through every terminal from the last visit to t.
    // Twice at one t, because a second net caught up to it: the first answer is taken back.
    void pass(int e, double t, const double* i) {
        Element& s = element[e];
        const bool first = t > s.seen;
        if (first) {
            for (int r = 0; r < s.legs; r++) { Leg& l = leg[s.first + r]; l.through0 = l.through; l.current0 = l.current; l.older0 = l.older; }
            s.step0 = s.step; s.seen0 = s.seen; s.seen = t; s.step = t - s.seen0;
        }
        const double h = t - s.seen0;
        const Rule k = rule_of(e, h, true);
        for (int r = 0; r < s.legs; r++) {
            Leg& l = leg[s.first + r];
            const double through = old_part(k, l, h, true) + h * k.w * i[r];
            const int n = node(e, r);
            if (!first && !known(n) && moving[n] < 0 && knots[n].back().t == t) debt[n] += through - l.through;     // solved before with the old one
            l.through = through; l.current = i[r]; l.older = l.current0;
        }
        if (!first) return;
        if (s.damped > 0) s.damped--;
    }
    double left_owing(int n) const {
        const double most = repay * tau * (held_c[n] + .5 * (now - knots[n].back().t) * (held_g[n] + held_w[n]));
        return debt[n] - std::clamp(debt[n], -most, most);
    }

    // One Newton step over rows_: fills dx. Returns the largest update.
    double step(Vec& dx) {
        In part(ASSEMBLE);
        const int n = rows_.size();
        Rows m;
        m.n = n;
        m.start.assign(1, 0);
        const Pattern& p = c.pattern;
        static Ints place;
        place.resize(p.entries());
        for (int k = 0; k < n; k++) {
            const int row = rows_[k];
            for (int s = p.row_start[row]; s < p.row_start[row + 1]; s++) if (moving[p.column[s]] >= 0) { place[s] = m.column.size(); m.column.push_back(moving[p.column[s]]); } else place[s] = -1;
            m.start.push_back(m.column.size());
        }
        Vec a(m.column.size(), 0), b(n);
        for (int k = 0; k < n; k++) b[k] = start_charge[rows_[k]] + left_owing(rows_[k]) - sum0[rows_[k]] - sum1[rows_[k]] * now - sums[rows_[k]] * lane.x[rows_[k]];
        for (int k = 0; k < n; k++) if (sums[rows_[k]] != 0) for (int s = p.row_start[rows_[k]]; s < p.row_start[rows_[k] + 1]; s++) if (p.column[s] == rows_[k]) a[place[s]] += sums[rows_[k]];
        for (int e : active) {
            const Element& s = element[e];
            double v[4] = {}, i[4] = {}, q[4] = {};
            for (int r = 0; r < s.legs; r++) v[r] = lane.x[node(e, r)];
            values(e, v, i, q);
            const bool twice = s.seen == now;
            const double h = now - (twice ? s.seen0 : s.seen);
            const Rule rule_e = rule_of(e, h, twice);
            const double w = rule_e.w;
            const int* slots = e < devices ? c.device_slots[e].data() : e < devices + resistors ? c.resistor_slots[e - devices].data() : c.capacitor_slots[e - devices - resistors].data();
            for (int r = 0; r < s.legs; r++) {
                const int row = moving[node(e, r)];
                if (row < 0) continue;
                const Leg& l = leg[s.first + r];
                b[row] -= q[r] + old_part(rule_e, l, h, twice) + h * w * i[r];
                if (e < devices && mesh[node(e, r)]) { b[row] += l.base + l.rate * (now - l.from) + l.self * v[r]; a[place[slots[s.legs * r + r]]] -= l.self; }
                for (int k = 0; k < s.legs; k++) if (moving[node(e, k)] >= 0) a[place[slots[s.legs * r + k]]] += partial(e, r, k, h * w);
            }
            device_iterations += e < devices;
        }
        node_iterations += n;
        solve(m, a, b, dx);
        double most = 0;
        for (double d : dx) most = std::max(most, std::fabs(d));
        return most;
    }

    void solve(const Rows& m, const Vec& a, const Vec& b, Vec& x) {
        In part(PRODUCT);
        const int n = m.n;
        Ints order(n);
        for (int k = 0; k < n; k++) order[k] = k;
        std::sort(order.begin(), order.end(), [&](int i, int j) { return order_of[rows_[i]] < order_of[rows_[j]]; });
        static SparseLU lu;
        for (double keep = cut;; keep = 0) {
            meter.turn(FACTOR); const bool made = lu.factor(m, a.data(), order, keep); meter.turn(PRODUCT);
            if (!made) { if (keep == 0) refuse("a tick's matrix is singular"); continue; }
            factors++;
            lu_products += lu.products; lu_entries += lu.entries();
            x.assign(n, 0);
            Vec r = b;
            std::vector<Vec> ps, as;
            for (int it = 0; it < 40; it++) {
                Vec z = r;
                meter.turn(SWEEP); lu.solve(z.data()); meter.turn(PRODUCT);
                sweeps++; sweep_entries += lu.entries() + n;
                double most = 0, all = 0;
                for (int k = 0; k < n; k++) { most = std::max(most, std::fabs(z[k])); all = std::max(all, std::fabs(x[k])); }
                if (!std::isfinite(most)) break;
                if (it && most <= std::max(linear * all, 1e-8)) { for (int k = 0; k < n; k++) x[k] += z[k]; return; }
                Vec az(n, 0);
                for (int k = 0; k < n; k++) for (int p = m.start[k]; p < m.start[k + 1]; p++) az[k] += a[p] * z[m.column[p]];
                product_entries += m.column.size();
                // A row's charge is weighed by its diagonal: the norm is in volts.
                static Vec weight;
                if (it == 0) { weight.assign(n, 0); for (int k = 0; k < n; k++) { for (int p = m.start[k]; p < m.start[k + 1]; p++) if (m.column[p] == k) weight[k] = a[p]; weight[k] = weight[k] != 0 ? 1 / (weight[k] * weight[k]) : 0; } }
                auto dot = [&](const Vec& u, const Vec& v) { double s = 0; for (int k = 0; k < n; k++) s += u[k] * v[k] * weight[k]; return s; };
                for (size_t j = 0; j < as.size(); j++) { const double f = dot(az, as[j]); for (int k = 0; k < n; k++) { az[k] -= f * as[j][k]; z[k] -= f * ps[j][k]; } }
                vector_entries += 3. * n * (as.size() + 1);
                const double norm = std::sqrt(dot(az, az));
                if (!(norm > 0)) return;
                for (int k = 0; k < n; k++) { az[k] /= norm; z[k] /= norm; }
                const double f = dot(r, az);
                for (int k = 0; k < n; k++) { x[k] += f * z[k]; r[k] -= f * az[k]; }
                ps.push_back(z); as.push_back(az);
            }
            if (keep == 0) { unsettled++; return; }
        }
    }

    Ints joining;
    void join(int u) { wakes++; in_unit[u] = 1; joining.push_back(u); }
    void joined() { catch_up(joining); for (int u : joining) take_unit(u); joining.clear(); }

    // Which resting nets have been given more than their curves foresee? They join.
    // `patience`: late in a tick only what is that much further off; the rest comes at the next.
    bool wake_nets(bool commit, double patience = 1) {
        weigh(commit);
        return !commit && call(patience);
    }
    // What the elements read at `now` have brought their resting nodes beyond their curves: `trial`, by node; kept on commit.
    void weigh(bool commit) {
        In part(WEIGH);
        for (int n : touched_nodes) is_touched[n] = 0;
        touched_nodes.clear();
        for (int e : active) {
            const Element& s = element[e];
            bool border = false;
            for (int r = 0; r < s.legs; r++) border |= moving[node(e, r)] < 0 && !known(node(e, r));
            if (!border) continue;
            double v[4] = {}, i[4] = {}, q[4] = {};
            for (int r = 0; r < s.legs; r++) v[r] = lane.x[node(e, r)];
            values(e, v, i, q);
            const bool twice = s.seen == now;
            const double h = now - (twice ? s.seen0 : s.seen);
            const Rule rule_e = rule_of(e, h, twice);
            const double w = rule_e.w;
            for (int r = 0; r < s.legs; r++) {
                const int n = node(e, r);
                if (moving[n] >= 0 || known(n)) continue;
                Leg& l = leg[s.first + r];
                const bool word = e < devices && mesh[n];
                const double beyond = q[r] + old_part(rule_e, l, h, twice) + h * w * i[r] - l.base - l.rate * (now - (word ? l.from : since[n])) - (word ? l.self * v[r] : 0);
                if (!is_touched[n]) { is_touched[n] = 1; touched_nodes.push_back(n); trial[n] = imbalance[n] + (commit ? 0 : off0[n] + off1[n] * now); }
                if (word) { if (!commit) trial[n] += beyond; continue; }
                trial[n] += beyond - l.beyond;
                if (commit) l.beyond = beyond;
            }
        }
        if (commit) for (int n : touched_nodes) imbalance[n] = trial[n];
    }
    // By how much a resting net is off, in volts, if it has `span` to answer.
    double off_by(int u, double span) const {
        double sum = 0, cs = 0, gs = 0, local = 0;
        for (int k : unit[u]) {
            const double d = is_touched[k] ? trial[k] : imbalance[k] + off0[k] + off1[k] * now;
            sum += d; cs += held_c[k]; gs += held_g[k];
            local = std::max(local, std::fabs(d) / (held_c[k] + span * (grip * held_g[k] + held_w[k])));
        }
        if (hangs[u]) return std::max(local, std::fabs(sum) / (cs + span * ties[u]));
        return unit[u].size() > 1 ? std::max(local, std::fabs(sum) / (cs + span * grip * gs)) : local;
    }
    bool call(double patience) {
        In part(WEIGH);
        bool any = false;
        const Ints list = touched_nodes;
        const double span = .5 * (now - last);
        for (int n : list) {
            const int u = unit_of[n];
            if (in_unit[u]) continue;
            const double local = off_by(u, span);
            const double limit = wake * tau / gain[u];
            if (local <= limit) continue;
            if (local <= patience * limit) { asked.push_back(u); continue; }
            join(u);
            any = true;
            // What moves it moves its neighbours through the wires: they are asked at once, not one a solve.
            std::vector<std::pair<int, double>> pushed;
            for (int k : unit[u]) pushed.push_back({k, local});
            while (!pushed.empty()) {
                const auto [k, move] = pushed.back();
                pushed.pop_back();
                for (int e : at[k]) if (e >= devices && e < devices + resistors) {
                    const int m = node(e, 0) == k ? node(e, 1) : node(e, 0);
                    if (known(m) || in_unit[unit_of[m]]) continue;
                    const double h = now - last, given = h * conductance(e) * move;
                    const double moved = given / (held_c[m] + span * grip * held_g[m] + h * held_w[m]);
                    if (moved > patience * wake * tau) { join(unit_of[m]); for (int l : unit[unit_of[m]]) pushed.push_back({l, moved}); }
                }
            }
        }
        if (any) joined();
        return any;
    }

    // How far node n could have gone in place of h: each order's curve missed it by so much, and would by the limit after so
    // long. `best` is the order that goes furthest; it draws the next curve.
    double reach_of(int n, double h, double limit, int& best) const {
        const Way& w = way[n];
        double most = 0;
        best = 0;
        for (int order = 0; order < w.points; order++) {
            const double off = std::fabs(lane.x[n] - along(w, order, now)), miss = off / (order == 2 ? foresee : order == 1 ? foresee / 2 : 1) + 1e-15;
            if (order == 0 && off > tau && w.points > 1) continue;      // a node that turned round is not at rest
            const double held = doubt * bend_was[n][order] * std::pow(h, order + 1);     // once a small miss may be luck
            const double u = limit / std::max(miss, held), r = h * (order == 0 ? std::min(u, 4.) : order == 1 ? std::sqrt(u) : std::cbrt(u));
            if (r > 1.05 * most) { most = r; best = order; }
        }
        if (w.points == 1 && most < h) most = h;        // the first step of a curve: its slope is not known
        return most;
    }
    void remember(int n, double h) {
        for (int order = 0; order < 3; order++) bend_was[n][order] = order < way[n].points && h > 0 ? std::fabs(lane.x[n] - along(way[n], order, now)) / (order == 2 ? foresee : order == 1 ? foresee / 2 : 1) / std::pow(h, order + 1) : 0;
    }
    std::vector<std::array<double, 3>> bend_was;        // by node and order: what the curve missed at the last solve, over h^(order + 1)
    double missed(int n) const { return std::fabs(lane.x[n] - ahead(n, now)) / (way[n].points == 1 ? 50 : foresee); }

    void loop() {
        prepare();
        const int all = element.size();
        in_active.assign(all, 0); listed.assign(all, 0); caught.assign(unit.size(), 0); ties.assign(unit.size(), 0);
        for (const TwoTerminal& r : c.resistors) { if (known(r.a) && !known(r.b)) ties[unit_of[r.b]] += 1 / r.value; if (known(r.b) && !known(r.a)) ties[unit_of[r.a]] += 1 / r.value; } in_unit.assign(unit.size(), 0); is_touched.assign(c.nodes, 0); trial.assign(c.nodes, 0); moving.assign(c.nodes, -1);
        const Tick end = corner_tick.back();
        Tick before = 0;
        size_t next_corner = 1;
        std::vector<std::array<double, 2>> bend(c.sources.size(), {0, 0});
        auto slope_after = [&](size_t s, double t) { const double d = 1e-6 * run.longest_step; return (run.source_at(s, t + 2 * d) - run.source_at(s, t + d)) / d; };
        for (size_t s = 0; s < c.sources.size(); s++) bend[s][0] = slope_after(s, 0);
        const bool say = run.option("say", 0);
        Vec visits_of(c.nodes, 0), way_of(c.nodes, 0), woken_of(c.nodes, 0);
        double small_visits = 0;
        while (before < end) {
            meter.turn(SCAN);
            Tick to = std::min(end, corner_tick[next_corner]);
            for (Tick d : due) to = std::min(to, d);
            bool ramps = false;
            for (size_t s = 0; s < c.sources.size(); s++) ramps |= bend[s][0] != 0;
            if (ramps) {
                const Tick piece = corner_tick[next_corner] - corner_tick[next_corner - 1];
                Tick grain = fine;
                while (grain > 1 && grain * ramp > piece) grain /= 2;
                to = std::min(to, (before / grain + 1) * grain);
            }
            now = time_of(to); last = time_of(before);
            const bool at_corner = to == corner_tick[next_corner];
            if (++ticks > 20000 + 20 * run.end / run.longest_step) refuse("over 20 ticks to one of ngspice's steps");
            // What is due.
            for (int e : active) in_active[e] = 0;
            for (int u : units_in) in_unit[u] = 0;
            for (int n : rows_) moving[n] = -1;
            active.clear(); units_in.clear(); rows_.clear();
            std::vector<char> bent(c.sources.size(), 0);
            Ints bent_nodes;
            for (size_t s = 0; s < c.sources.size(); s++) {
                const int n = c.sources[s].node;
                if (at_corner) { bend[s][1] = slope_after(s, now); const double most = std::max(std::fabs(bend[s][0]), std::fabs(bend[s][1])); bent[s] = most > 0 && std::fabs(bend[s][1] - bend[s][0]) > 1e-3 * most; }
                if (bend[s][0] != 0 || bent[s]) take_elements(n);
                if (bent[s]) for (int e : at[n]) for (int r = 0; r < element[e].legs; r++) { const int m = node(e, r); if (!known(m)) bent_nodes.push_back(m); }
            }
            for (size_t u = 0; u < unit.size(); u++) if (due[u] <= to) take_unit(u);
            for (int n : bent_nodes) if (!in_unit[unit_of[n]]) { in_unit[unit_of[n]] = 1; joining.push_back(unit_of[n]); }
            joined();
            asked.clear();
            meter.turn(OTHER);
            // Newton.
            Vec dx;
            bool good = true;
            int fresh = 0;
            bool again = false;
            for (int it = 0;; it++) {
                if (it - fresh > 25) { good = false; break; }
                run.count.iterations++;
                by_iteration[std::min(it, 15)]++;
                const long evaluated = run.count.evaluations;
                // The first solve is on the models that the last one left; what it moves by over the budget is evaluated then.
                const bool limited = (it || !first_held) && stand(active);
                if (it && first_held && !limited && !again && run.count.evaluations == evaluated) break;
                evaluated_in[std::min(it, 15)] += run.count.evaluations - evaluated;
                double most = 0;
                if (!rows_.empty()) {
                    most = step(dx);
                    for (size_t k = 0; k < rows_.size(); k++) lane.x[rows_[k]] += dx[k];
                }
                if (run.option("trace", 0) && it > 3) { size_t w = 0; for (size_t k = 0; k < rows_.size(); k++) if (std::fabs(dx[k]) > std::fabs(dx[w])) w = k; std::fprintf(stderr, "t %.6g h %.3g it %d rows %zu most %.3g at %s x %.4g limited %d\n", now, now - last, it, rows_.size(), most, rows_.empty() ? "-" : c.node_names[rows_[w]].c_str(), rows_.empty() ? 0 : lane.x[rows_[w]], limited); }
                const bool more = most < .1 && wake_nets(false, it - 1 > rounds ? 4 : 1);
                if (more) fresh = it;
                again = more;
                if ((it || !first_held) && !more && !limited && most <= settle) break;
            }
            node_visits += rows_.size();
            if (say) for (int n : rows_) { visits_of[n]++; way_of[n] += std::fabs(lane.x[n] - knots[n].back().x); if (due[unit_of[n]] > to) woken_of[n]++; }
            for (int n : rows_) mesh_visits += mesh[n];
            unit_visits += units_in.size();
            for (int e : active) (e < devices ? device_visits : wire_visits)++;
            for (int u : units_in) { const double h = now - knots[unit[u][0]].back().t; const int b = std::clamp(int(std::floor(std::log2(h / run.longest_step * 1.01) + 10)), 0, 16); if (due[u] <= to) due_by[b] += unit[u].size(); else woken_by[b] += unit[u].size(); }
            for (int n : rows_) { const double d = std::fabs(lane.x[n] - ahead(n, now)); miss_by[std::clamp(int(std::log10(d + 1e-12)) + 9, 0, 9)]++; small_visits += std::fabs(lane.x[n] - knots[n].back().x) < tau; }
            if (say) for (int u : units_in) if (!hangs[u]) {
                double miss = 0, move = 0;
                for (int n : unit[u]) { miss = std::max(miss, std::fabs(lane.x[n] - ahead(n, now))); move = std::max(move, std::fabs(lane.x[n] - knots[n].back().x)); }
                const int kind = due[u] > to ? 1 : 0, order = way[unit[u][0]].order;
                auto bin = [&](double v) { v /= tau; return v < .1 ? 0 : v < .3 ? 1 : v < 1 ? 2 : v < 3 ? 3 : v < 10 ? 4 : v < 30 ? 5 : 6; };
                met[kind][0][bin(miss)]++; met[kind][1][bin(move)]++; met_order[kind][order]++;
            }
            if (run.options.count("knots") && now * 1e9 > run.option("from", 0) && now * 1e9 < run.option("to", 0)) for (int n = 1; n < c.nodes; n++) if (c.node_names[n] == run.options["knots"]) {
                double beyond = is_touched[n] ? trial[n] : imbalance[n];
                std::fprintf(stderr, "%.6g %s x %.6g curve %.6g order %d due %.6g from %.6g debt %.3g imbalance %.3g over C %.3g V  C %.3g G %.3g W %.3g unit %d of %zu\n", now * 1e9, moving[n] >= 0 ? (due[unit_of[n]] <= to ? "due" : "woken") : "rests", lane.x[n], ahead(n, now), way[n].order, time_of(due[unit_of[n]]) * 1e9, knots[n].back().t * 1e9, debt[n], beyond, beyond / held_c[n], held_c[n], held_g[n], held_w[n], unit_of[n], unit[unit_of[n]].size());
                if (moving[n] >= 0) for (int e : reads[n]) { double v[4] = {}, i[4] = {}, q[4] = {}; for (int r = 0; r < element[e].legs; r++) v[r] = lane.x[node(e, r)]; values(e, v, i, q);
                    for (int r = 0; r < element[e].legs; r++) if (node(e, r) == n) { const Leg& l = leg[element[e].first + r]; std::fprintf(stderr, "     e %d leg %d seen %.6g v %.4g %.4g %.4g %.4g through %.4g q %.4g i was %.3g is %.3g w %.3f node %s %s %s\n", e, r, element[e].seen * 1e9, v[0], v[1], v[2], v[3], l.through, q[r], l.current, i[r], rule_of(e, now - element[e].seen).w, c.node_names[node(e, 0)].c_str(), c.node_names[node(e, 1)].c_str(), element[e].legs > 2 ? c.node_names[node(e, 2)].c_str() : ""); } }
            }
            // Are the curves long enough for this?
            meter.turn(LENGTH);
            Vec length(units_in.size());
            Ints failed;
            for (size_t k = 0; k < units_in.size(); k++) {
                const int u = units_in[k];
                double worst = 0, far = 1e300, edge_far = 1e300;
                const double h = now - knots[unit[u][0]].back().t;
                int best;
                for (int n : unit[u]) {
                    worst = std::max(worst, missed(n));
                    // A net under way is told more closely than one at rest: on an edge the longest step holds it anyway.
                    const double moved = std::fabs(lane.x[n] - knots[n].back().x), closer = std::min(under_way, 1 + moved / (10 * tau));
                    far = std::min(far, reach_of(n, h, (mesh[n] ? mesh_tau * tau : tau) / gain[u] / closer, best)); next_order[n] = best;
                    edge_far = std::min(edge_far, reach_of(n, h, edge, best));
                }
                const double full = std::max(h, std::min(want[u], 4 * h));
                length[k] = std::min({.9 * far, 2 * full, longest * run.longest_step});
                // Under ngspice's own longest step only an edge that would miss by `edge` asks for less.
                if (length[k] < floor_length) length[k] = std::max(length[k], std::min(std::max(.9 * edge_far, least_length), std::min(floor_length, 2 * full)));
                if (worst > reject * (now - last > floor_length * (1 + 1e-9) ? tau : now - last > least_length * (1 + 1e-9) ? edge : 1e9)) failed.push_back(u);
            }
            if ((!good || !failed.empty()) && to - before > 1) {
                taken_back++;
                if (run.option("trace", 0)) for (int u : failed) { int n = unit[u][0]; for (int m : unit[u]) if (missed(m) > missed(n)) n = m; std::fprintf(stderr, "back t %.8g h %.3g %s x %.5g ahead %.5g knots %zu last knot %.8g %.5g points %d debt %.3g move %.3g due %d\n", now, now - last, c.node_names[n].c_str(), lane.x[n], ahead(n, now), knots[n].size(), knots[n].back().t, knots[n].back().x, way[n].points, debt[n], debt[n] / (held_c[n] + .5 * (now - last) * (held_g[n] + held_w[n])), due[u] <= to); }
                const Tick half = std::max(before + 1, before + (now - last > floor_length * (1 + 1e-9) ? std::min((to - before) / 2, end_of_step(before, floor_length) - before) : (to - before) / 2));
                if (!good) failed = units_in;
                catch_up(failed);
                for (int u : failed) due[u] = half;
                if (failed.empty()) refuse("a tick without rows does not settle");
                continue;
            }
            if (!good) refuse("Newton fails at the finest tick");
            late += failed.size();
            // Kept: the border first, while the ledgers still stand at the last visit.
            meter.turn(KEEP);
            wake_nets(true);
            for (int e : active) {
                double v[4] = {}, i[4] = {}, q[4] = {};
                for (int r = 0; r < element[e].legs; r++) v[r] = lane.x[node(e, r)];
                values(e, v, i, q);
                pass(e, now, i);
            }
            for (int n : rows_) debt[n] = left_owing(n);
            for (int n : rows_) remember(n, now - knots[n].back().t);
            for (int n : rows_) knots[n].push_back({now, lane.x[n], false});
            for (int n : bent_nodes) for (int m : unit[unit_of[n]]) knots[m].back().corner = true;
            if (at_corner) { for (size_t s = 0; s < c.sources.size(); s++) bend[s][0] = bend[s][1]; next_corner++; }
            for (size_t k = 0; k < units_in.size(); k++) { const int u = units_in[k]; want[u] = length[k]; due[u] = end_of_step(to, want[u]); }
            for (int n : bent_nodes) { const int u = unit_of[n]; want[u] = std::min(run.longest_step / 8, next_corner < corner.size() ? (corner[next_corner] - corner[next_corner - 1]) / ramp : 1); due[u] = end_of_step(to, want[u]); }
            for (int u : asked) if (!in_unit[u]) due[u] = std::min(due[u], end_of_step(to, floor_length));
            if (together) { Tick first = end; for (Tick d : due) first = std::min(first, d); for (Tick& d : due) d = first; }
            for (int n : rows_) { aim(n, time_of(due[unit_of[n]]) - now, next_order[n]); draw(n); }
            for (int n : rows_) expect(n, now);
            for (int e : active) if (e < devices) leave_word(e, now);
            if (weigh_gain) for (int u : units_in) if (!hangs[u]) gain[u] = std::max(1., weigh_gain * std::pow(gain_of(u, want[u]), gain_power));
            for (int n : rows_) off0[n] = off1[n] = 0;
            before = to;
            kept_ticks.push_back(to);
        }
        if (say) {
            for (int kind = 0; kind < 2; kind++) for (int m = 0; m < 2; m++) {
                std::fprintf(stderr, "  units %s, %s in tau (.1 .3 1 3 10 30 more):", kind ? "woken" : "due  ", m ? "moved " : "missed");
                for (double v : met[kind][m]) std::fprintf(stderr, " %.0f", v);
                std::fprintf(stderr, m ? "\n" : "  orders %.0f %.0f %.0f\n", met_order[kind][0], met_order[kind][1], met_order[kind][2]);
            }
            // Nodes by how far they travelled in all: how many, their visits, of them woken.
            double count[8] = {}, seen[8] = {}, wokn[8] = {};
            for (int n = 1; n < c.nodes; n++) if (!known(n)) { const int b = mesh[n] ? 7 : way_of[n] < 1e-3 ? 0 : way_of[n] < 1e-2 ? 1 : way_of[n] < 1e-1 ? 2 : way_of[n] < 1 ? 3 : way_of[n] < 10 ? 4 : way_of[n] < 100 ? 5 : 6; count[b]++; seen[b] += visits_of[n]; wokn[b] += woken_of[n]; }
            const char* what[8] = {"under 1 mV", "10 mV", "100 mV", "1 V", "10 V", "100 V", "more", "mesh"};
            for (int b = 0; b < 8; b++) if (count[b] > 0) std::fprintf(stderr, "  %-10s %5.0f nodes, %6.1f visits each, %6.1f woken\n", what[b], count[b], seen[b] / count[b], wokn[b] / count[b]);
            std::fprintf(stderr, "by length (2^k of ngspice's longest, k = -10 ..)\n  due  "); for (double v : due_by) std::fprintf(stderr, " %.0f", v);
            std::fprintf(stderr, "\n  woken"); for (double v : woken_by) std::fprintf(stderr, " %.0f", v);
            std::fprintf(stderr, "\nby miss (1e-9 V ..)"); for (double v : miss_by) std::fprintf(stderr, " %.0f", v);
            std::fprintf(stderr, "\niterations"); for (double v : by_iteration) std::fprintf(stderr, " %.0f", v);
            std::fprintf(stderr, "\nevaluations in them"); for (double v : evaluated_in) std::fprintf(stderr, " %.0f", v);
            std::fprintf(stderr, "\nmoved under tau: %.0f of %ld\n", small_visits, node_visits);
        }
        if (say) {
            Vec all; for (size_t u = 0; u < unit.size(); u++) if (!hangs[u]) all.push_back(gain_of(u, want[u]));
            std::sort(all.begin(), all.end());
            std::fprintf(stderr, "amplified at the end, by a tenth of the nets:"); for (int k = 0; k <= 10; k++) std::fprintf(stderr, " %.3g", all[std::min(all.size() - 1, k * all.size() / 10)]); std::fprintf(stderr, "\n");
        }
        if (run.options.count("knots")) show(run.options["knots"]);
        meter.turn(WRITE);
        publish();
        meter.turn(OTHER);
        if (run.option("clock", 0)) { double all = 0; for (double v : meter.spent) all += v; for (int k = 0; k < PARTS; k++) run.count.notes[std::string("cycles_") + PART[k]] = meter.spent[k]; run.count.notes["cycles"] = all; }
    }
    double met[2][2][7] = {}, met_order[2][3] = {};
    double by_iteration[16] = {}, evaluated_in[16] = {};
    double due_by[17] = {}, woken_by[17] = {}, miss_by[10] = {};

    void show(const std::string& name) {
        for (int n = 1; n < c.nodes; n++) if (c.node_names[n] == name) for (const Knot& k : knots[n]) std::fprintf(stderr, "knot %s %.6g %.6g%s\n", name.c_str(), k.t * 1e9, k.x, k.corner ? " corner" : "");
    }
    std::vector<Tick> kept_ticks;
    // Every node read off its own knots at every tick, and at four times in a longest step.
    void publish() {
        run.published.clear();
        std::vector<size_t> place(c.nodes, 0);
        double t0 = 0;
        std::vector<Tick> times = kept_ticks;
        for (Tick k = fine / 4; k <= corner_tick.back(); k += fine / 4) times.push_back(k);
        std::sort(times.begin(), times.end());
        times.erase(std::unique(times.begin(), times.end()), times.end());
        for (Tick k : times) {
            Point p;
            p.time = time_of(k); p.h = p.time - t0; t0 = p.time;
            p.x.assign(c.nodes, 0);
            for (int n = 1; n < c.nodes; n++) {
                if (known(n)) { p.x[n] = source_value(n, p.time); continue; }
                const auto& s = knots[n];
                size_t& j = place[n];
                while (j + 2 < s.size() && s[j + 1].t < p.time) j++;
                // Between j and j + 1: the curve its neighbours saw, and by how much it missed the end, laid on with the power
                // that its order leaves out.
                const Knot &from = s[j], &to = s[std::min(j + 1, s.size() - 1)];
                auto on = [&](double t) { return from.x + (from.order > 0 ? from.d1 * (t - from.t) : 0) + (from.order > 1 ? from.d2 * (t - from.t) * (t - from.t1) : 0); };
                double v = to.x;
                if (to.t > from.t) { const double u = (p.time - from.t) / (to.t - from.t); v = on(p.time) + (to.x - on(to.t)) * (from.order == 0 ? u : from.order == 1 ? u * u : u * u * u); }
                // Where the knots before and after lie at a like distance, the cubic through the four: nobody has to wait to write.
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
            run.published.push_back(std::move(p));
        }
        auto& note = run.count.notes;
        run.count.steps = ticks - taken_back;
        run.count.rejected = taken_back;
        note["ticks"] = ticks; note["mesh_visits"] = mesh_visits; note["caught_nodes"] = caught_nodes; note["taken_back"] = taken_back; note["node_visits"] = node_visits; note["device_visits"] = device_visits; note["catching_up"] = catching_up;
        note["wakes"] = wakes; note["late"] = late; note["device_iterations"] = device_iterations; note["node_iterations"] = node_iterations; note["wire_visits"] = wire_visits;
        note["lu_products"] = lu_products; note["lu_entries"] = lu_entries; note["sweep_entries"] = sweep_entries; note["product_entries"] = product_entries; note["vector_entries"] = vector_entries;
        note["sweeps"] = sweeps; note["factors"] = factors; note["unit_visits"] = unit_visits; note["units"] = unit.size(); note["unsettled"] = unsettled;
        note["longest_step"] = run.longest_step;
    }
};

} // namespace

IDEA(clocks, "r7a-clocks") {
    run.hooks.transient.replace(idea, [](Run& run) { auto s = std::make_unique<Clocks>(run); s->loop(); });
}
