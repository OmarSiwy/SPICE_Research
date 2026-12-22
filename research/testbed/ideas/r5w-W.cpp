// idea: r5w-W
// name: Newton over a window of time steps
// changes: `width` consecutive steps are evaluated and factored together and coupled by one exact sweep; accepted steps
//          leave in front, extrapolated ones join behind, and a step whose time turns out wrong is moved
// class: tolerance
// bench: tran
// hooks: window, next_clock, predict (wraps), regrid
// term: rounds
// options: width=8, strict=0 (1: a step is shortened only once it converged and ngspice's verdict rejects it, so that
//          the accepted grid is ngspice's own; the lanes behind a doomed step are then wasted)
//          corner=0, sure=1: behind a corner the step restarts at a tenth of the step wanted before it was cut to land there.
//          While the step before the corner is not yet solved to `sure` tolerances, that wanted step is guessed from accepted
//          steps: 1 the last time at the same corner of the same source (start or end of a rise or fall), else at the same
//          edge of it; 2 the last corner of any source; 3 the last cycle, its corners and its truncation bounds, when one
//          period holds all sources; 4 what this window assumed there before, whatever its unsolved iterates say since.
//          0 takes what those iterates say. No accepted step ever uses a guess: a wrong one costs rounds
// kill: under 4x fewer rounds at width 8 on two busy cases, or a worst error over 1.1 of ngspice's
// kill-if: saving("busy", "rounds") < 4 or error_ratio("busy") > 1.1
//       corner (22 Dec, before its first run; cp-known has the bound, 1.9x and 1.6x): with cg-couple by=block stop=1e-3,
//       ce-publish, strict=1, one value of corner and of sure (1 or 30) for all circuits, width 32: dead under 20% fewer rounds
//       on sram_10k or on logic_1k, or if rounds rise by over 2% on any of logic_10k, tran_chain_10k, ring_1k, sampler_1k,
//       sram_1k; the accepted steps must be the same to 1e-9 of a step. If it lives, widths 8 and 16 by the same line, reported
//       apart, since the CPU's window lives there
//       DEAD on both circuits (logs/corner-1.txt): sram_10k 29 to 32 rounds for 30, logic_1k 119 to 164 for 112, sampler_1k 41 to
//       47 for 41; at widths 8 and 16 within 4% on sram_10k and logic_10k at best and up to 36% worse
//       Guesses 1 and 3 have nothing to read in a run of one cycle, so the line is asked again, before any run of them, on two
//       decks of several cycles: logic_clocked (ten) and sram_1k_4c (four): 20% fewer rounds on both
//       (Tried first and dead: forecasting with the truncation bound of the round before, nearest in time. sram_10k 30 to 35
//       rounds, logic_1k 112 to 107, 111; campaign/paths/logs/known-2.txt)
// record: 6.9, 6.0, 5.4, 6.3x fewer rounds for 1.28, 1.33, 1.58, 1.28x the evaluations on ring, logic, sram and
//          sampler_100, with r5t-R1 (r5 window, section 2)
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <map>
#include <memory>

namespace {

struct Window { double low = 0, high = -1e9; };     // the range of the sources

// Where the step control will stand after this lane, if it is accepted with the bounds known so far.
Clock forecast(Run& run, const Lane& lane, bool known) {
    Clock clock = lane.before;
    Bound bound{1e300, std::max(run.history.front().bound.second, lane.step.h)};
    if (known) bound = lane.bound;
    bound.first = std::max(bound.first, .91 * lane.step.h);
    run.hooks.judge(run, clock, lane.step, bound);
    return clock;
}

// What the steps wanted before they were cut to land on a corner, from accepted points alone.
struct Corners {
    struct Landing { double time, wanted; std::vector<std::pair<int, int>> of; };     // (source, which of its four corners)
    std::vector<Landing> landings;
    std::vector<std::pair<double, double>> bounds;      // (time, second-order bound) of every accepted step
    std::map<long, double> held;                        // by lane: the wanted step assumed when it was last placed
    size_t read = 0;
};

bool on_corner(const Run& run, double t) {
    auto near = std::lower_bound(run.breakpoints.begin(), run.breakpoints.end(), t - run.breakpoint_gap);
    return near != run.breakpoints.end() && std::fabs(*near - t) <= run.breakpoint_gap;
}

void read_accepted(const Run& run, Corners& c) {
    for (; c.read < run.published.size(); c.read++) {
        const size_t back = run.published.size() - 1 - c.read;
        if (back + 1 >= run.history.size()) continue;
        const Point &p = run.history[back], &before = run.history[back + 1];
        c.bounds.push_back({p.time, p.bound.second});
        const double wanted = std::min(run.longest_step, std::min(2 * before.h, before.bound.second));
        if (!on_corner(run, p.time) || wanted <= p.h * (1 + 1e-9)) continue;          // not cut: nothing was saved
        Corners::Landing l{p.time, wanted, {}};
        for (size_t s = 0; s < run.circuit.sources.size(); s++) {
            const Source& v = run.circuit.sources[s];
            if (v.is_dc) continue;
            const double turn[4] = {0, v.rise, v.rise + v.width, v.rise + v.width + v.fall};
            for (int k = 0; k < 4; k++) { const double cycles = (p.time - v.delay - turn[k]) / v.period; if (cycles > -.5 && std::fabs(cycles - std::round(cycles)) * v.period <= run.breakpoint_gap) l.of.push_back({(int)s, k}); }
        }
        c.landings.push_back(l);
    }
}

double one_period(const Run& run) {
    double longest = 0;
    for (const Source& s : run.circuit.sources) if (!s.is_dc) longest = std::max(longest, s.period);
    for (const Source& s : run.circuit.sources) if (!s.is_dc && std::fabs(longest / s.period - std::round(longest / s.period)) > 1e-6) return 0;
    return longest;
}

// The wanted step to assume at a corner whose own is not known yet; 0: no guess.
double guess(const Run& run, const Corners& c, double t, int by) {
    if (c.landings.empty()) return 0;
    if (by == 2) return c.landings.back().wanted;
    if (by == 3) {
        const double period = one_period(run);
        for (const auto& l : c.landings) if (period > 0 && std::fabs(l.time + period - t) <= run.breakpoint_gap) return l.wanted;
        return 0;
    }
    if (by != 1) return 0;
    for (int exact = 1; exact >= 0; exact--) for (size_t i = c.landings.size(); i-- > 0;) for (auto [s, k] : c.landings[i].of) {
        const Source& v = run.circuit.sources[s];
        const double turn[4] = {0, v.rise, v.rise + v.width, v.rise + v.width + v.fall};
        for (int other = 0; other < 4; other++) {
            if (exact ? other != k : other / 2 != k / 2) continue;
            const double cycles = (t - v.delay - turn[other]) / v.period;
            if (cycles > -.5 && std::fabs(cycles - std::round(cycles)) * v.period <= run.breakpoint_gap) return c.landings[i].wanted;
        }
    }
    return 0;
}

// The clock behind lane j, for the step after it.
Clock behind(Run& run, Corners& c, size_t j) {
    std::vector<Lane>& lanes = run.window;
    Lane& lane = lanes[j];
    const int by = run.option("corner", 0);
    const bool solved = j == 0 || (lanes[j - 1].evaluated && lanes[j - 1].worst < run.option("sure", 1));
    Clock clock = forecast(run, lane, lane.evaluated);
    if (by == 0) return clock;
    if (by == 3 && !lane.evaluated) {
        const double then = lane.time - one_period(run);
        const std::pair<double, double>* near = nullptr;
        for (const auto& b : c.bounds) if (std::fabs(b.first - then) <= .5 * lane.h && (!near || std::fabs(b.first - then) < std::fabs(near->first - then))) near = &b;
        if (near) { Lane replayed; replayed.before = lane.before; replayed.step = lane.step; replayed.bound = {1e300, near->second}; clock = forecast(run, replayed, true); }
    }
    if (!on_corner(run, lane.time)) return clock;
    if (!solved) {
        if (by == 4) { if (auto h = c.held.find(lane.id); h != c.held.end()) clock.saved_step = h->second; }
        else if (const double g = guess(run, c, lane.time, by); g > 0) clock.saved_step = g;
    }
    c.held[lane.id] = clock.saved_step;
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

void regrid(Run& run, const Window& w, Corners& corners, size_t retired, bool rejected) {
    std::vector<Lane>& lanes = run.window;
    read_accepted(run, corners);
    if (lanes.empty()) return;
    const Vec newest = run.history.front().x;
    for (size_t i = 1; i < lanes.size(); i++)
        for (int n : run.circuit.node_of) lanes[i].x[n] = std::min(std::max(lanes[i].x[n], w.low - w.high), 2 * w.high);
    Trajectory path;
    for (int j = std::min<int>(run.history.size() - 1, 12); j >= 0; j--) path.add(run.history[j].time, run.history[j].x);
    for (const Lane& lane : lanes) path.add(lane.time, lane.x);

    bool changed = false;
    for (size_t i = 0; i < lanes.size(); i++) {
        Lane& lane = lanes[i];
        Clock want = i ? behind(run, corners, i - 1) : run.clock;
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
    auto corners = std::make_shared<Corners>();
    run.hooks.next_clock.replace(idea, [=](Run& run) { return run.window.empty() ? run.clock : behind(run, *corners, run.window.size() - 1); });
    run.hooks.predict.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            clip(run, lane, run.history.front().x, w->low - .1, w->high + .1);
            set_sources(run, lane);
        };
    });
    run.hooks.regrid.replace(idea, [=](Run& run, size_t retired, bool rejected) { regrid(run, *w, *corners, retired, rejected); });
}
