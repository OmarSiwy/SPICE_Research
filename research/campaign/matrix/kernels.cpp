// What a front factor costs, by how far supernodes are merged; built twice, with fused products and without (Makefile).
//   kernels <matrices> [order file]     ms a factor (f64, unsymmetric), the least of seven, the variants in turn
#include "common.hpp"

int main(int argc, char** argv) {
    if (argc < 2) stop("kernels <matrices> [order]");
    const Sequence s = read_sequence(argv[1], 1);
    const Ints order = order_for(s.rows, argc > 2 ? argv[2] : "");
    struct Variant { const char* name; Relax relax; };
    const Variant variants[] = {{"fundamental", {1, -1, -1, -1}}, {"zeros to a tenth", {4, .1, .1, .05}}, {"default", {}}, {"generous", {16, .9, .3, .1}}};
    FrontPlan plan[4];
    Fronts<double> f[4];
    double least[4];
    for (int v = 0; v < 4; v++) { plan[v].build(s.rows, order, variants[v].relax); least[v] = 1e300; }
    for (int r = 0; r < 7; r++) for (int v = 0; v < 4; v++) { const double from = cpu(); if (!f[v].factor(plan[v], s.values[0].data())) stop("singular"); least[v] = std::min(least[v], cpu() - from); }
#ifdef FRONTS_NO_FUSED
    const char* fused = "false";
#else
    const char* fused = "true";
#endif
    for (int v = 0; v < 4; v++) std::printf("{\"file\": \"%s\", \"fused\": %s, \"merged\": \"%s\", \"exact_products\": %.4g, \"products\": %.4g, \"supernodes\": %d, \"factor_ms\": %.3f}\n", argv[1], fused, variants[v].name, plan[v].exact_pairs, plan[v].pairs, plan[v].count, 1e3 * least[v]);
}
