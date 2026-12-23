// idea: r7a-forget
// name: How soon a circuit forgets the state it was started from
// changes: nothing of ngspice's run; beside it, from three cuts, second runs on the same grid from a poor state: `bits`, every
//          node at its nearer rail; `late`, the state of `back` steps before. Charge currents start at zero, the first steps are
//          backward Euler. Printed, step by step: the distance to the first run, worst node, rms over
//          nodes, nodes off by over 1 mV (of them those that no gate hangs on)
// class: a measurement
// bench: tran
// hooks: transient
// term: steps
// options: back=5, damped=10: so many first steps by backward Euler; with one, the trapezoid carries the jump of the start
//          through every stiff node, in turn above and below, until a corner stops it (seen in the first run, void)
// kill: research/round7/a/LINES.md, A
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

IDEA(forget, "r7a-forget") {
    const int back = run.option("back", 5), damped = run.option("damped", 10);
    run.hooks.transient.replace(idea, [=](Run& run) {
        const Vec start = run.history.front().x;
        Run first;
        first.circuit = run.circuit;
        ngspice_hooks(first);
        first.prepare();
        run_transient(first, start);
        const std::vector<Point>& grid = first.published;
        const int steps = grid.size(), nodes = run.circuit.nodes;
        double high = 0;
        std::vector<char> gated(nodes, 0);                      // a gate hangs on it; the others are inside a stack, or wire
        for (const Device& d : run.circuit.devices) gated[d.node[1]] = 1;
        for (size_t s = 0; s < run.circuit.sources.size(); s++) if (run.circuit.sources[s].is_dc) high = std::max(high, run.source_at(s, 0));
        for (int quarter = 1; quarter < 4; quarter++) for (int kind = 0; kind < 2; kind++) {
            const int cut = steps * quarter / 4;
            Vec x = kind ? grid[std::max(0, cut - back)].x : grid[cut].x;
            if (!kind) for (double& v : x) v = v > high / 2 ? high : 0;
            const double begin = grid[cut].time;
            Run second;
            second.circuit = run.circuit;
            ngspice_hooks(second);
            auto next = [&](double time) { int i = cut + 1; while (i < steps && grid[i].time - begin <= time * (1 + 1e-9) + 1e-18) i++; return i; };
            second.hooks.source.wrap([&](auto inner) { return [&, inner](Run& r, const Lane& lane, size_t s) { (void)inner; return r.source_at(s, lane.time + begin); }; });
            second.hooks.propose.replace(idea, [&](Run& r, Clock& c) {
                const int i = next(c.time);
                c.next_step = (i < steps ? grid[i].time : grid.back().time) - begin - c.time;
                return Step{c.next_step, r.published.size() < (size_t)damped ? 1 : grid[std::min(i, steps - 1)].order, 1, Limit::cap};
            });
            second.hooks.judge.replace(idea, [](Run&, Clock& c, const Step& step, const Bound&) { c.time += step.h; c.first = false; return true; });
            second.circuit.analysis.end = grid.back().time - begin;
            second.prepare();
            run_transient(second, x);
            std::printf("FORGET %s cut %d of %d at %.3f ns:", kind ? "late" : "bits", cut, steps, begin * 1e9);
            for (size_t k = 0; k < second.published.size() && cut + 1 + (int)k < steps; k++) {
                const Point &a = second.published[k], &b = grid[cut + 1 + k];
                double worst = 0, sum = 0;
                int over = 0, inside = 0;
                for (int n = 1; n < nodes; n++) { const double e = std::fabs(a.x[n] - b.x[n]); worst = std::max(worst, e); sum += e * e; over += e > 1e-3; inside += e > 1e-3 && !gated[n]; }
                if (k == 0 || (k + 1) % 20 == 0) std::printf(" %zu:%.1e/%.1e/%d(%d)", k + 1, worst, std::sqrt(sum / (nodes - 1)), over, inside);
            }
            std::printf("\n");
            std::fflush(stdout);
        }
        run.published = first.published;
        run.history.front() = first.history.front();
        run.count = first.count;
    });
}
