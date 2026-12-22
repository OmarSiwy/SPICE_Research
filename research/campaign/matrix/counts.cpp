// Counts on orderings and structure; no times.
//   counts orders <matrices> [order file]     products of a factor under ten random numberings given to AMD, against the file's
//   counts blocks <matrices>                  KLU with and without its block triangular form, on the entries that are not zero
//   counts widths <matrices> <order file>     where the products lie, by the pivots of a front and by its order
#include "common.hpp"
#include "klu.h"
#include <numeric>
#include <random>

int main(int argc, char** argv) {
    if (argc < 3) stop("counts orders|blocks|widths <matrices> [order]");
    const std::string what = argv[1];
    const Sequence s = read_sequence(argv[2], what == "blocks" ? 1 << 30 : 1);
    const Rows& a = s.rows;
    if (what == "orders") {
        Vec pairs;
        for (int seed = 0; seed < 10; seed++) {
            Ints name(a.n);
            std::iota(name.begin(), name.end(), 0);
            if (seed) std::shuffle(name.begin(), name.end(), std::mt19937(seed));
            Ints back(a.n);
            for (int i = 0; i < a.n; i++) back[name[i]] = i;
            Rows b; b.n = a.n; b.start.push_back(0);
            for (int k = 0; k < a.n; k++) { const int r = back[k]; Ints row; for (int p = a.start[r]; p < a.start[r + 1]; p++) row.push_back(name[a.column[p]]); std::sort(row.begin(), row.end()); b.column.insert(b.column.end(), row.begin(), row.end()); b.start.push_back(b.column.size()); }
            FrontPlan plan;
            plan.build(b, least_degree(b));
            pairs.push_back(plan.exact_pairs);
        }
        const double two = std::min(pairs[0], pairs[1]), ten = *std::min_element(pairs.begin(), pairs.end()), worst = *std::max_element(pairs.begin(), pairs.end());
        std::printf("%s: AMD natural %.4g, best of two %.4g, best of ten %.4g (%.3f of best of two), worst %.4g", argv[2], pairs[0], two, ten, ten / two, worst);
        if (argc > 3) { FrontPlan plan; plan.build(a, order_for(a, argv[3])); std::printf(", nested dissection %.4g", plan.exact_pairs); }
        std::printf("\n");
    } else if (what == "blocks") {
        const Vec& v = s.values.back();
        for (int btf = 1; btf >= 0; btf--) {
            Ints start(a.n + 1, 0), row; Vec x;
            std::vector<std::vector<std::pair<int, double>>> column(a.n);
            for (int r = 0; r < a.n; r++) for (int p = a.start[r]; p < a.start[r + 1]; p++) if (v[p] != 0) column[a.column[p]].push_back({r, v[p]});
            for (int c = 0; c < a.n; c++) { for (auto& [r, value] : column[c]) { row.push_back(r); x.push_back(value); } start[c + 1] = row.size(); }
            klu_common common; klu_defaults(&common); common.btf = btf;
            klu_symbolic* symbolic = klu_analyze(a.n, start.data(), row.data(), &common);
            klu_numeric* numeric = symbolic ? klu_factor(start.data(), row.data(), x.data(), symbolic, &common) : nullptr;
            if (!numeric) { std::printf("%s btf %d: singular\n", argv[2], btf); continue; }
            klu_flops(symbolic, numeric, &common);
            std::printf("%s btf %d: %d unknowns, %zu entries not zero of %zu, blocks %d, largest %d, products %.4g, stored %d\n", argv[2], btf, a.n, row.size(), a.column.size(), symbolic->nblocks, symbolic->maxblock, common.flops / 2, numeric->lnz + numeric->unz + numeric->nzoff);
        }
    } else {
        FrontPlan plan;
        Relax none; none.always = 1; none.small = none.middle = none.large = -1;
        plan.build(a, order_for(a, argc > 3 ? argv[3] : ""), none);
        double by_width[8] = {}, by_order[8] = {};
        for (int k = 0; k < plan.count; k++) {
            double p = 0; const int f = plan.width[k] + plan.border[k];
            for (int j = 0; j < plan.width[k]; j++) p += double(f - 1 - j) * (f - 1 - j);
            by_width[std::min(7, (int)std::log2(plan.width[k]))] += p; by_order[std::min(7, (int)(std::log2(f + 1) / 1.5))] += p;
        }
        std::printf("%s: %d fundamental supernodes; share of products by pivots 1 / 2-3 / 4-7 / 8-15 / 16-31 / 32-63 / 64-127 / 128+:", argv[2], plan.count);
        for (double v : by_width) std::printf(" %.3f", v / plan.pairs);
        std::printf("\n");
    }
}
