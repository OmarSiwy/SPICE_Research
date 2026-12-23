// idea: r7c-screen
// name: Charges that cannot set the step are never looked at
// changes: nothing in the answer. Before the step's truncation test each charge site is screened by its nodes: from how far they
//          went in the last three steps and the largest capacitance the transistor can have follows the most its charge's
//          third difference can be, and with it a step it would allow at the very least. Where that is twice the step just made (ngspice never
//          doubles further) the site cannot matter
// class: bitwise
// bench: tran
// hooks: bound (wraps)
// term: iterations
//
// The bound. ngspice's tolerance for a charge is at least 7 reltol chgtol / h, whatever the charge and its current are.
// With C the largest partial of the charge and s_j the sum over the four terminals of how far each went in step j (of length h_j), step j's
// mean current is at most C s_j / h_j; the divided differences follow by the triangle inequality. One comparison a node: a node
// is quiet when four times its own way, times the largest C of its devices, stays under the threshold; a site is looked at only if
// one of its nodes is not.
//
// Outside: Schwarz screening of integrals in quantum chemistry.
//
// options: check=1: the least step over the screened sites is computed too, and a screened site that would have set the step is counted (`screen_missed`)
// notes: screen_sites, screen_kept (sites looked at), screen_steps, screen_missed, screen_nodes (nodes over their threshold)
// kill: written before the first run, in research/round7/c-lines.md
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {
// The most any of the 16 capacitances of a card's transistor reaches over the box of biases, by sampling, with a tenth on top.
double largest_capacitance(const Card& card, double volts) {
    std::vector<std::array<double, 4>> at;
    std::vector<std::array<double, 40>> out;
    for (int g = -8; g <= 8; g++) for (int d = -4; d <= 4; d++) for (int b = -4; b <= 4; b++) at.push_back({volts * d / 4, volts * g / 8, 0, volts * b / 4});
    out.resize(at.size());
    evaluate_points(card, at.size(), (const double(*)[4])at.data(), (double(*)[40])out.data());
    double most = 0;
    for (auto& v : out) for (int k = 24; k < 40; k++) if (std::isfinite(v[k])) most = std::max(most, std::fabs(v[k]));
    return 1.1 * most;
}
}

IDEA(screen, "r7c-screen") {
    auto of_node = std::make_shared<Vec>(), of_card = std::make_shared<Vec>();
    run.hooks.bound.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            const Circuit& c = run.circuit;
            if (of_node->empty()) {
                double volts = 0;
                for (const Source& s : c.sources) volts = std::max({volts, std::fabs(s.value), std::fabs(s.high), std::fabs(s.low)});
                for (const Card& card : c.cards) of_card->push_back(largest_capacitance(card, volts));
                of_node->assign(c.nodes, 0);
                for (const Device& d : c.devices) for (int n : d.node) (*of_node)[n] = std::max((*of_node)[n], 4 * (*of_card)[d.card]);
                for (const TwoTerminal& e : c.capacitors) for (int n : {e.a, e.b}) (*of_node)[n] = std::max((*of_node)[n], 2 * e.value);
            }
            const Point &one = past(1), &two = past(2), &three = past(3);
            const double h[3] = {lane.h, one.h, two.h}, wanted = 2 * lane.h;
            const Tolerances& t = run.tolerance;
            const double charge = t.truncation * t.rel * t.charge / h[0], floor = t.truncation;     // the tolerance at least; over abstol when abstol rules the denominator
            std::vector<char> loud(c.nodes, 0);
            auto& note = run.count.notes;
            for (int n = 0; n < c.nodes; n++) {
                const double C = (*of_node)[n];
                const double a = C * std::fabs(lane.x[n] - one.x[n]) / h[0], b = C * std::fabs(one.x[n] - two.x[n]) / h[1], d = C * std::fabs(two.x[n] - three.x[n]) / h[2];
                const double ab = (a + b) / (h[0] + h[1]), bd = (b + d) / (h[1] + h[2]);
                const bool first = lane.step.order == 1 && !(charge / wanted >= .5 * ab && floor >= wanted);
                const bool second = !(charge / (wanted * wanted) >= .08333333333 * (ab + bd) / (h[0] + h[1] + h[2]) && floor >= wanted * wanted);
                loud[n] = first || second;
                note["screen_nodes"] += loud[n];
            }
            const size_t devices = c.devices.size();
            double screened = 1e300;
            long kept = 0;
            const auto allowed = [&](size_t s) {
                const double q[4] = {lane.charge[s], one.charge[s], two.charge[s], three.charge[s]};
                const double current = t.current + t.rel * std::max(std::fabs(lane.current[s]), std::fabs(one.current[s]));
                const double tolerance = t.truncation * std::max(current, t.rel * std::max(std::max(std::fabs(q[0]), std::fabs(q[1])), t.charge) / h[0]);
                const double a = (q[0] - q[1]) / h[0], b = (q[1] - q[2]) / h[1], d = (q[2] - q[3]) / h[2], ab = (a - b) / (h[0] + h[1]), bd = (b - d) / (h[1] + h[2]);
                double least = std::sqrt(tolerance / std::max(t.current, .08333333333 * std::fabs((ab - bd) / (h[0] + h[1] + h[2]))));
                if (lane.step.order == 1) least = std::min(least, tolerance / std::max(t.current, .5 * std::fabs(ab)));
                return least;
            };
            for (size_t i = 0; i < devices; i++) {
                bool any = false;
                for (int n : c.devices[i].node) any |= loud[n];
                if (any) { kept += 3; continue; }
                for (int k = 0; k < 3; k++) screened = std::min(screened, allowed(3 * i + k));
            }
            for (size_t e = 0; e < c.capacitors.size(); e++) {
                if (loud[c.capacitors[e].a] || loud[c.capacitors[e].b]) { kept++; continue; }
                screened = std::min(screened, allowed(3 * devices + e));
            }
            note["screen_sites"] += c.sites();
            note["screen_kept"] += kept;
            note["screen_steps"]++;
            note["screen_missed"] += screened < wanted * (1 - 1e-12);
            note["screen_margin"] = std::max(note["screen_margin"], wanted / screened);
        };
    });
}
