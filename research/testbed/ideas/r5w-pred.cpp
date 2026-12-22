// idea: r5w-pred
// name: Better guesses for the far steps of a window
// changes: a step that joins behind the window starts from another guess than the line through the two steps before it.
//          `guess`: 1 the waveform one stimulus period ago, moved to the newest accepted point; 2 one sweep of the blocks
//          in signal-flow order at the new time (cA11-MOTIS as a predictor); 3 the solution itself, from a run before
//          this one that is not counted: the bound on any predictor; 4 the last accepted point, held
// class: tolerance (starts only)
// bench: tran
// hooks: predict (wraps; name it after r5w-W)
// term: rounds
// options: guess=1. period: seconds; without it the longest period of the sources, if all others divide it
// kill: by hand, since it is judged against r5w-W and not against ngspice: r5w-W's rounds over r5w-W+r5w-pred's under 1.3 at
//       width 8 on logic_clocked for guess 1, and on the busy group for guess 2 (the line of the verdict). If guess 3 stays
//       under 1.3 there, no predictor can pass
// kill-if: False
// record: bounded at 1.4 to 2.1 for a perfect predictor (r5 window, 6)
#include "flow.hpp"
#include <cmath>
#include <memory>

namespace {
// A waveform read along its lines.
bool read_at(const std::vector<Point>& points, double t, Vec& x) {
    if (points.size() < 2 || t < points.front().time || t > points.back().time) return false;
    size_t low = 0, high = points.size() - 1;
    while (high - low > 1) { const size_t middle = (low + high) / 2; (points[middle].time <= t ? low : high) = middle; }
    const double u = (t - points[low].time) / (points[high].time - points[low].time);
    x.resize(points[low].x.size());
    for (size_t n = 0; n < x.size(); n++) x[n] = points[low].x[n] + u * (points[high].x[n] - points[low].x[n]);
    return true;
}
}

IDEA(far_guess, "r5w-pred") {
    const int guess = run.option("guess", 1);
    auto solved = std::make_shared<std::vector<Point>>();
    auto flow = std::make_shared<Flow>();
    auto local = std::make_shared<LocalSolver>();
    double period = run.option("period", 0);
    if (guess == 1 && period == 0) {
        for (const Source& s : run.circuit.sources) if (!s.is_dc) period = std::max(period, s.period);
        for (const Source& s : run.circuit.sources) if (!s.is_dc && std::fabs(period / s.period - std::round(period / s.period)) > 1e-6) refuse("r5w-pred: the sources share no period");
    }
    run.hooks.predict.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane, const Past& past) {
            inner(run, lane, past);
            const Circuit& c = run.circuit;
            if (guess == 3 && solved->empty()) {
                Run twin;                                       // ngspice's own run of the same deck
                twin.circuit = run.circuit;
                ngspice_hooks(twin);
                twin.prepare();
                run_transient(twin, run.history.back().x);
                *solved = std::move(twin.published);
            }
            Vec x;
            if (guess == 1) {
                Vec then;
                const Point& newest = run.history.front();
                if (!read_at(run.published, lane.time - period, x) || !read_at(run.published, newest.time - period, then)) return;
                for (int n : c.node_of) lane.x[n] = x[n] + (newest.x[n] - then[n]);
            } else if (guess == 3) { if (read_at(*solved, lane.time, x)) for (int n : c.node_of) lane.x[n] = x[n]; }
            else if (guess == 4) { for (int n : c.node_of) lane.x[n] = run.history.front().x[n]; }
            else {
                if (flow->blocks.empty()) *flow = signal_flow(c, run.option("merge", 16));
                Vec before(c.nodes, 0);
                // The charges of a lane that is not solved yet are those of its last evaluation; a fresh one has none.
                for (int j = 1; j <= Formula::depth; j++) {
                    const double q = lane.formula.q[j], i = lane.formula.i[j];
                    if (q == 0 && i == 0) continue;
                    const Point& p = past(j);
                    for (int n = 0; n < c.nodes; n++) before[n] += q * p.Q[n] + i * p.I[n];
                }
                for (size_t s = 0; s < c.sources.size(); s++) lane.x[c.sources[s].node] = run.source_at(s, lane.time);
                for (const Block& block : flow->blocks) {
                    const Vec held = lane.x;
                    if (local->solve(run, lane, block, lane.x, lane.formula.a, before, 8, .3, 10) < 0) for (int n : block.nodes) lane.x[n] = held[n];
                }
                lane.device = past(1).device;
            }
        };
    });
}
