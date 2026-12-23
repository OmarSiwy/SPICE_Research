// idea: ci-structure
// name: What a circuit's graph says before any run about relaxing it block by block
// changes: nothing: prints one line and ends the program. For the choice between ci-relax and Newton on the whole circuit
// class: exact
// bench: tran
// hooks: transient (replaced)
// term: none
// kill: none of its own; the rule made of it is judged in research/campaign/iterations/choose.py
// record: none
#include "flow.hpp"
#include <cstdio>
#include <cstdlib>
IDEA(structure, "ci-structure") {
    run.hooks.transient.replace(idea, [](Run& run) {
        const Circuit& c = run.circuit;
        const Flow flow = signal_flow(c, run.option("merge", 8), run.option("rail", 64));
        long mesh = 0, small = 0, largest = 0, count = 0, tied = 0;
        std::vector<char> on_mesh(c.nodes, 0);
        for (const Block& b : flow.blocks) {
            const long n = b.nodes.size();
            if (b.mesh) { mesh += n; for (int m : b.nodes) on_mesh[m] = 1; continue; }
            count++; largest = std::max(largest, n); if (n <= 8) small += n;
        }
        for (const Device& d : c.devices) tied += on_mesh[d.node[0]] || on_mesh[d.node[2]];     // a channel cut from the wires it hangs on
        std::printf("{\"case\": \"%s\", \"devices\": %zu, \"unknowns\": %d, \"blocks\": %ld, \"largest\": %ld, \"in_small\": %.3f, \"mesh\": %.3f, \"tied\": %.3f, \"levels\": %d, \"backward\": %ld, \"resistors\": %zu}\n",
                    c.name.c_str(), c.devices.size(), c.unknowns, count, largest, double(small) / c.unknowns, double(mesh) / c.unknowns, c.devices.empty() ? 0. : double(tied) / c.devices.size(), flow.levels, flow.backward, c.resistors.size());
        std::fflush(stdout);
        std::_Exit(0);
    });
}
