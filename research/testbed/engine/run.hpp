// The state of a run and the hooks an idea fills. Read this file and one idea before writing yours.
//
// The time loop (transient.cpp) iterates a window of lanes. A lane is one Newton solve: a time step, or one stage of
// it. ngspice's loop is the window of one. One round of the loop:
//
//   fill      steps join behind the window     next_clock, propose, formula, predict
//   parallel  every lane on its own            evaluate, assemble, solver->factor
//   sweep     lane after lane, exactly         solver->solve, accept, bound, judge
//   retire    accepted steps leave in front
//   regrid    what stays gets its new times    regrid
#pragma once
#include "circuit.hpp"
#include "counts.hpp"
#include "device.hpp"
#include "linear.hpp"
#include <cstdio>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

struct Run;

// ---- what a hook sees ----

struct Tolerances { double rel = 1e-3, volt = 1e-6, current = 1e-12, charge = 1e-14, truncation = 7; };

enum class Limit { cap, breakpoint, error, growth };   // what held a step's length

// The state of the step control after an accepted point (dctran.c); small, so that a window can hold a copy a lane.
struct Clock {
    double time = 0;
    double next_step = 0;       // what the last verdict asks for (CKTdelta)
    double saved_step = 0;      // the step that was cut to land on a breakpoint (CKTsaveDelta)
    int order = 1;
    int breakpoint = 0;         // the next one, an index into Run::breakpoints
    bool first = true;          // no point accepted yet
    Limit limit = Limit::cap;   // what set `next_step`
};

struct Step { double h = 0; int order = 1; int stages = 1; Limit limit = Limit::cap; };

// The integration formula of one lane. The current of any charge Q at the new time is
//   I = a Q + sum over j of  q[j] Q(j points back) + i[j] I(j points back),   j = 1 .. depth.
struct Formula {
    static const int depth = 4;
    double a = 0, q[depth + 1] = {}, i[depth + 1] = {};
};

// The bound on the step by truncation, for a step that ends in this lane, at orders 1 and 2.
struct Bound { double first = 1e300, second = 1e300; double at(int order) const { return order == 1 ? first : second; } };

// What one time point (or stage) leaves behind, and what the lanes of a window show each other.
struct Point {
    double time = 0, h = 0;     // h: the step that led here
    bool stage = false;         // inside a step: used by formulas, never published
    int order = 1, stages = 1;  // of the step that led here, for a second run on the same grid
    Bound bound;                // the truncation bound of the step that ended here
    Vec x;                      // node voltages, ground first
    Vec charge, current;        // per charge site (Circuit::sites), and their currents
    Vec Q, I;                   // charge and charge current summed into each node
    std::vector<DeviceState> device;
};

enum class Answer { iterate, accept, again };  // again: the same point, evaluated in full

struct Lane : Point {
    long id = 0;                // unique in a run
    Clock before;               // the step control this step was proposed from
    Step step;
    int stage_index = 0;
    Formula formula;
    int iterations = 0;         // linear systems formed at this time
    bool evaluated = false;     // a factor exists for the time the lane now has
    bool limited = false;       // some device's junction was limited: ngspice refuses to accept
    bool values_only = false;   // set before evaluating: this iterate keeps the partials and the factor
    bool full_next = false;     // set by Answer::again
    double worst = 0;           // the last update over ngspice's tolerance, worst node
    bool sources_settled = true; // the source currents pass ngspice's test too
    Vec static_current;         // resistive currents into each node, at x
    Vec shift;                  // charge at x less charge at the limited point, by node
    Vec G, C, A;                // conductance, capacitance (Circuit::pattern); A = G + aC over the unknowns
    Vec factor;
    Vec dx;                     // the update of the last sweep
    Vec source_current;
    long evaluated_devices = 0, value_devices = 0, tested_devices = 0;  // this round
    long pairs = 0, factored = 0, solved = 0, stamped = 0;              // this round
    long sweeps = 0, products = 0, product_entries = 0, vector_entries = 0, reductions = 0;  // of its solve, this round
    void clear_work() { evaluated_devices = value_devices = tested_devices = pairs = factored = solved = stamped = sweeps = products = product_entries = vector_entries = reductions = 0; }
};

// The points before a lane: past(1) is the one before it, a lane of the window or an accepted point.
struct Past { const Run& run; size_t lane; const Point& operator()(int back) const; };

// ---- hooks ----

[[noreturn]] void refuse(const std::string& why);      // ends the program: the runner reports it as a conflict

// A function of ngspice's that an idea may replace or wrap. Two ideas that replace the same one do not combine; any
// number may wrap it, in the order the ideas are named, whoever replaces what they wrap.
template <class F> struct Hook {
    std::function<F> call;
    void ngspice(std::function<F> f) { inside = std::move(f); compose(); }
    void replace(const std::string& idea, std::function<F> f) {
        if (!owner.empty()) refuse(idea + " and " + owner + " replace the same hook");
        owner = idea;
        inside = std::move(f);
        compose();
    }
    // `make` receives the function so far and returns the new one.
    void wrap(std::function<std::function<F>(std::function<F>)> make) { wrappers.push_back(std::move(make)); compose(); }
    template <class... A> auto operator()(A&&... a) const { return call(std::forward<A>(a)...); }
private:
    std::string owner;
    std::function<F> inside;
    std::vector<std::function<std::function<F>(std::function<F>)>> wrappers;
    void compose() { call = inside; for (auto& make : wrappers) call = make(call); }
};

struct Hooks {
    // Time: which step next, and was it good.
    Hook<Step(Run&, Clock&)> propose;                       // leaves the clock with the step proposed
    Hook<bool(Run&, Clock&, const Step&, const Bound&)> judge;  // true: accepted; either way the clock says what next
    Hook<void(Run&, Lane&, const Past&)> bound;             // fills Lane::bound
    Hook<void(Run&, Lane&, const Past&)> formula;           // fills Lane::formula from Lane::step and stage_index
    Hook<double(Run&, const Lane&, size_t source)> source;  // the value a source node takes in this lane
    // Newton.
    Hook<void(Run&, Lane&, const Past&)> predict;           // the first iterate of a step
    Hook<void(Run&, Lane&)> evaluate;                       // fills Lane::device from Lane::x; may set values_only
    Hook<void(Run&, Lane&)> assemble;                       // fills G, C, Q, static_current, shift, charge
    Hook<Answer(Run&, Lane&)> accept;                       // after the solve
    // Windows of steps.
    Hook<int(Run&)> window;                                 // how many lanes; ngspice: 1
    Hook<Clock(Run&)> next_clock;                           // for a step that joins behind Run::window
    Hook<void(Run&, size_t retired, bool rejected)> regrid; // for the lanes that stay
    // Solves the window's coupled linear systems in place of the solves in a row: fills each lane's dx over the unknowns.
    Hook<void(Run&, std::vector<Vec>& dx)> couple;
    // The operating point and the sweep.
    Hook<bool(Run&, Lane&)> start;                          // writes a start into Lane::x, true to use it instead of ngspice's
    Hook<void(Run&, Lane&, const std::deque<Vec>& earlier)> sweep_predict;
    // The way out: the whole time loop. It must count through the primitives below.
    Hook<void(Run&)> transient;
};

// ---- a run ----

struct Run {
    Circuit circuit;
    Tolerances tolerance;
    std::map<std::string, std::string> options;             // name=value from the command line
    Hooks hooks;
    std::shared_ptr<LinearSolver> solver;                   // an idea on the linear solver puts its own here
    std::string solver_owner;
    Counts count;

    // Transient.
    double end = 0, longest_step = 0, least_step = 0, breakpoint_gap = 0;
    Vec breakpoints;
    Clock clock;                                            // after the newest accepted point
    std::vector<Lane> window;
    struct Joined { Clock before; Step step; int stage_index = 0; } newest;  // the last lane that joined, for its next stage
    std::deque<Point> history;                              // newest first
    std::vector<Point> published;                           // time, h and x of every accepted point
    long lanes_made = 0;
    FILE* round_log = nullptr;
    int threads = 1;                                        // threads=<n>: of the evaluation alone; timed runs only
    bool clocked = false;                                   // clock=1: seconds spent evaluating, factoring, solving
    std::map<std::string, double> seconds;
    // Every `matrix_every`-th linear system, for the matrix bench (layouts.py).
    int matrix_every = 0;
    std::vector<std::pair<Vec, Vec>> matrices;
    void write_matrices(const std::string& path) const;

    // Operating point.
    double diagonal_gmin = 0, source_factor = 1, sweep_value = 0;
    bool cold = false;                                      // evaluate at ngspice's cold start, not at x
    bool hold_nodesets = false;

    // Primitives. They count; use them.
    double option(const std::string& name, double otherwise) const;
    double source_at(size_t source, double time) const;
    double next_known_corner(double now);                   // what ngspice's breakpoint table holds when it lands at `now`
    Vec asked;                                              // per source: the time from which it asks for its next corner
    // Evaluates the listed devices at `points` and makes each point the device's own. With Lane::values_only the
    // currents and charges only: the partials stay those of the last full evaluation.
    void evaluate_devices(Lane& lane, const Ints& devices, const std::vector<std::array<double, 4>>& points);
    // The point ngspice would evaluate device i at, from Lane::x and its previous point. Sets Lane::limited.
    bool device_point(Lane& lane, size_t i, std::array<double, 4>& point);
    void solve(Lane& lane, Vec& y);
    void multiply(const Vec& entries, const Vec& x, Vec& y); // y += entries x over Circuit::pattern
    void install_solver(const std::string& idea, std::shared_ptr<LinearSolver> s);
    void end_round(size_t retired);                          // logs the window's work as one round, for price.py
    void end_round_of(Lane& lane);                           // the same for work on one lane outside the time loop; clears it
    Lane make_lane();

    Rows unknown_rows;                                      // the solver's pattern
    Ints entry_of_slot;                                     // slot of Circuit::pattern -> entry of unknown_rows or -1
    void prepare();                                         // after the circuit and the ideas are in
};

void ngspice_hooks(Run& run);                               // baseline.cpp
void run_transient(Run& run, const Vec& start);             // transient.cpp
void whole_circuit_loop(Run& run);                          // Newton on the whole circuit from run.history and run.clock on
// ngspice's equations on the grid `run` has taken, every device evaluated, Newton to rounding: what `run` would have
// published had it lost nothing on the way. False if that grid is not made of ngspice's own formulas, or Newton fails.
bool converged_on_grid(const Run& run, const Vec& start, std::vector<Point>& points);  // converged.cpp
Point point_at(Run& run, const Vec& x);                     // the history before the first step
void parallel_phase(Run& run, Lane& lane);                  // evaluate, assemble, factor
Vec run_operating_point(Run& run);                          // operating_point.cpp
std::vector<Vec> run_sweep(Run& run);
bool nearly_equal(double a, double b);                      // dctran.c's AlmostEqualUlps

// ---- ideas ----

// An idea is one file in ideas/ with `IDEA(name) { ... }`, which receives `Run& run` and `const std::string& idea`.
struct IdeaEntry { std::string id; void (*install)(Run&, const std::string&); };
std::vector<IdeaEntry>& ideas();
struct RegisterIdea { RegisterIdea(const char* id, void (*install)(Run&, const std::string&)) { ideas().push_back({id, install}); } };
#define IDEA(tag, id) \
    static void install_##tag(Run& run, const std::string& idea); \
    static RegisterIdea register_##tag(id, install_##tag); \
    static void install_##tag([[maybe_unused]] Run& run, [[maybe_unused]] const std::string& idea)
