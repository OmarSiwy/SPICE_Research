// The denominator: one matrix of a layout factored and solved as ngspice does it (its KLU: AMD, one pivoted factor, then
// scalar refactors) and as dense fronts on a nested dissection. One thread, CPU time, the least of a few repeats.
//
//   baseline <matrices> klu [repeats]
//   baseline <matrices> <order file> [repeats]
#include "common.hpp"
#include <memory>

static double worst(const Sequence& s, const Vec& x) {
    double most = 0;
    for (int r = 0; r < s.rows.n; r++) {
        double t = -s.right[0][r], size = std::fabs(t);
        for (int p = s.rows.start[r]; p < s.rows.start[r + 1]; p++) { const double v = s.values[0][p] * x[s.rows.column[p]]; t += v; size += std::fabs(v); }
        if (size > 0) most = std::max(most, std::fabs(t) / size);
    }
    return most;
}

template <class F> static double least(int repeats, F f) { double t = 1e300; for (int r = 0; r < repeats; r++) { const double from = cpu(); f(); t = std::min(t, cpu() - from); } return t; }

template <class T, bool symmetric> static void fronts(const char* name, const Sequence& s, const FrontPlan& plan, int repeats) {
    Fronts<T, symmetric> f;
    bool good = true;
    const double factor = least(repeats, [&] { good = f.factor(plan, s.values[0].data()); });
    Vec x, many(s.right[0].size() * 16);
    const double one = least(3 * repeats, [&] { x = s.right[0]; f.template solve<1>(x.data()); });
    auto spread = [&](int w) { for (int i = 0; i < s.rows.n; i++) for (int k = 0; k < w; k++) many[(size_t)i * w + k] = s.right[0][i]; };
    const double eight = least(2 * repeats, [&] { spread(8); f.template solve<8>(many.data()); });
    double apart = 0;
    for (int i = 0; i < s.rows.n; i++) for (int k = 0; k < 8; k++) apart = std::max(apart, std::fabs(many[(size_t)i * 8 + k] - x[i]) / (1e-30 + std::fabs(x[i])));
    const double sixteen = least(2 * repeats, [&] { spread(16); f.template solve<16>(many.data()); });
    std::printf(", \"%s\": {\"good\": %s, \"factor_ms\": %.2f, \"solve_1_ms\": %.3f, \"solve_8_ms\": %.3f, \"solve_16_ms\": %.3f, \"mbytes\": %.1f, \"residual\": %.2g, \"lanes_apart\": %.2g}", name,
                good ? "true" : "false", 1e3 * factor, 1e3 * one, 1e3 * eight, 1e3 * sixteen, f.bytes() / 1e6, worst(s, x), apart);
    std::fflush(stdout);
}

int main(int argc, char** argv) {
    if (argc < 3) stop("baseline <matrices> klu|<order file> [repeats]");
    const int repeats = argc > 3 ? std::atoi(argv[3]) : 3;
    const Sequence s = read_sequence(argv[1], 1);
    std::printf("{\"file\": \"%s\", \"n\": %d, \"entries\": %zu", argv[1], s.rows.n, s.rows.column.size());
    if (std::string(argv[2]) == "klu") {
        Klu klu;
        Counts count;
        Vec none, x;
        const double analyse = least(1, [&] { klu.analyse(s.rows, count); });
        const double first = least(1, [&] { klu.factor(s.values[0], none, count); });
        const long pairs = count.factor_pairs, stored = count.factor_entries;
        const double again = least(repeats, [&] { klu.factor(s.values[0], none, count); });
        const double solve = least(3 * repeats, [&] { x = s.right[0]; klu.solve(s.values[0], none, x, count); });
        std::printf(", \"klu\": {\"pairs\": %.4g, \"stored\": %.4g, \"analyse_ms\": %.1f, \"first_ms\": %.1f, \"refactor_ms\": %.2f, \"solve_ms\": %.3f, \"residual\": %.2g}", (double)pairs, (double)stored,
                    1e3 * analyse, 1e3 * first, 1e3 * again, 1e3 * solve, worst(s, x));
    } else {
        FrontPlan plan;
        const Ints order = read_order(argv[2], s.rows.n);
        const double analyse = least(1, [&] { plan.build(s.rows, order); });
        std::printf(", \"plan\": {\"exact_pairs\": %.4g, \"pairs\": %.4g, \"exact_stored\": %.4g, \"stored\": %.4g, \"supernodes\": %d, \"levels\": %d, \"widest\": %d, \"symbolic_ms\": %.1f, \"stack_mb\": %.1f}", plan.exact_pairs, plan.pairs,
                    (double)plan.exact_stored, (double)plan.stored, plan.count, plan.levels, plan.widest, 1e3 * analyse, plan.peak_stack * 8e-6);
        fronts<double, false>("f64", s, plan, repeats);
        fronts<float, false>("f32", s, plan, repeats);
        fronts<double, true>("f64_symmetric", s, plan, repeats);   // time only: these values are not symmetric
        fronts<float, true>("f32_symmetric", s, plan, repeats);
    }
    std::printf("}\n");
}
