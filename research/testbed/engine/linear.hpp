// The linear solver behind one interface, used by the transient, the operating point and the matrix bench alike.
#pragma once
#include "circuit.hpp"
#include <memory>

struct Counts;
struct Lane;

// A square matrix's pattern by rows, over the unknowns.
struct Rows {
    int n = 0;
    Ints start, column;
};

// An idea on ordering, factor or solve derives from this. `values` are the entries of `Rows`, in its order.
// One solver serves many lanes: what belongs to one matrix goes into `factor`, the caller's memory.
struct LinearSolver {
    virtual ~LinearSolver() = default;
    virtual const char* name() const = 0;
    virtual void analyse(const Rows& rows, Counts& count) = 0;
    // Returns false when the matrix is singular to it.
    virtual bool factor(const Vec& values, Vec& factor, Counts& count) = 0;
    // The next matrix has little in common with the last: choose pivots afresh (ngspice's NISHOULDREORDER).
    virtual void choose_pivots() {}
    // `y` holds the right side and receives the solution.
    virtual void solve(const Vec& values, const Vec& factor, Vec& y, Counts& count) = 0;
    // What the lane's last solve left of its system, as a share of what this solver would leave alone, at the lane's
    // present voltages. Over 1: it would work on. A direct solver leaves nothing.
    virtual double left_over(const Lane&, Counts&) const { return 0; }
    // The size of that share itself: the largest update, in ngspice's tolerances, that this solver may leave undone.
    virtual double leaves() const { return 0; }
    // What price.py must know: 0 a factor in f64, 1 dense fronts in f32, 2 a sparse L in f32.
    virtual int kind() const { return 0; }
};

// The testbed's own LU: minimum degree on A + A', pivots on the diagonal, a mirrored pattern, one list of targets.
struct StaticLU : LinearSolver {
    const char* name() const override { return "static LU, minimum degree"; }
    void analyse(const Rows& rows, Counts& count) override;
    bool factor(const Vec& values, Vec& factor, Counts& count) override;
    void solve(const Vec& values, const Vec& factor, Vec& y, Counts& count) override;

    // The order to eliminate in; an idea on ordering overrides only this.
    virtual Ints order(const std::vector<Ints>& neighbours) const;

    int n = 0, levels = 0;
    Ints place;                // unknown -> step
    Ints start, index;         // step k's row of U (and column of L): index[start[k] .. start[k+1]]
    Ints targets;              // for each product l * u of the factor, the entry it is taken from
    Ints entry_of;             // entry of A -> entry of the factor: [0,n) pivots, then U, then L
    size_t entries() const { return n + 2 * index.size(); }
private:
    Vec work;
};

// The reference of the matrix bench: KLU as ngspice calls it (first a pivoted factor, then refactors on its pivots).
struct Klu : LinearSolver {
    Klu();
    ~Klu() override;
    const char* name() const override { return "KLU"; }
    void analyse(const Rows& rows, Counts& count) override;
    void choose_pivots() override;
    bool factor(const Vec& values, Vec& factor, Counts& count) override;
    void solve(const Vec& values, const Vec& factor, Vec& y, Counts& count) override;
private:
    struct State;
    std::unique_ptr<State> state;
};
