// idea: r3-S3
// name: Charge-exact ramps
// changes: only the first corner of a cluster of overlapping ramps is a breakpoint. Inside the cluster a source that drives
//          the circuit through resistors alone takes, at the end of a step, the value that makes the step's charge exact
// class: approximate (another grid)
// bench: tran
// hooks: propose (wraps), source
// term: steps
// options: exact=1
// kill: it still loses at 17 pins: under 1x of ngspice's iterations at equal error on skew_17, or under 1.5x on skew_150
// kill-if: at_equal_error("skew_17", "iterations") < 1 or at_equal_error("skew_50", "iterations") < 1.5
// record: 1,215 to 611 steps at 10,000 gates, a loss under 50 pins (round 3, toy, TR-BDF2)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

namespace {

// The integral of a pulse source from 0 to t.
double integral(const Source& s, double from, double to) {
    // Between two corners the source is a line: the trapezoid over the corners inside is exact.
    Vec at{from, to};
    for (int n = 0;; n++) {
        const double t = s.delay + n * s.period;
        if (t >= to) break;
        for (double corner : {t, t + s.rise, t + s.rise + s.width, t + s.rise + s.width + s.fall}) if (corner > from && corner < to) at.push_back(corner);
    }
    std::sort(at.begin(), at.end());
    double sum = 0;
    for (size_t k = 1; k < at.size(); k++) sum += .5 * (at[k] - at[k - 1]) * (s.at(at[k]) + s.at(at[k - 1]));
    return sum;
}

} // namespace

IDEA(charge_exact, "r3-S3") {
    auto linear = std::make_shared<std::vector<char>>();                    // sources that reach the circuit through resistors
    auto repaired = std::make_shared<double>(-1.);
    const bool exact = run.option("exact", 1);
    run.hooks.propose.wrap([=](auto inner) {
        return [=](Run& run, Clock& clock) {
            const Circuit& c = run.circuit;
            if (linear->empty()) {
                for (const Source& s : c.sources) linear->push_back(!s.is_dc && c.devices_at[s.node].empty());
                for (const TwoTerminal& e : c.capacitors) for (int n : {e.a, e.b}) if (c.source_of[n] >= 0) (*linear)[c.source_of[n]] = 0;
                // The ramps, merged where they overlap: a cluster keeps its first corner.
                std::vector<std::pair<double, double>> ramps;
                for (const Source& s : c.sources) {
                    if (s.is_dc) continue;
                    for (int n = 0; s.delay + n * s.period < run.end; n++) {
                        const double t = s.delay + n * s.period;
                        ramps.push_back({t, t + s.rise});
                        ramps.push_back({t + s.rise + s.width, t + s.rise + s.width + s.fall});
                    }
                }
                std::sort(ramps.begin(), ramps.end());
                Vec kept{0};
                double until = -1;
                for (auto [a, b] : ramps) {
                    if (a >= run.end) break;
                    if (a > until && a > kept.back() + run.breakpoint_gap) kept.push_back(a);
                    until = std::max(until, b);
                }
                kept.push_back(run.end);
                run.count.notes["breakpoints_before"] = run.breakpoints.size();
                run.count.notes["breakpoints"] = kept.size();
                run.breakpoints = kept;
            }
            // The accepted point goes on with the sources' true values: its currents were made with the others.
            Point& point = run.history.front();
            if (exact && point.time > *repaired) {
                *repaired = point.time;
                for (const TwoTerminal& r : c.resistors)
                    for (auto [node, far] : {std::pair{r.a, r.b}, std::pair{r.b, r.a}}) {
                        const int s = c.source_of[node];
                        if (s < 0 || !(*linear)[s] || c.source_of[far] >= 0) continue;
                        point.I[far] -= (point.x[node] - run.source_at(s, point.time)) / r.value;
                    }
                for (size_t s = 0; s < c.sources.size(); s++) if ((*linear)[s]) {
                    const int n = c.sources[s].node;
                    point.x[n] = run.source_at(s, point.time);
                    if (!run.published.empty() && run.published.back().time == point.time) run.published.back().x[n] = point.x[n];
                }
            }
            return inner(run, clock);
        };
    });
    run.hooks.source.replace(idea, [=](Run& run, const Lane& lane, size_t s) {
        const double now = run.source_at(s, lane.time);
        if (!exact || linear->empty() || !(*linear)[s]) return now;
        if (run.hooks.window(run) > 1) refuse("r3-S3 corrects the published point: one lane only");
        const double mean = integral(run.circuit.sources[s], lane.time - lane.h, lane.time) / lane.h;
        return lane.step.order == 1 ? mean : 2 * mean - run.source_at(s, lane.time - lane.h);
    });
}
