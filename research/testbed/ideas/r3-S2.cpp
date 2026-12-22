// idea: r3-S2
// name: Lookahead at the digital boundary (with D-D7, D-P9 and V11: crossings, response delay and dated events in the contract)
// changes: behavioural flip-flops on transistor circuits. Their clock is the output of a transistor buffer, so its edge is a
//          crossing the solver must find; flip-flop k toggles its pin p<k> on every (k mod 3 + 1)-th rise, a ramp that starts
//          `delay` after the crossing (3 ps more a pin); the first quarter of the receivers o<k> are sensed and toggle a pin
//          a<k> in the same way. rule=0: the incumbent, a step that crossed is refused and lands on the crossing.
//          rule=1: the crossing is located on the step's own line and handed over; the step is refused only when the answer
//          is due inside it
// class: approximate (events)
// bench: tran
// hooks: propose, bound (wrap), judge (wraps), source
// term: iterations
// options: rule=1 delay=30 (ps)
// kill: runs of the digital side stay over 1.5 an event at a delay of 30 ps (the ledger's line)
// kill-if: note("flops_16", "engine_runs") > 1.5 * note("flops_16", "events")
// record: 3.0 to 5.3 runs an event down to 1, step cuts from 10-150 to 6-8 (round 3, toy)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {

struct Pin { size_t source; double from = 0, to = 0, start = 1e9; };
struct Sense { int node; double level; bool high = false; std::vector<int> pins; long rises = 0; bool both; };

struct Digital {
    std::vector<Pin> pins;
    std::vector<Sense> senses;
    Vec corners;                                                // ramps still to come
    double refuse_to = 0;                                       // over 0: the step must end here
    std::vector<std::pair<double, size_t>> found;               // crossings of the step just solved
    bool ready = false;
};

const double ramp = 50e-12;

} // namespace

IDEA(lookahead, "r3-S2") {
    auto d = std::make_shared<Digital>();
    const bool ahead = run.option("rule", 1);
    const double delay = run.option("delay", 30) * 1e-12;
    auto value = [=](size_t source, double t) {
        for (const Pin& p : d->pins) if (p.source == source) return p.from + (p.to - p.from) * std::min(1., std::max(0., (t - p.start) / ramp));
        return 1e300;
    };
    run.hooks.source.replace(idea, [=](Run& run, const Lane& lane, size_t s) { const double v = value(s, lane.time); return v < 1e299 ? v : run.source_at(s, lane.time); });
    run.hooks.propose.wrap([=](auto inner) {
        return [=](Run& run, Clock& clock) {
            const Circuit& c = run.circuit;
            auto& notes = run.count.notes;
            if (!d->ready) {
                d->ready = true;
                auto node = [&](const std::string& name) { auto at = std::find(c.node_names.begin(), c.node_names.end(), name); return at == c.node_names.end() ? -1 : int(at - c.node_names.begin()); };
                auto pin = [&](const std::string& name) { const int n = node(name); if (n < 0) return -1; d->pins.push_back({size_t(c.source_of[n])}); return int(d->pins.size()) - 1; };
                Sense clocked{node("ck"), .6, false, {}, 0, false};
                for (int k = 0;; k++) { const int p = pin("p" + std::to_string(k)); if (p < 0) break; clocked.pins.push_back(p); }
                d->senses.push_back(clocked);
                for (int k = 0;; k++) { const int p = pin("a" + std::to_string(k)); if (p < 0) break; d->senses.push_back({node("o" + std::to_string(k)), .6, false, {p}, 0, true}); }
                for (Sense& s : d->senses) s.high = run.history.front().x[s.node] > s.level;
            }
            // The step before was accepted: hand its crossings over, in time order.
            std::sort(d->found.begin(), d->found.end());
            for (auto [t, which] : d->found) {
                Sense& s = d->senses[which];
                s.high = !s.high;
                if (!s.both && !s.high) continue;               // the falling clock wakes nobody
                notes["events"]++;
                notes["engine_runs"]++;
                s.rises++;
                for (size_t k = 0; k < s.pins.size(); k++) {
                    if (!s.both && s.rises % long(k % 3 + 1)) continue;
                    Pin& p = d->pins[s.pins[k]];
                    p.from = p.to;
                    p.to = p.to > .6 ? 0 : 1.2;
                    p.start = t + delay + 3e-12 * k;
                    for (double corner : {p.start, p.start + ramp}) {
                        if (corner >= run.end) continue;
                        auto at = std::lower_bound(run.breakpoints.begin(), run.breakpoints.end(), corner - run.breakpoint_gap);
                        if (std::fabs(*at - corner) > run.breakpoint_gap) run.breakpoints.insert(at, corner);
                    }
                }
            }
            d->found.clear();
            Step step = inner(run, clock);
            if (d->refuse_to > clock.time && d->refuse_to < clock.time + step.h * (1 - 1e-9)) {
                clock.saved_step = std::max(clock.saved_step, step.h);
                clock.next_step = step.h = d->refuse_to - clock.time;
                step.limit = Limit::breakpoint;
            }
            return step;
        };
    });
    run.hooks.bound.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            const Point& before = past(1);
            d->found.clear();
            double due = 1e300, first = 1e300;
            for (size_t k = 0; k < d->senses.size(); k++) {
                const Sense& s = d->senses[k];
                const double a = before.x[s.node], b = lane.x[s.node] + lane.dx[s.node];
                if ((b > s.level) == s.high) continue;
                const double t = before.time + lane.h * std::min(1., std::max(0., (s.level - a) / (b - a)));
                d->found.push_back({t, k});
                if (s.both || !s.high) { first = std::min(first, t); due = std::min(due, t + delay); }
            }
            d->refuse_to = 0;
            if (d->found.empty() || first > 1e299) return;
            const double slack = 2e-12;                         // VerA's: a landing this close to the crossing will do
            const bool back = ahead ? due < lane.time * (1 - 1e-12) : lane.time - first > slack;
            if (!ahead) run.count.notes["engine_runs"] += back; // the engine ran at the point that is now thrown away
            if (back) { d->refuse_to = ahead ? due : first + slack / 2; run.count.notes["steps_refused_for_events"]++; }
        };
    });
    run.hooks.judge.wrap([=](auto inner) {
        return [=](Run& run, Clock& clock, const Step& step, const Bound& bound) {
            if (d->refuse_to > 0 && !clock.first) {
                clock.next_step = d->refuse_to - clock.time;
                d->found.clear();
                return false;
            }
            const bool good = inner(run, clock, step, bound);
            if (!good) d->found.clear();
            return good;
        };
    });
}
