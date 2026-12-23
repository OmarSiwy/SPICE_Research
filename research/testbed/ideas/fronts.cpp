// idea: fronts
// name: Dense fronts in place of the list of products
// changes: nothing but the way the same factor is computed: supernodes and dense fronts on a given order
// class: tolerance (another order of rounding)
// bench: tran, op, matrix
// hooks: the linear solver
// term: factor_pairs
// kill: none: this is the exact solver that the ideas on thick matrices are measured against
// options: order=<file of the unknowns in the order of their elimination>; without it the testbed's minimum degree; noise=0 (volts), seed=1: every answer moved by
//          up to so much at random, to see how far a circuit magnifies what a solver leaves (campaign/matrix, long steps)
#include "../engine/run.hpp"
#include "../engine/fronts.hpp"
#include <random>

namespace {

struct FrontSolver : LinearSolver {
    std::string order_file;
    FrontPlan plan;
    Fronts<double> fronts;
    double noise = 0;
    std::mt19937_64 random;
    const char* name() const override { return "dense fronts"; }
    void analyse(const Rows& rows, Counts& count) override {
        plan.build(rows, order_for(rows, order_file));
        count.analyses++;
        count.notes["exact_pairs"] = plan.exact_pairs;
        count.notes["stored"] = plan.stored;
    }
    bool factor(const Vec& values, Vec&, Counts& count) override {
        count.factors++;
        count.factor_pairs += (long)plan.exact_pairs;
        count.factor_entries += plan.stored;
        return fronts.factor(plan, values.data());
    }
    void solve(const Vec&, const Vec&, Vec& y, Counts& count) override {
        fronts.solve<1>(y.data());
        count.solves++;
        count.solve_entries += plan.stored;
        if (noise > 0) { std::uniform_real_distribution<double> any(-noise, noise); for (double& v : y) v += any(random); }
    }
};

} // namespace

IDEA(fronts, "fronts") {
    auto solver = std::make_shared<FrontSolver>();
    if (run.options.count("order")) solver->order_file = run.options["order"];
    solver->noise = run.option("noise", 0);
    solver->random.seed((unsigned long)run.option("seed", 1));
    run.install_solver(idea, solver);
}
