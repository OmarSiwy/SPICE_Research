// One factor for many matrices: a held preconditioner and a Krylov method that repairs the difference.
//
// The method is GCR (GMRES in another form): every direction z = P^-1 r keeps A z and P z beside it, so that directions
// can be used again for the next matrix at the price of a sparse product and no solve. The error is measured in ngspice's own
// unit: a residual is divided by its row's diagonal and by the tolerance of its node.
#pragma once
#include "fronts.hpp"
#include "run.hpp"
#include "sparse_factor.hpp"
#include <memory>

extern bool stale_parts;       // read the clock around each part of a solve (factor_s, sweep_s ...); a timed program turns it off

struct StaleOptions {
    bool single = true;         // the held factor in f32
    // Where the linear solve stops. By default at rounding: when the next direction z = P^-1 r, which estimates the error of
    // the update node by node, is under `volts` everywhere; z is then added, so what is left is smaller by one more sweep.
    double volts = 1e-12;
    double share = 0;           // volts=0: the same test against this share of Newton's own (reltol |x| + vntol)
    bool relative = false;      // with share: against that share of the update too, where the update is over Newton's test. An
                                // iterate that Newton will refuse is solved loosely, the one it may accept is not
    double inner = 0.1;         // volts=0, share=0: the scaled residual's norm under this many tolerances ...
    double forcing = 1e-3;      // ... or under this share of what it was at the start
    int most = 40;              // directions a solve before it falls back on an exact factor of its own matrix
    double ratio = 20;          // what a factor costs, in solves: sets when to renew
    int recycle = 0;            // directions carried from solve to solve
    double same_a = 0;          // another factor when the formula's coefficient moved by more than this factor (0: never for that)
    int shelf = 1;              // factors held, each for its own coefficient
    bool symmetric = false;     // the held matrix is symmetric: L alone
    std::string order;
    double drop = 0;            // leave out of the held matrix each pair of entries under this share of its rows' diagonals
    bool lump = false;          // 1: what is left out goes onto its row's diagonal, as if the branch were cut; 0: as if its far end were held
    // With incomplete, for long steps: where 1% of the rows of A are further than this from the device-free matrix (their
    // difference summed, over its diagonal), hold a thinned L U of the whole matrix instead. It is chosen before the first
    // sweep, one for each factor of two of the coefficient, and renewed as any factor that tires. 0: always; under 0: never.
    double whole = -1;
    double whole_ratio = 25;    // what such a factor costs, in sweeps
    int renew = 0;                  // sweeps after which a solve makes a thinned factor of its own matrix; 0: never
    double inverted = 0;        // with incomplete: the sweeps become products with L^-1, entries under this left out
    // What the sweeps read of an exactly made factor, tried by counting before any kernel is written for it:
    double cut = 0;             // entries of L under this are zero
    int bits = 0;               // the others keep this many bits against the largest of their column in a block of 64 rows
    double incomplete = 0;      // an incomplete sparse factor in place of the fronts: entries of L under this are left out as it is made
    std::string trace;          // a file: one line a solve: the coefficient a, sweeps, how far A is from the held matrix by row (worst, 99%, 90%)
    std::string dump;           // a file: the held matrix and the exact one of solve `dump_at`, with its right side (matrix bench's format)
    int dump_at = 100;
    static StaleOptions from(const Run& run, StaleOptions defaults);
    static StaleOptions from(const Run& run) { return from(run, StaleOptions()); }
    // A factor that no device enters does not tire: one for each length of step, kept for good.
    static StaleOptions device_free();
};

struct StaleSolver : LinearSolver {
    StaleSolver(Run& run, StaleOptions options);
    ~StaleSolver() override;
    const char* name() const override { return "held factor and GCR"; }
    void analyse(const Rows& rows, Counts& count) override;
    bool factor(const Vec& values, Vec& factor, Counts& count) override;
    void solve(const Vec& values, const Vec& factor, Vec& y, Counts& count) override;
    double left_over(const Lane& lane, Counts& count) const override;
    double leaves() const override;
    int kind() const override { return options.incomplete > 0 ? 2 : options.single; }

    void squeeze(std::vector<float>& lower, Counts& count) const;
    void thin(const Vec& held);                 // chooses the entries that stay and orders them
    Ints entry_kept, row_diagonal, row_of;      // entry of the pattern -> entry of the thinned one or -1; row -> its diagonal entry
    Rows thinned;
    Ints order;
    FILE* traced = nullptr;
    long solutions = 0;
    FrontPlan whole;                            // of the whole pattern, for the fallback; made when it is first needed
    void fall_back(const Lane* lane, const Vec& values, Counts& count, int place);
    void sweep(int place, double* y) const;     // y = P^-1 y, one right side, by unknown

    // What the held factor is of; the matrix itself unless an idea says otherwise. `lane` may be null.
    virtual void held_values(const Lane* lane, const Vec& values, Vec& held) { (void)lane; held = values; }

    Run& run;
    StaleOptions options;
    Rows rows;
    FrontPlan plan;             // of the held matrix: all of the pattern, or what `drop` leaves of it
protected:
    struct State;
    std::unique_ptr<State> state;
    void renew(const Lane* lane, const Vec& values, Counts& count, int place);
    int choose_whole(const Lane* lane, const Vec& values, Counts& count, bool now = false);   // a place on the shelf of whole ones, or -1
    long left_of = -1;          // the lane whose system `left` belongs to: the residual, unscaled, and its rows' diagonals
    int left_place = 0;         // ... the held factor it was solved with,
    Vec left, last;             // ... and the direction added after it, whose product with the matrix nobody made
    int choose(const Lane* lane) const;         // the held factor nearest to a lane, or -1 when none is near enough
    const Lane* lane_of(const Vec& values) const;
    double volts(const Lane& lane, int unknown) const;     // ngspice's tolerance there
};
