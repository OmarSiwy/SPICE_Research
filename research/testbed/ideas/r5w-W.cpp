// idea: r5w-W
// name: Newton over a window of time steps
// changes: `width` consecutive steps are evaluated and factored together and coupled by one exact sweep; accepted steps
//          leave in front, extrapolated ones join behind, and a step whose time turns out wrong is moved
// class: tolerance
// bench: tran
// hooks: window, next_clock, predict (wraps), regrid
// term: rounds
// options: width=8, strict=0 (1: a step is shortened only once it converged and ngspice's verdict rejects it, so that
//          the accepted grid is ngspice's own; the lanes behind a doomed step are then wasted), remember=0 (r: a step that
//          has not been evaluated where it now stands is forecast with the truncation bound that the round before saw
//          nearest to its time, from steps whose update was under r tolerances; 0: with the last accepted step's)
// kill: under 4x fewer rounds at width 8 on two busy cases, or a worst error over 1.1 of ngspice's
// kill-if: saving("busy", "rounds") < 4 or error_ratio("busy") > 1.1
//       remember (22 Dec, written before its first run; cp-known has the bound): with cg-couple by=block stop=1e-3, ce-publish,
//       strict=1, width 32, dead if rounds plus applications fall by under 5% on both logic_1k and sram_1k at the best r of
//       3, 30, 1000, or rise by over 2% on any of logic_10k, tran_chain_10k, sram_10k, ring_1k, sampler_1k at that r
// record: 6.9, 6.0, 5.4, 6.3x fewer rounds for 1.28, 1.33, 1.58, 1.28x the evaluations on ring, logic, sram and
//          sampler_100, with r5t-R1 (r5 window, section 2)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {

struct Window { double low = 0, high = -1e9; };     // the range of the sources

// What each step of the last round said about the step length its time allows: (time, bound), in order of time.
std::vector<std::pair<double, Bound>> remembered;

// Where the step control will stand after this lane, if it is accepted with the bounds known so far.
Clock forecast(Run& run, const Lane& lane, bool known) {
    Clock clock = lane.before;
    Bound bound{1e300, std::max(run.history.front().bound.second, lane.step.h)};
    if (known) bound = lane.bound;
    else if (!remembered.empty() && lane.time <= remembered.back().first + lane.h) {
        const std::pair<double, Bound>* near = &remembered[0];
        for (const auto& r : remembered) if (std::fabs(r.first - lane.time) < std::fabs(near->first - lane.time)) near = &r;
        bound.second = near->second.second;
    }
    bound.first = std::max(bound.first, .91 * lane.step.h);
    run.hooks.judge(run, clock, lane.step, bound);
    return clock;
}

void set_sources(Run& run, Lane& lane) {
    for (size_t s = 0; s < run.circuit.sources.size(); s++) lane.x[run.circuit.sources[s].node] = run.source_at(s, lane.time);
}

void clip(Run& run, Lane& lane, const Vec& newest, double low, double high) {
    for (int n : run.circuit.node_of) lane.x[n] = std::min(std::max(lane.x[n], std::min(low, newest[n])), std::max(high, newest[n]));
}

void set_time(Run& run, Lane& lane, const Clock& clock) {
    lane.before = clock;
    lane.step = run.hooks.propose(run, lane.before);
    lane.h = lane.step.h;
    lane.time = lane.before.time + lane.step.h;
    run.hooks.formula(run, lane, Past{run, 0});
}

// The window's own trajectory at another time: a line past its end, else the cubic through the points around.
struct Trajectory {
    std::vector<double> time;
    std::vector<Vec> x;
    void add(double t, const Vec& v) { if (time.empty() || t > time.back()) { time.push_back(t); x.push_back(v); } }
    void at(double t, Vec& out) const {
        const int n = time.size();
        if (t > time[n - 1]) {
            const double u = (t - time[n - 1]) / (time[n - 1] - time[n - 2]);
            for (size_t i = 0; i < out.size(); i++) out[i] = x[n - 1][i] + u * (x[n - 1][i] - x[n - 2][i]);
            return;
        }
        int k = 1;
        while (k < n - 1 && time[k] < t) k++;
        const int from = std::max(0, k - 2), to = std::min(n - 1, from + 3);
        std::fill(out.begin(), out.end(), 0);
        for (int a = from; a <= to; a++) {
            double weight = 1;
            for (int b = from; b <= to; b++) if (a != b) weight *= (t - time[b]) / (time[a] - time[b]);
            for (size_t i = 0; i < out.size(); i++) out[i] += weight * x[a][i];
        }
    }
};

void regrid(Run& run, const Window& w, size_t retired, bool rejected) {
    std::vector<Lane>& lanes = run.window;
    if (lanes.empty()) return;
    if (const double under = run.option("remember", 0); under > 0) {
        remembered.clear();
        for (const Lane& lane : lanes) if (lane.evaluated && lane.worst < under) remembered.push_back({lane.time, lane.bound});
    }
    const Vec newest = run.history.front().x;
    for (size_t i = 1; i < lanes.size(); i++)
        for (int n : run.circuit.node_of) lanes[i].x[n] = std::min(std::max(lanes[i].x[n], w.low - w.high), 2 * w.high);
    Trajectory path;
    for (int j = std::min<int>(run.history.size() - 1, 12); j >= 0; j--) path.add(run.history[j].time, run.history[j].x);
    for (const Lane& lane : lanes) path.add(lane.time, lane.x);

    bool changed = false;
    for (size_t i = 0; i < lanes.size(); i++) {
        Lane& lane = lanes[i];
        Clock want = i ? forecast(run, lanes[i - 1], lanes[i - 1].evaluated) : run.clock;
        bool move = changed || (i == 0 && rejected);
        Clock probe = want;
        const Step step = run.hooks.propose(run, probe);
        if (step.stages > 1) refuse("r5w-W moves whole steps: it does not combine with an integrator of several stages");
        // Without a new accepted step the front lane keeps its time, which may have been shortened on purpose.
        if (!move && i == 0 && retired > 0) move = std::fabs(probe.time + step.h - lane.time) > 1e-9 * step.h || step.order != lane.step.order;
        if (!move && i > 0) {
            Lane& before = lanes[i - 1];
            const double bound = before.bound.at(before.before.order);
            const bool near = before.worst < 30;
            if (!run.option("strict", 0) && std::min(2 * before.h, bound) <= .9 * before.h && near && !before.limited) {
                // The lane before will be rejected: shorten it now.
                Clock shorter = before.before;
                shorter.next_step = std::max(bound, .1 * before.h);
                Clock trial = shorter;
                if (run.hooks.propose(run, trial).h < .95 * before.h) {
                    set_time(run, before, shorter);
                    path.at(before.time, before.x);
                    set_sources(run, before);
                    run.count.notes["moved"]++;
                    changed = move = true;
                    want = forecast(run, before, false);
                }
            } else if (std::fabs(step.h - lane.h) > 1e-3 * lane.h && near) move = true;
        }
        if (move) {
            const double time = lane.time;
            const int order = lane.step.order;
            set_time(run, lane, want);
            if (std::fabs(lane.time - time) > 1e-9 * lane.h || order != lane.step.order) {
                path.at(lane.time, lane.x);
                clip(run, lane, newest, w.low - .1, w.high + .1);
                set_sources(run, lane);
                lane.evaluated = false;
                run.count.notes["moved"]++;
            }
            changed = true;
        }
        // The step stays, the clock behind it may not: a step cut to land on a corner ends there whatever length was asked,
        // and the asked length (saved_step) sets the first step after the corner.
        if (!move && step.order == lane.step.order && std::fabs(probe.time + step.h - lane.time) <= 1e-9 * lane.h && std::fabs(step.h - lane.h) <= 1e-9 * lane.h) lane.before = probe;
        if (lane.time > run.end * (1 + 1e-12) || (i > 0 && lanes[i - 1].time >= run.end * (1 - 1e-12))) { lanes.resize(i); break; }
    }
}

} // namespace

IDEA(window, "r5w-W") {
    auto w = std::make_shared<Window>();
    for (const Source& s : run.circuit.sources) {
        w->low = std::min(w->low, s.is_dc ? s.value : std::min(s.low, s.high));
        w->high = std::max(w->high, s.is_dc ? s.value : std::max(s.low, s.high));
    }
    const int width = run.option("width", 8);
    run.hooks.window.replace(idea, [=](Run&) { return width; });
    run.hooks.next_clock.replace(idea, [](Run& run) { return run.window.empty() ? run.clock : forecast(run, run.window.back(), run.window.back().evaluated); });
    run.hooks.predict.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            clip(run, lane, run.history.front().x, w->low - .1, w->high + .1);
            set_sources(run, lane);
        };
    });
    run.hooks.regrid.replace(idea, [=](Run& run, size_t retired, bool rejected) { regrid(run, *w, retired, rejected); });
}
