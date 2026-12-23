// idea: r7c-bend
// name: Replay along a bend: the second derivatives a transistor has shown of itself
// changes: ce-budget, and where its straight line runs out of budget, a parabola. The curvature is learned from what the kernel
//          gives anyway: the change of the partials between two evaluations, over the move between them (Powell's symmetric
//          update, the last two moves kept). The node's budget is ce-budget's own, word for word; what is held to it is
//          the third-order rest, not the second. A replay on the parabola writes the model that an evaluation would have written,
//          values and partials, at the present point.
// class: no worse (to be shown)
// bench: tran
// hooks: evaluate
// term: evaluations
//
// The rest. Along a kept direction the curvature is known as a mean over the last move, so it is off by at most
// |f'''| (delta), delta the way from that move's middle to the anchor, and the parabola itself by |f'''| |d| / 3 more: the
// straight line's rest times (|d| / 3 + delta) / bend volts, where bend = |f''| / |f'''| is 35 mV for an exponential of a transistor's
// steepest slope. A part of the move across the kept directions keeps the straight line's rest, twice.
//
// options: degree=2 (1: ce-budget again); bend=0.035; reach=0.02: the longest move on a parabola;
//          lead=0: an evaluation forced by a slow drift is made this share of the last move further on, where the device is going (gunnery);
//          market=0: 1 lets a device over its own share stay while the sum of all claims at each of its nodes is inside the node's budget
//          lazy=0: 1 writes a new tangent only when the last one, as a straight line from where it touched, is out of budget too;
//          audit=0: 1 evaluates every replaying device beside the run (audit_node: the worst node's sum over its budget)
// kill: written before the first run, in research/round7/c-lines.md
#include "../engine/budget.hpp"
#include <map>
#include <memory>

namespace {
constexpr int Terminal[3] = {0, 1, 3};

struct Secant { double unit[3] = {}, change[8][3] = {}, length = 0, off = 1e9; };   // the move of an evaluation, what the partials did along it, volts from its middle to the anchor

struct Bend {
    Linear anchor;                              // the last evaluation; Lane::device may hold a parabola's tangent instead
    double H[8][3][3] = {};                     // rows: four currents, four charges
    Secant kept[2];
    bool there = false;
};

double slope(const Linear& m, int row, int k) { return row < 4 ? m.g[4 * row + Terminal[k]] : m.c[4 * (row - 4) + Terminal[k]]; }

void learn_bend(Bend& b, const Linear& now) {
    const Linear& was = b.anchor;
    double d[3], length = 0;
    for (int k = 0; k < 3; k++) { d[k] = (now.at[Terminal[k]] - now.at[2]) - (was.at[Terminal[k]] - was.at[2]); length += d[k] * d[k]; }
    length = std::sqrt(length);
    const bool corner = (now.at[0] >= now.at[2]) != (was.at[0] >= was.at[2]);
    if (!b.there || corner || length > .3) { b.kept[0] = b.kept[1] = Secant(); for (auto& row : b.H) for (auto& line : row) for (double& v : line) v = 0; }
    else if (length > 1e-7) {
        Secant fresh;
        double along = 0;
        for (int k = 0; k < 3; k++) { fresh.unit[k] = d[k] / length; along += fresh.unit[k] * b.kept[0].unit[k]; }
        for (int r = 0; r < 8; r++) for (int k = 0; k < 3; k++) fresh.change[r][k] = (slope(now, r, k) - slope(was, r, k)) / length;
        fresh.length = length; fresh.off = .5 * length;
        for (Secant& s : b.kept) s.off += length;
        if (std::fabs(along) < .9) b.kept[1] = b.kept[0];
        b.kept[0] = fresh;
        for (int turn = 0; turn < 3; turn++) for (int s = 1; s >= 0; s--) {
            const Secant& e = b.kept[s];
            if (e.off > 1) continue;
            for (int r = 0; r < 8; r++) {
                double miss[3], part = 0;
                for (int i = 0; i < 3; i++) { miss[i] = e.change[r][i]; for (int j = 0; j < 3; j++) miss[i] -= b.H[r][i][j] * e.unit[j]; }
                for (int i = 0; i < 3; i++) part += miss[i] * e.unit[i];
                for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) b.H[r][i][j] += miss[i] * e.unit[j] + e.unit[i] * miss[j] - part * e.unit[i] * e.unit[j];
            }
        }
    }
    b.anchor = now;
    b.there = true;
}

// The model an evaluation at `point` would have given, by the parabola.
void tangent(const Bend& b, const double* point, Linear& m) {
    const Linear& a = b.anchor;
    m = a;
    double d[3];
    for (int k = 0; k < 3; k++) d[k] = (point[Terminal[k]] - point[2]) - (a.at[Terminal[k]] - a.at[2]);
    for (int r = 0; r < 8; r++) {
        double value = 0, sum = 0;
        for (int k = 0; k < 3; k++) {
            double h = 0;
            for (int l = 0; l < 3; l++) h += b.H[r][k][l] * d[l];
            const double s = slope(a, r, k);
            value += (s + .5 * h) * d[k];
            (r < 4 ? m.g[4 * r + Terminal[k]] : m.c[4 * (r - 4) + Terminal[k]]) = s + h;
            sum += h;
        }
        (r < 4 ? m.f[r] : m.q[r - 4]) += value;
        (r < 4 ? m.g[4 * r + 2] : m.c[4 * (r - 4) + 2]) -= sum;
    }
    std::copy(point, point + 4, m.at);
}
}

IDEA(bend, "r7c-bend") {
    struct Memory { std::vector<Curve> curve; std::vector<Bend> bend; std::vector<Linear> touch; Vec spent; };   // touch: the last tangent written, spent: the parabola's rest there (over 1: none)
    auto memory = std::make_shared<Memory>();
    const bool lazy = run.option("lazy", 0), audit = run.option("audit", 0), market = run.option("market", 0), second = run.option("degree", 2) > 1;
    const double turn = run.option("bend", .035), longest = run.option("reach", .02), lead = run.option("lead", 0);
    run.hooks.evaluate.replace(idea, [=](Run& run, Lane& lane) {
        const Circuit& c = run.circuit;
        const size_t count = lane.device.size();
        auto& note = run.count.notes;
        ReplayBudget rule = ReplayBudget::of(run);
        rule.length = lane.formula.a > 0 ? run.end : 0;
        auto& [curve, bend, touch, spent] = *memory;
        if (curve.empty()) { curve.resize(count); bend.resize(count); touch.resize(count); spent.assign(count, 2); for (size_t i = 0; i < count; i++) { bend[i].anchor = lane.device[i].model; } }

        // The straight line's rest, over the device's own share of its nodes' budgets, and the parabola's.
        const auto claims = [&](size_t i, const double* point, double& line, double& curved) {
            const Bend& b = bend[i];
            const Linear& a = b.anchor;
            const Curve& k_ = curve[i];
            line = curved = 1e300;
            double d[3], most = 0;
            for (int k = 0; k < 3; k++) { d[k] = (point[Terminal[k]] - point[2]) - (a.at[Terminal[k]] - a.at[2]); most = std::max(most, std::fabs(d[k])); }
            const double vds = point[0] - point[2];
            if (!b.there || (vds >= 0) != (a.at[0] >= a.at[2])) return;
            double used = 0, weight = 0;
            bool known = most <= rule.cap;
            for (int k = 0; k < 3; k++) {
                weight = std::max(weight, k_.weight[k]);
                if (std::fabs(d[k]) <= rule.tolerance.volt) continue;
                if (k_.travelled[k] + most > rule.cap) known = false;
                used += k_.weight[k] * std::fabs(d[k]);
            }
            if (known) line = used * most;
            if (!second || most > longest || b.kept[0].off > 1) return;
            double rest[3] = {d[0], d[1], d[2]}, other[3], sum = 0, size = 0;
            const auto take = [&](const double* u, double off) {
                double part = 0;
                for (int k = 0; k < 3; k++) part += rest[k] * u[k];
                for (int k = 0; k < 3; k++) rest[k] -= part * u[k];
                sum += std::fabs(part) * (most / 3 + off) / turn;
            };
            take(b.kept[0].unit, b.kept[0].off);
            if (b.kept[1].off <= 1) {
                double part = 0;
                for (int k = 0; k < 3; k++) part += b.kept[1].unit[k] * b.kept[0].unit[k];
                for (int k = 0; k < 3; k++) { other[k] = b.kept[1].unit[k] - part * b.kept[0].unit[k]; size += other[k] * other[k]; }
                if (size > .1) { size = std::sqrt(size); for (double& v : other) v /= size; take(other, b.kept[1].off / size); }
            }
            double left = 0;
            for (int k = 0; k < 3; k++) left = std::max(left, std::fabs(rest[k]));
            curved = weight * most * (sum + 2 * left);
        };

        Ints awake, quiet, over;
        std::vector<char> parabola(count, 0);
        std::vector<double> claim(count, 0);
        std::vector<std::array<double, 4>> stands(count), points;
        for (size_t i = 0; i < count; i++) {
            const bool limited = run.device_point(lane, i, stands[i]);
            double line, curved;
            if (limited || lane.full_next) { awake.push_back(i); note["for_limiting"]++; continue; }
            claims(i, stands[i].data(), line, curved);
            parabola[i] = line > 1 && curved < line;
            claim[i] = parabola[i] ? curved : line;
            if (lazy && parabola[i] && curve[i].travelled[0] < 1e8 && spent[i] < 1) {     // does the last tangent still do, as a straight line from where it touched?
                double way[3], far = 0, most = 0, used = 0;
                for (int k = 0; k < 3; k++) {
                    way[k] = (stands[i][Terminal[k]] - stands[i][2]) - (touch[i].at[Terminal[k]] - touch[i].at[2]);
                    far = std::max(far, std::fabs(way[k]));
                    most = std::max(most, std::fabs((stands[i][Terminal[k]] - stands[i][2]) - (bend[i].anchor.at[Terminal[k]] - bend[i].anchor.at[2])));
                }
                bool known = most <= longest;
                for (int k = 0; k < 3; k++) { if (std::fabs(way[k]) <= rule.tolerance.volt) continue; if (curve[i].travelled[k] + most > rule.cap) known = false; used += curve[i].weight[k] * std::fabs(way[k]); }
                if (known && spent[i] + used * far <= 1) { parabola[i] = 2; claim[i] = spent[i] + used * far; }
            }
            if (claim[i] <= 1) quiet.push_back(i);
            else over.push_back(i);
        }
        if (market && !over.empty()) {
            // Each node keeps two accounts, for current and for charge: what its devices claim against what they may.
            Vec room[2] = {Vec(c.nodes, 0), Vec(c.nodes, 0)};
            const auto book = [&](size_t i, double times) { const auto s = rule.share(bend[i].anchor); for (int r = 0; r < 4; r++) { room[0][c.devices[i].node[r]] += times * s.current[r]; room[1][c.devices[i].node[r]] += times * s.charge[r]; } };
            for (int i : quiet) book(i, 1 - claim[i]);
            for (int i : over) book(i, 1);                      // an evaluated device leaves its whole share to the others
            std::sort(over.begin(), over.end(), [&](int a, int b) { return claim[a] < claim[b]; });
            for (int i : over) {
                bool fits = claim[i] < 1e3;
                const auto s = rule.share(bend[i].anchor);
                for (int r = 0; fits && r < 4; r++) fits = claim[i] * s.current[r] <= room[0][c.devices[i].node[r]] && claim[i] * s.charge[r] <= room[1][c.devices[i].node[r]];
                if (fits) { book(i, -claim[i]); quiet.push_back(i); note["by_market"]++; } else awake.push_back(i);
            }
        } else awake.insert(awake.end(), over.begin(), over.end());

        std::vector<double> ahead(awake.size(), 0);
        for (size_t j = 0; j < awake.size(); j++) {
            const int i = awake[j];
            points.push_back(stands[i]);
            if (!(lead > 0) || !bend[i].there || lane.iterations > 0) continue;
            // Slow, and still going the way it went: aim further on.
            const Bend& b = bend[i];
            double most = 0, along = 0, size = 0;
            for (int k = 0; k < 3; k++) { const double d = (stands[i][Terminal[k]] - stands[i][2]) - (b.anchor.at[Terminal[k]] - b.anchor.at[2]); most = std::max(most, std::fabs(d)); along += d * b.kept[0].unit[k]; size += d * d; }
            if (most > .005 || along < .9 * std::sqrt(size)) continue;
            std::array<double, 4> aim;
            for (int k = 0; k < 4; k++) aim[k] = stands[i][k] + lead * (stands[i][k] - b.anchor.at[k]);
            if ((aim[0] >= aim[2]) != (stands[i][0] >= stands[i][2])) continue;
            points[j] = aim; ahead[j] = 1;
        }
        const auto settle = [&](const Ints& who) {
            for (int i : who) {
                const Linear now = lane.device[i].model;
                rule.learn(curve[i], now, bend[i].anchor, bend[i].there);
                learn_bend(bend[i], now);
                spent[i] = 2;
            }
        };
        run.evaluate_devices(lane, awake, points);
        settle(awake);
        // Where the aim was too long for the budget the device is evaluated again, where it stands.
        Ints missed;
        std::vector<std::array<double, 4>> again;
        for (size_t j = 0; j < awake.size(); j++) if (ahead[j]) {
            const int i = awake[j];
            double line, curved;
            claims(i, stands[i].data(), line, curved);
            note["led"]++;
            if (std::min(line, curved) > 1) { missed.push_back(i); again.push_back(stands[i]); note["led_missed"]++; }
            else { parabola[i] = line > 1 && curved < line; quiet.push_back(i); }
        }
        if (!missed.empty()) { run.evaluate_devices(lane, missed, again); settle(missed); }

        for (int i : quiet) {
            if (parabola[i] == 2) { lane.device[i].model = touch[i]; note["touched_again"]++; }
            else if (parabola[i]) { tangent(bend[i], stands[i].data(), lane.device[i].model); touch[i] = lane.device[i].model; spent[i] = claim[i]; note["parabolas"]++; }
            else lane.device[i].model = bend[i].anchor;
            std::copy(stands[i].begin(), stands[i].end(), lane.device[i].point);
        }
        note[lane.iterations == 0 ? "evaluated_first" : "evaluated_later"] += awake.size() + missed.size();
        run.count.tests += count;
        lane.tested_devices += count;

        if (!audit) return;
        Vec current(c.nodes), charge(c.nodes), current_budget(c.nodes), charge_budget(c.nodes);
        for (int i : quiet) {
            const Linear& m = lane.device[i].model;
            double v[40], at[1][4];
            std::copy(stands[i].begin(), stands[i].end(), at[0]);
            evaluate_points(c.cards[c.devices[i].card], 1, at, (double(*)[40])v);
            const ReplayBudget::Share b = rule.share(bend[i].anchor);
            for (int r = 0; r < 4; r++) {
                double f = m.f[r] - v[r], q = m.q[r] - v[20 + r];
                for (int k = 0; k < 4; k++) { f += m.g[4 * r + k] * (at[0][k] - m.at[k]); q += m.c[4 * r + k] * (at[0][k] - m.at[k]); }
                const int n = c.devices[i].node[r];
                current[n] += f; charge[n] += q;
                current_budget[n] += b.current[r]; charge_budget[n] += b.charge[r];
                const double over = std::max(std::fabs(f) / (b.current[r] + 1e-22), rule.length > 0 ? std::fabs(q) / (b.charge[r] + 1e-30) : 0);
                note["audit_asked"]++;
                note["audit_over"] += over > 1;
                note["audit_worst"] = std::max(note["audit_worst"], over);
            }
        }
        for (int u = 0; u < c.unknowns; u++) {
            const int n = c.node_of[u];
            note["audit_node"] = std::max({note["audit_node"], std::fabs(current[n]) / (current_budget[n] + 1e-22), rule.length > 0 ? std::fabs(charge[n]) / (charge_budget[n] + 1e-30) : 0});
        }
    });
}
