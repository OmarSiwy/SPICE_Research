// A direct solver for thick matrices: supernodes, dense fronts, pivots on the diagonal, any order given from outside.
// `StaticLU` lists every product and stops at 3e8 of them; an extracted layout has 1e9 to 1e10.
//
// `FrontPlan` is the symbolic part, shared by every matrix of one pattern. `Fronts<T, symmetric>` holds one factor, in f64
// or f32; a symmetric one stores L alone and does half the products. Solves take W right sides at once, side by side.
#pragma once
#include "linear.hpp"
#include <cstdint>

// The share of explicit zeros a merged supernode may hold, by its width: any to `always`, then to 16, to 64, more.
struct Relax { int always = 8; double small = 0.8, middle = 0.15, large = 0.05; };

struct FrontPlan {
    // `order[k]` is the unknown eliminated at step k; it is postordered here.
    void build(const Rows& rows, const Ints& order, const Relax& relax = {});

    int n = 0, count = 0;               // unknowns, supernodes
    Ints step_of, unknown_at;           // unknown -> step and back
    Ints first, width, border, parent;  // of a supernode: its first step, its pivots, the rows below them, its parent or -1
    std::vector<int64_t> rows_at;       // where its border rows begin in `rows`
    Ints rows;                          // steps, ascending
    Ints local;                         // for each border row, its place in the parent's front
    std::vector<int64_t> lower_at;      // where its (width + border) x width block begins
    // Entry p of the matrix goes to `front_of[p]` at column * order + row of that front.
    Ints front_of, entry_order;
    std::vector<int64_t> place_of;
    Ints entries_from;                  // of a supernode, into entry_order
    double pairs = 0, exact_pairs = 0;  // products with and without the merged zeros
    int64_t stored = 0, exact_stored = 0;   // entries of L + U
    int widest = 0, levels = 0;
    int64_t peak_stack = 0;
};

template <class T, bool symmetric = false> struct Fronts {
    const FrontPlan* plan = nullptr;
    std::vector<T> lower, upper;        // (width + border) x width by columns, L's unit diagonal not stored, reciprocal pivots on it;
                                        // U's border part as border x width by rows of U
    // `values` in the order of the pattern's entries. False when a pivot is zero or not finite.
    bool factor(const FrontPlan& p, const double* values);
    // y: n rows of W values, by unknown. In place.
    template <int W> void solve(double* y) const;
    template <int W> void solve_steps(T* y) const;     // the same, by step, in the factor's own precision
    size_t bytes() const { return (lower.size() + upper.size()) * sizeof(T); }
private:
    std::vector<T> front, stack;
};

// The order in `file` (32-bit unknowns), or minimum degree when there is none.
Ints order_for(const Rows& rows, const std::string& file);
// Approximate minimum degree (SuiteSparse's, from ngspice's own KLU).
Ints least_degree(const Rows& rows);

// C -= A B on dense blocks by columns; the only kernel with products in it. `lower_only`: C is square and only the part
// on and below its diagonal is wanted.
template <class T> void subtract_product(int m, int n, int k, const T* a, int lda, const T* b, int ldb, T* c, int ldc, bool lower_only);
// LU without exchanges of the first k columns and rows of an f x f block; the rest receives its update.
template <class T, bool symmetric> bool factor_front(T* f, int order, int k);
