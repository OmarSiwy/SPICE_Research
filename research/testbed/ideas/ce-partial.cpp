// idea: ce-partial
// name: Factor again only what a device that was evaluated has changed
// changes: a pivot whose own entries and whose descendants' entries are the same bits as in the last factor keeps its
//          row, its column and its contribution. With replay the entries of a quiet region are the same bits as long as
//          the step keeps its length
// class: bitwise
// bench: tran
// hooks: a linear solver (the testbed's own, which still does all the arithmetic and counts only what had to change)
// term: factor_pairs
// kill: with ce-trust, under 1.5x fewer products than all of them on both of logic_10k and sram_10k. (Alone it is
//       ES-partial, which redid 99.2 to 100% of the products on ngspice's matrices.)
// kill-if: note("logic_10k", "pairs_saving") < 1.5 and note("sram_10k", "pairs_saving") < 1.5
#include "../engine/run.hpp"
#include <algorithm>

namespace {

struct Partial : StaticLU {
    Vec last;
    Ints parent;
    std::vector<char> dirty;
    std::vector<std::pair<int, int>> spot;     // entry of A -> its row and column as steps
    double all = 0, redone = 0;
    const char* name() const override { return "static LU, only what changed"; }
    void analyse(const Rows& rows, Counts& count) override {
        StaticLU::analyse(rows, count);
        parent.assign(n, -1);
        for (int k = 0; k < n; k++) if (start[k + 1] > start[k]) parent[k] = index[start[k]];
        spot.clear();
        for (int r = 0; r < n; r++) for (int p = rows.start[r]; p < rows.start[r + 1]; p++) spot.push_back({place[r], place[rows.column[p]]});
    }
    bool factor(const Vec& values, Vec& factor, Counts& count) override {
        const Counts before = count;
        const bool good = StaticLU::factor(values, factor, count);
        dirty.assign(n, last.empty());
        if (!last.empty()) for (size_t e = 0; e < values.size(); e++) if (values[e] != last[e]) dirty[std::min(spot[e].first, spot[e].second)] = 1;
        long pairs = 0, entries = 0, changed = 0;
        for (int k = 0; k < n; k++) {
            if (!dirty[k]) continue;
            if (parent[k] >= 0) dirty[parent[k]] = 1;
            const long width = start[k + 1] - start[k];
            pairs += width * width;
            entries += 1 + 2 * width;
            changed++;
        }
        last = values;
        all += count.factor_pairs - before.factor_pairs;
        redone += pairs;
        count.bytes += 20. * (pairs - (count.factor_pairs - before.factor_pairs)) + 16. * (entries - (count.factor_entries - before.factor_entries));
        count.factor_pairs = before.factor_pairs + pairs;
        count.factor_entries = before.factor_entries + entries;
        count.factors = before.factors + (changed > 0);
        count.notes["pairs_saving"] = all / std::max(1., redone);
        count.notes["factors_skipped"] += changed == 0;
        count.notes["pivots_redone"] += changed;
        count.notes["pivots"] += n;
        return good;
    }
};

} // namespace

IDEA(partial, "ce-partial") { run.install_solver(idea, std::make_shared<Partial>()); }
