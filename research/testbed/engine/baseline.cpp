// ngspice 45.2's own functions in every hook: dctran.c, ckttrunc.c, cktterr.c, nicomcof.c, niconv.c, b4ld.c, b4trunc.c, b4cvtest.c.
#include "run.hpp"
#include <algorithm>
#include <cmath>

bool nearly_equal(double a, double b) { return std::fabs(a - b) <= 100 * 2.3e-16 * std::max(std::fabs(a), std::fabs(b)); }

// ---- the step ----

// vsrcacct.c, cktsetbk.c: a source asks for its next corner only when a point is accepted at the one before, reckoned from
// that point. Where a period begins, (t - delay) / period may round to just under a whole number: then the corner asked
// for is the present time, the request is ignored (cktsetbk.c merges what is this close), and the first step behind the landing
// does not know the next corner. With edges of a few ps that step is long, and the truncation test refuses it once or
// more. With one lane the list of corners takes ngspice's own values, for the next landing decides the next rounding.
double Run::next_known_corner(double now) {
    asked.resize(circuit.sources.size(), 0);
    double next = end;
    for (size_t k = 0; k < circuit.sources.size(); k++) {
        const Source& s = circuit.sources[k];
        if (s.is_dc) continue;
        const bool real = window.empty();       // no step is under way: this point is accepted
        if (real && now < asked[k]) { next = std::min(next, asked[k] + breakpoint_gap); continue; }
        double time = now - s.delay;
        if (time >= s.period) time -= s.period * std::floor(time / s.period);
        const double ahead = time + breakpoint_gap;
        double wait = s.period - time;
        if (ahead < 0) wait = -time;
        else if (ahead < s.rise) wait = s.rise - time;
        else if (ahead < s.rise + s.width) wait = s.rise + s.width - time;
        else if (ahead < s.rise + s.width + s.fall) wait = s.rise + s.width + s.fall - time;
        const double corner = now + wait;
        if (real) asked[k] = corner - breakpoint_gap;
        if (corner - now <= breakpoint_gap) continue;       // ignored, or merged with the corner just reached
        next = std::min(next, corner);
        if (!real) continue;
        auto near = std::lower_bound(breakpoints.begin(), breakpoints.end(), corner - breakpoint_gap);
        if (near != breakpoints.end() && std::fabs(*near - corner) <= .5 * breakpoint_gap && *near < end) *near = corner;
    }
    return next;
}

static Step propose(Run& run, Clock& c) {
    const Vec& breaks = run.breakpoints;
    const int last = breaks.size() - 1;
    Step step;
    step.limit = c.next_step >= run.longest_step ? Limit::cap : c.limit;
    c.next_step = std::min(c.next_step, run.longest_step);
    while (c.breakpoint < last && c.time > breaks[c.breakpoint] && !nearly_equal(c.time, breaks[c.breakpoint])) c.breakpoint++;
    // Asked at every point, for a request may be a step late. On a corner the table may lack the next one.
    const double table = run.next_known_corner(c.time);
    double known = 1e300;
    if (nearly_equal(c.time, breaks[c.breakpoint]) || breaks[c.breakpoint] - c.time <= run.least_step) {
        // On a breakpoint: first order, and a tenth of the way to the next one or of the step before it.
        c.order = 1;
        known = table;
        const double next = known;
        const double restart = .1 * std::min(c.saved_step, next - breaks[c.breakpoint]);
        if (restart < c.next_step) { c.next_step = restart; step.limit = Limit::breakpoint; }
        if (c.first) { c.next_step /= 10; step.limit = Limit::breakpoint; }
    }
    while (c.breakpoint < last && (breaks[c.breakpoint] <= c.time + run.breakpoint_gap || nearly_equal(breaks[c.breakpoint], c.time)) && breaks[c.breakpoint] < run.end)
        c.breakpoint++;
    const double corner = known < 1e300 && known > breaks[c.breakpoint] + run.breakpoint_gap ? known : breaks[c.breakpoint];
    if (c.time + c.next_step > corner) {
        c.saved_step = c.next_step;
        c.next_step = corner - c.time;
        step.limit = Limit::breakpoint;
    } else if (!nearly_equal(c.time + c.next_step, corner) && c.time + 1.9 * c.next_step > corner) {
        // Two equal steps to a corner in place of a whole one and a sliver: ngspice since release 46.
        c.saved_step = c.next_step;
        c.next_step = (corner - c.time) / 2;
        step.limit = Limit::breakpoint;
    }
    step.h = c.next_step;
    step.order = c.order;
    return step;
}

static bool judge(Run&, Clock& c, const Step& step, const Bound& bound) {
    const double h = step.h;
    if (c.first) { c.first = false; c.time += h; return true; }
    double next = std::min(2 * h, bound.at(c.order));
    c.limit = Limit::error;
    if (next <= .9 * h) { c.next_step = next; return false; }
    if (c.order == 1) { next = std::min(2 * h, bound.second); c.order = next <= 1.05 * h ? 1 : 2; }
    if (next == 2 * h) c.limit = Limit::growth;
    c.time += h;
    c.next_step = next;
    return true;
}

static void formula(Run&, Lane& lane, const Past&) {
    const double h = lane.step.h;
    lane.formula = {};
    if (lane.step.order == 1) { lane.formula.a = 1 / h; lane.formula.q[1] = -1 / h; }
    else { lane.formula.a = 2 / h; lane.formula.q[1] = -2 / h; lane.formula.i[1] = -1; }
}

// The step at which one charge's divided difference reaches its tolerance (cktterr.c).
static double truncation(const Tolerances& t, const double q[4], double i0, double i1, double h0, double h1, double h2, int order) {
    const double current = t.current + t.rel * std::max(std::fabs(i0), std::fabs(i1));
    const double charge = t.rel * std::max(std::max(std::fabs(q[0]), std::fabs(q[1])), t.charge) / h0;
    const double tolerance = t.truncation * std::max(current, charge);
    const double a = (q[0] - q[1]) / h0, b = (q[1] - q[2]) / h1;
    if (order == 1) return tolerance / std::max(t.current, .5 * std::fabs((a - b) / (h0 + h1)));
    const double c = (q[2] - q[3]) / h2, ab = (a - b) / (h0 + h1), bc = (b - c) / (h1 + h2);
    return std::sqrt(tolerance / std::max(t.current, .08333333333 * std::fabs((ab - bc) / (h0 + h1 + h2))));
}

static void bound(Run& run, Lane& lane, const Past& past) {
    lane.bound = {};
    const Point &one = past(1), &two = past(2), &three = past(3);
    for (size_t s = 0; s < lane.charge.size(); s++) {
        const double q[4] = {lane.charge[s], one.charge[s], two.charge[s], three.charge[s]};
        lane.bound.first = std::min(lane.bound.first, truncation(run.tolerance, q, lane.current[s], one.current[s], lane.h, one.h, two.h, 1));
        lane.bound.second = std::min(lane.bound.second, truncation(run.tolerance, q, lane.current[s], one.current[s], lane.h, one.h, two.h, 2));
    }
    run.count.step_charges += lane.charge.size();
}

// ---- Newton ----

static void predict(Run&, Lane& lane, const Past& past) {
    // The line through the two points before.
    const Point &one = past(1), &two = past(2);
    const double slope = lane.h / one.h;
    for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] = one.x[n] + slope * (one.x[n] - two.x[n]);
    lane.device = one.device;
}

static void evaluate(Run& run, Lane& lane) {
    const size_t count = run.circuit.devices.size();
    Ints all(count);
    std::vector<std::array<double, 4>> points(count);
    for (size_t i = 0; i < count; i++) { all[i] = i; run.device_point(lane, i, points[i]); }
    run.evaluate_devices(lane, all, points);
}

static void assemble(Run& run, Lane& lane) {
    const Circuit& c = run.circuit;
    for (Vec* v : {&lane.static_current, &lane.Q, &lane.shift, &lane.G, &lane.C}) std::fill(v->begin(), v->end(), 0);
    for (size_t i = 0; i < c.devices.size(); i++) {
        const Device& device = c.devices[i];
        const DeviceState& state = lane.device[i];
        const Linear& m = state.model;
        const auto& slots = c.device_slots[i];
        double to_x[4], to_point[4];       // from the point of the model to the iterate, and to the point the device stands at
        for (int k = 0; k < 4; k++) { to_x[k] = lane.x[device.node[k]] - m.at[k]; to_point[k] = state.point[k] - m.at[k]; }
        double charge[4];
        for (int r = 0; r < 4; r++) {
            double f = m.f[r], q = m.q[r], qx = m.q[r];
            for (int k = 0; k < 4; k++) { f += m.g[4 * r + k] * to_x[k]; q += m.c[4 * r + k] * to_point[k]; qx += m.c[4 * r + k] * to_x[k]; }
            const int node = device.node[r];
            lane.static_current[node] += f;
            lane.Q[node] += q;
            lane.shift[node] += qx - q;
            charge[r] = q;
            for (int k = 0; k < 4; k++) { lane.G[slots[4 * r + k]] += m.g[4 * r + k]; lane.C[slots[4 * r + k]] += m.c[4 * r + k]; }
        }
        lane.charge[3 * i] = charge[1];
        lane.charge[3 * i + 1] = charge[0];
        lane.charge[3 * i + 2] = charge[3];
    }
    for (size_t i = 0; i < c.resistors.size(); i++) {
        const auto& e = c.resistors[i];
        const auto& s = c.resistor_slots[i];
        const double g = 1 / e.value, u = g * (lane.x[e.a] - lane.x[e.b]);
        lane.static_current[e.a] += u; lane.static_current[e.b] -= u;
        lane.G[s[0]] += g; lane.G[s[1]] -= g; lane.G[s[2]] -= g; lane.G[s[3]] += g;
    }
    for (size_t i = 0; i < c.capacitors.size(); i++) {
        const auto& e = c.capacitors[i];
        const auto& s = c.capacitor_slots[i];
        const double q = e.value * (lane.x[e.a] - lane.x[e.b]);
        lane.charge[3 * c.devices.size() + i] = q;
        lane.Q[e.a] += q; lane.Q[e.b] -= q;
        lane.C[s[0]] += e.value; lane.C[s[1]] -= e.value; lane.C[s[2]] -= e.value; lane.C[s[3]] += e.value;
    }
    const long stamped = 40 * c.devices.size() + 6 * c.resistors.size() + 6 * c.capacitors.size();
    run.count.assembled += stamped;
    run.count.bytes += 16. * stamped;
    lane.stamped += stamped;
}

static Answer accept(Run& run, Lane& lane) {
    if (lane.iterations < 2 || lane.limited || !(lane.worst <= 1) || !lane.sources_settled) return Answer::iterate;
    // b4cvtest.c: where the device stands at a limited point, its drain and bulk currents must agree with the line there.
    const Tolerances& t = run.tolerance;
    for (size_t i = 0; i < lane.device.size(); i++) {
        const DeviceState& state = lane.device[i];
        const int* node = run.circuit.devices[i].node;
        double away = 0;
        for (int k = 0; k < 4; k++) away = std::max(away, std::fabs(lane.x[node[k]] - state.point[k]));
        if (away <= 1e-12) continue;
        for (int r : {0, 3}) {
            double here = state.model.f[r], there = state.model.f[r];
            for (int k = 0; k < 4; k++) {
                here += state.model.g[4 * r + k] * (state.point[k] - state.model.at[k]);
                there += state.model.g[4 * r + k] * (lane.x[node[k]] - state.model.at[k]);
            }
            if (std::fabs(there - here) > t.rel * std::max(std::fabs(there), std::fabs(here)) + t.current) return Answer::iterate;
        }
    }
    return Answer::accept;
}

void ngspice_hooks(Run& run) {
    Hooks& h = run.hooks;
    h.propose.ngspice(propose);
    h.judge.ngspice(judge);
    h.bound.ngspice(bound);
    h.formula.ngspice(formula);
    h.source.ngspice([](Run& r, const Lane& lane, size_t s) { return r.source_at(s, lane.time); });
    h.predict.ngspice(predict);
    h.evaluate.ngspice(evaluate);
    h.assemble.ngspice(assemble);
    h.accept.ngspice(accept);
    h.window.ngspice([](Run&) { return 1; });
    h.next_clock.ngspice([](Run& r) { return r.clock; });
    // A rejected step is tried again from the last accepted point; nothing of it is kept.
    h.regrid.ngspice([](Run& r, size_t, bool rejected) { if (rejected) r.window.clear(); });
    h.start.ngspice([](Run&, Lane&) { return false; });
    // dctrcurv.c: the devices see the line through the last two points; the sweep's step is constant.
    h.sweep_predict.ngspice([](Run&, Lane& lane, const std::deque<Vec>& earlier) {
        for (size_t n = 0; n < lane.x.size(); n++) lane.x[n] = 2 * earlier[0][n] - earlier[1][n];
    });
}
