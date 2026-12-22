// idea: cA11-MLN
// name: Local solves before every global Newton system: multilevel Newton, RASPEN, and MOTIS as a predictor
// changes: before the devices are evaluated for a global iterate, every block (nodes joined by channels and resistors) is
//          solved alone with what it reads held, and the global system is linearised at those solutions. With each block's
//          own equations solved, that system is the outer Newton of multilevel Newton on what passes between blocks, and
//          the RASPEN step for blocks without overlap
// class: exact (the test and the equations are ngspice's; only the points on the way differ)
// bench: op, tran
// hooks: evaluate (wraps), start
// term: iterations
// options: order=1: blocks in signal-flow order, each on the newest values (0: all at once on the last ones, for a card).
//          first=0: 1 solves locally before a step's first iterate only (cA11-MOTIS as a predictor: one sweep a step).
//          inner=20: most local iterations. sweeps=1. merge=16. clamp=0.3 volts
// kill: at the operating point, global iterations plus the most local ones a sweep takes in a row exceed ngspice's 22 on
//       sampler_100 (the line of the verdict); in a transient, under 1.2x fewer global systems on the busy group. Both
//       must hold to kill the idea; each use gets its own number
// kill-if: iterations("sampler_100") + note("sampler_100", "most_local") > 22 and saving("busy", "iterations") < 1.2
// record: none; ESpice's census (internal nodes lead 8.6% of hard iterates) closed the elimination inside devices only
#include "flow.hpp"
#include <memory>

IDEA(local_first, "cA11-MLN") {
    auto flow = std::make_shared<Flow>();
    auto local = std::make_shared<LocalSolver>();
    const int inner = run.option("inner", 20), sweeps = run.option("sweeps", 1);
    const bool order = run.option("order", 1), first = run.option("first", 0);
    const double clamp = run.option("clamp", .3);
    const bool transient = run.circuit.analysis.kind == Analysis::Tran;
    if (!transient) run.hooks.start.replace(idea, [](Run& run, Lane& lane) {   // from zero, the sources at their values
        std::fill(lane.x.begin(), lane.x.end(), 0);
        for (size_t s = 0; s < run.circuit.sources.size(); s++) lane.x[run.circuit.sources[s].node] = run.source_at(s, 0);
        for (const Nodeset& set : run.circuit.nodesets) lane.x[set.node] = set.volts;
        return true;
    });
    run.hooks.evaluate.wrap([=](auto evaluate) {
        return [=](Run& run, Lane& lane) {
            const Circuit& c = run.circuit;
            if (flow->blocks.empty()) *flow = signal_flow(c, run.option("merge", 16));
            const bool in_time = run.end > 0;
            if ((first && lane.iterations > 0) || run.cold) { evaluate(run, lane); return; }
            Vec past;
            if (in_time) {
                past.assign(c.nodes, 0);
                const Past at{run, size_t(&lane - run.window.data())};
                for (int j = 1; j <= Formula::depth; j++) {
                    const double q = lane.formula.q[j], i = lane.formula.i[j];
                    if (q == 0 && i == 0) continue;
                    const Point& p = at(j);
                    for (int n = 0; n < c.nodes; n++) past[n] += q * p.Q[n] + i * p.I[n];
                }
                for (size_t s = 0; s < c.sources.size(); s++) lane.x[c.sources[s].node] = run.source_at(s, lane.time);
            }
            double most = 0, depth_most = 0;
            for (int sweep = 0; sweep < sweeps; sweep++) {
                const Vec held = lane.x;
                Vec level(flow->levels, 0);
                for (const Block& block : flow->blocks) {
                    int used;
                    if (order) used = local->solve(run, lane, block, lane.x, lane.formula.a, past, inner, clamp);
                    else {
                        Vec x = held;
                        used = local->solve(run, lane, block, x, lane.formula.a, past, inner, clamp);
                        for (int n : block.nodes) lane.x[n] = x[n];
                    }
                    if (used < 0) { for (int n : block.nodes) lane.x[n] = held[n]; run.count.notes["blocks_given_up"]++; }
                    level[block.level] = std::max(level[block.level], (double)std::abs(used));
                    run.count.notes["local_iterations"] += std::abs(used);
                }
                double chain = 0;
                for (double l : level) { most = std::max(most, l); chain += l; }
                depth_most += order ? chain : most;
            }
            run.count.notes["most_local"] = std::max(run.count.notes["most_local"], depth_most);   // the longest chain of local solves before one system
            run.count.notes["waves"] += depth_most;
            for (size_t i = 0; i < lane.device.size(); i++) for (int k = 0; k < 4; k++) lane.device[i].point[k] = lane.x[c.devices[i].node[k]];
            evaluate(run, lane);
        };
    });
}
