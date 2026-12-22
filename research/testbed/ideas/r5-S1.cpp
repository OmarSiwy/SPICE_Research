// idea: r5-S1
// name: Independent-set ordering (the ordering of the thin lane factor)
// changes: each round eliminates a whole independent set of nodes within one of the least degree, so that a wire is
//          folded in halves and not eaten from its end
// class: tolerance (another order of rounding)
// bench: matrix, tran
// hooks: the linear solver
// term: factor_pairs
// kill: over 5x the pairs of KLU, or over 30 levels, on post_200_shuffled
// kill-if: saving("post_200_shuffled", "factor_pairs") < 0.2 or note("post_200_shuffled", "levels") > 30
// record: tran_post_200 from 1,089 levels to 11 for about 4x the pairs; tran_chain_1k from 499 to 9 (r5 solver, S1)
//
// This file is also the example of an idea on the linear solver: it overrides the order and nothing else.
#include "../engine/run.hpp"
#include <algorithm>

namespace {

struct IndependentSets : StaticLU {
    const char* name() const override { return "static LU, independent sets"; }
    Ints order(const std::vector<Ints>& neighbours) const override {
        std::vector<Ints> adj = neighbours;
        const int count = adj.size();
        std::vector<char> done(count, 0);
        Ints sequence, blocked(count, -1), merged;
        for (int round = 0; (int)sequence.size() < count; round++) {
            size_t least = count;
            for (int v = 0; v < count; v++) if (!done[v]) least = std::min(least, adj[v].size());
            Ints chosen;
            for (int v = 0; v < count; v++) {
                if (done[v] || adj[v].size() > least + 1 || blocked[v] == round) continue;
                chosen.push_back(v);
                for (int u : adj[v]) blocked[u] = round;
            }
            for (int v : chosen) {
                done[v] = 1;
                sequence.push_back(v);
                for (int u : adj[v]) {
                    merged.clear();
                    std::set_union(adj[u].begin(), adj[u].end(), adj[v].begin(), adj[v].end(), std::back_inserter(merged));
                    merged.erase(std::remove_if(merged.begin(), merged.end(), [&](int z) { return z == u || z == v; }), merged.end());
                    adj[u] = merged;
                }
            }
        }
        return sequence;
    }
};

} // namespace

IDEA(independent_sets, "r5-S1") { run.install_solver(idea, std::make_shared<IndependentSets>()); }
