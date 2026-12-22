// idea: r5-run-R7
// name: Chain operating points in segments, solved for both input rails: what the cuts look like
// changes: counts and stops. The block order of flow.hpp is cut into `segments`; a block can be solved ahead for both rails
//          only if all it depends on inside its segment hangs on one net from before the cut
// class: exact
// bench: op
// hooks: transient (replaced: prints one line and ends the program)
// term: iterations
// options: segments=8
// kill: on the logic circuits under 80% of the blocks behind a cut hang on at most one net from before it, or under 80% of
//       those nets lie within 1% of a rail, or equal stages solved once leave at most 100 to solve
// record: a chain: every cut has one input, on a rail
#include "flow.hpp"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <set>
IDEA(both_rails, "r5-run-R7") {
    run.hooks.transient.replace(idea, [](Run& run) {
        const Circuit& c = run.circuit;
        const Flow flow = signal_flow(c, run.option("merge", 8), run.option("rail", 64));
        const Vec& x = run.history.front().x;
        double top = 0;
        for (const Source& s : c.sources) top = std::max(top, x[s.node]);
        const int segments = std::min<int>(run.option("segments", 8), flow.levels), depth = (flow.levels + segments - 1) / segments;
        std::vector<int> block_of(c.nodes, -1);
        for (size_t b = 0; b < flow.blocks.size(); b++) for (int n : flow.blocks[b].nodes) block_of[n] = b;
        std::vector<std::set<int>> from(flow.blocks.size());
        std::set<int> cut_nets;
        long behind = 0, one = 0;
        std::set<std::vector<long>> stages;
        for (size_t b = 0; b < flow.blocks.size(); b++) {
            const Block& block = flow.blocks[b];
            std::vector<long> stage;
            for (int i : block.devices) { stage.push_back(c.devices[i].card); for (int n : c.devices[i].node) stage.push_back(std::lround(x[n] * 1e3)); }
            stages.insert(stage);
            const int segment = block.level / depth;
            for (int n : block.reads) {
                const int a = block_of[n];
                if (a < 0 || flow.blocks[a].level >= block.level) continue;     // a source, or a net against the order
                if (flow.blocks[a].level / depth == segment) from[b].insert(from[a].begin(), from[a].end());
                else from[b].insert(n);
            }
            if (segment == 0) continue;
            behind++;
            one += from[b].size() <= 1;
            cut_nets.insert(from[b].begin(), from[b].end());
        }
        long railed = 0;
        for (int n : cut_nets) railed += std::min(std::fabs(x[n]), std::fabs(top - x[n])) <= .01 * top;
        std::printf("{\"case\": \"%s\", \"blocks\": %zu, \"levels\": %d, \"segments\": %d, \"behind_a_cut\": %ld, \"one_input\": %.3f, \"cut_nets\": %zu, \"on_a_rail\": %.3f, \"different_stages\": %zu}\n",
                    c.name.c_str(), flow.blocks.size(), flow.levels, segments, behind, behind ? double(one) / behind : 1, cut_nets.size(), cut_nets.empty() ? 1 : double(railed) / cut_nets.size(), stages.size());
        std::fflush(stdout);
        std::_Exit(0);
    });
}
