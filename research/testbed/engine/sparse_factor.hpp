// A sparse L D L' in f32 for a symmetric matrix of branches (every entry off the diagonal is at most zero, every row sum
// at least zero). Such a matrix has an incomplete factor whatever is left out (Meijerink and van der Vorst, 1977).
#pragma once
#include "linear.hpp"

// A sparse L U in f32 of any matrix whose pivots stay on the diagonal, small entries left out: ILUT without a limit on the
// entries of a row (Saad, 1994).
struct SparseLU {
    int n = 0;
    Ints step_of;
    Ints lower_start, lower, upper_start, upper;        // by rows, strictly below and above the diagonal
    std::vector<float> lower_value, upper_value, inverse;
    double products = 0;
    // An entry of L is left out under `cut`, one of U under `cut` of its row's pivot: on a symmetric matrix the same ones.
    // False when a pivot is under 1e-3 of the row's largest entry (ngspice's own bound) or not finite.
    bool factor(const Rows& rows, const double* values, const Ints& order, double cut);
    void solve(double* y) const;
    size_t entries() const { return lower.size() + upper.size(); }
private:
    mutable std::vector<float> work;
};

struct SparseFactor {
    int n = 0;
    Ints step_of;                       // unknown -> step
    Ints start, row;                    // column j of L below the diagonal: row[start[j] .. start[j + 1]], ascending
    std::vector<float> value, inverse;  // L, and 1 / D
    double products = 0;                // of the last factorisation
    int levels() const;                 // the longest chain of columns that wait for each other in a sweep

    // Left-looking, by columns, on the order given: an entry of L under `cut` is left out as soon as its column is made.
    // `rows` is the pattern (symmetric, columns ascending), `values` its entries. False on a pivot that is not positive.
    bool factor(const Rows& rows, const double* values, const Ints& order, double cut);
    void solve(double* y) const;        // y = P^-1 y, by unknown
    // In place of the sweeps, products alone: Z = L^-1 by columns, entries under `cut` left out as they are made, so that
    // P^-1 = Z' D^-1 Z. No row waits for another. `solve` uses it once it is there.
    void invert(double cut);
    Ints inverse_start, inverse_row;
    std::vector<float> inverse_value;
private:
    mutable std::vector<float> work;
};
