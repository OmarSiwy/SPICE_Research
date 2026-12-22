// What a run did, by term of the cost equation (docs/research/01-cost-model.md). The primitives of `run.hpp` and the
// solvers count; an idea that brings its own arithmetic must add to the same fields, or its saving is not real.
#pragma once
#include <cstdint>
#include <map>
#include <string>
#include <vector>

struct Counts {
    // time
    long steps = 0, rejected = 0, not_converged = 0;
    long capped = 0, at_breakpoint = 0, by_error = 0, by_growth = 0;  // accepted steps, by what held their length
    long rounds = 0;            // Newton rounds that must follow one another
    long iterations = 0;        // linear systems formed: one a lane and round
    // evaluation
    long evaluations = 0;       // currents, charges and their partials
    long value_evaluations = 0; // currents and charges only
    long tests = 0;             // devices asked whether they moved
    long limited = 0;           // evaluations at a limited point
    long step_charges = 0;      // charges bounded for the next step
    // linear
    long assembled = 0;         // values added into the matrix or the right side
    long factors = 0, factor_pairs = 0, factor_entries = 0;
    long solves = 0, solve_entries = 0;
    long products = 0, product_entries = 0;  // sparse matrix times vector: carries, Krylov
    long vector_entries = 0;    // dot products and updates of a Krylov method
    long reductions = 0;        // sums every core must wait for: a norm, or any number of dot products at once
    long analyses = 0;
    double bytes = 0;           // read and written by the primitives above

    std::map<std::string, double> notes;  // an idea's own numbers; printed, never compared

    template <class F> void each(F f) const {
        f("steps", steps); f("rejected", rejected); f("not_converged", not_converged);
        f("capped", capped); f("at_breakpoint", at_breakpoint); f("by_error", by_error); f("by_growth", by_growth);
        f("rounds", rounds); f("iterations", iterations);
        f("evaluations", evaluations); f("value_evaluations", value_evaluations); f("tests", tests); f("limited", limited);
        f("step_charges", step_charges); f("assembled", assembled);
        f("factors", factors); f("factor_pairs", factor_pairs); f("factor_entries", factor_entries);
        f("solves", solves); f("solve_entries", solve_entries);
        f("products", products); f("product_entries", product_entries); f("vector_entries", vector_entries); f("reductions", reductions);
        f("analyses", analyses); f("bytes", bytes);
    }
};
