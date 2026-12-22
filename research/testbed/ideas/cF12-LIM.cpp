// idea: cF12-LIM
// name: Latency insertion: how many explicit steps the run would take
// changes: nothing. At every accepted point the fastest node, conductance over capacitance on the diagonal, gives the longest
//          stable explicit step, 2 C / G. Summed over ngspice's steps that is the least number of dependent steps of any
//          explicit method on this circuit as it is; a node without capacitance would need one inserted and is counted apart
// class: exact
// bench: tran
// hooks: judge (wraps)
// term: iterations
// options: floor=0: farads given to every node (what an inserted capacitor would buy)
// verdict: not killed by this line; decided by cp-explicit (batch paths), with an error estimate
// kill: over ten times ngspice's own dependent iterations on every case of the busy group: an explicit step is one evaluation
//       of every device, so on one core it costs as much as an iteration without its factor, and on a card one launch
// record: argued before: about 4,000 steps against 589 iterations
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
IDEA(explicit_steps, "cF12-LIM") {
    const double floor = run.option("floor", 0);
    run.hooks.judge.wrap([=](auto inner) {
        return [=](Run& run, Clock& clock, const Step& step, const Bound& bound) {
            const Circuit& c = run.circuit;
            const Point& p = run.history.front();
            Vec g(c.nodes, 0), q(c.nodes, floor);
            for (size_t i = 0; i < c.devices.size(); i++) for (int t = 0; t < 4; t++) { const Linear& m = p.device[i].model; g[c.devices[i].node[t]] += std::fabs(m.g[5 * t]); q[c.devices[i].node[t]] += std::fabs(m.c[5 * t]); }
            for (const auto& r : c.resistors) { g[r.a] += 1 / r.value; g[r.b] += 1 / r.value; }
            for (const auto& e : c.capacitors) { q[e.a] += e.value; q[e.b] += e.value; }
            double fastest = 0;
            long bare = 0;
            for (int n : c.node_of) { if (q[n] < 1e-18) bare++; else fastest = std::max(fastest, g[n] / q[n]); }
            auto& notes = run.count.notes;
            notes["explicit_steps"] += std::max(1., step.h * fastest / 2);
            notes["nodes_without_capacitance"] = std::max(notes["nodes_without_capacitance"], double(bare));
            return inner(run, clock, step, bound);
        };
    });
}
