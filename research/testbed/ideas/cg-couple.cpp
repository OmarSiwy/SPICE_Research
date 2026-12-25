// idea: cg-couple
// name: The window's coupling in time solved by a Krylov method, preconditioned by a matrix that is constant in time
// changes: the exact all-at-once Newton system of r5w-W is solved by GMRES in place of the solves in a row. What is held
//          constant over the window: by=free (wires, mean capacitances, `mean` times the mean channel conductance of each
//          card), by=window (every device's own mean over the window: the best any constant matrix could know), by=lane
//          (each step's own matrix, no coupling in time), by=pencil (free, made symmetric and once for the whole run: one
//          sparse symmetric factor for each length of step), by=net (pencil without the capacitors between
//          channel-connected blocks: factors, inverses and eigenbases fall into small blocks)
//          by=block: each step's own matrix inside the channel-connected blocks and nothing between them; coupled in time.
//          Not constant at all, and as shallow: a block's chain of steps is short work for one thread of a card
//          In net and block a wire net of over `rail` unknowns (a supply mesh) is a block of its own: channels do not join it
//          to the cells it feeds, which would make one block of the whole chip.
//          flow=L (with block): the couplings that run forward in signal order stay inside groups of L levels of blocks, so
//          one application is L solves of blocks deep in place of one
//          mesh=1: the supply meshes take one matrix for the whole run (wires, mean taps, capacitors at the first window's
//          last step length) and no memory in time: one dense inverse, one product for all steps at once
//          chain=M: only blocks of at most M unknowns are coupled in time; in larger ones each step stands alone in the
//          preconditioner and the Krylov product carries the rest: no chain of dense products, all steps at once
//          With by=pencil, the whole held matrix and what breaks its chain through time:
//          segment=s: coupled in time only inside stretches of s steps, one behind the other
//          alpha=x: ParaDiag for unequal steps: the first step reads the last with weight x, and the eigenvectors of that
//          matrix in time leave one complex shift G + s C a step, all independent. near=r: a shift held already serves
//          when it is within r of the one wanted, so that few are made a run
//          thin=t: every held matrix is applied as a thinned factorised inverse (held_in_time.hpp), chain or not
// class: exact, at a stop that leaves Newton's rounds as they are
// bench: tran
// hooks: couple
// term: rounds
//          patch=x (0: off; with by=pencil): behind each step's held solve an exact solve of the few rows on which the step's own
//          matrix has left the held one by over x of its diagonal, in dense clusters of at most patch_most=64 rows (the
//          choice of r7c-rate, round 7 c), before the next step of the stretch reads it. own=1: every row, by its own diagonal
//          alone: no choice, no cluster, and fewer applications (research/campaign/card/core/README.md)
// options: by, own=0, ask=, inverse= (files; with by=pencil and thin), mean=1, rail=128, flow=0, mesh=0, chain=0 (all), segment=0 (all), alpha=0 (off), near=0, thin=0, by_energy=0, single=0, cut_feeds=0, stop=1e-3 (share of the first residual, each row over its diagonal and ngspice's tolerance of its
//          node; never satisfied from the start), floor=0 (or: under this many tolerances, whatever the share), most=400, width of r5w-W
// kill: a constant-in-time preconditioner (free or window) is dead when, at every width from 16 to 128 on logic_1k, the
//       dependent rounds (evaluations of the window plus applications of the preconditioner) are over half of the least a
//       window of one needs with the same preconditioner; Newton's rounds within 5% of the exact sweep's
//       pencil and net (written before their first run): dead when, at stop=1e-1 on logic_1k, their least number of rounds
//       plus applications over widths 8 to 64 is over 1.5 times that of by=free (801), so over 1,200
//       block (written before its first run): dead when, at stop=1e-1, width 32 on logic_1k, rounds plus applications are
//       over 0.8 of net's 889, so over 711
//          FAILED: 720 against 711. The line compared at the loosest stop, where Newton itself pays (199 rounds against
//          162); at stop=1e-3 it is 1,020 against net's 1,727. New line, before the 10,000-transistor runs: block is dead when at
//          width 32 and stop=1e-3 its rounds plus applications are over 0.8 of net's on logic_10k or tran_chain_10k
//       with a supply mesh cut out (written before its first run): dead for layouts when digital_pll or caravel_clocking at
//       width 32 and stop=1e-3 needs over 25 applications a round, or an added error over its limit
//       flow (written before its first run): dead when for no L from 2 to 8 rounds + L x applications falls under
//       rounds + applications of flow=0 on logic_1k at width 32, stop=1e-3 (943)
//       mesh=1 (written before its first run): dead when rounds plus applications at width 32, stop=1e-3 are over 1.2 times
//       those without it on digital_pll or caravel_clocking, for block and for net each
//       chain=2 (written before its first run): leaving time to the Krylov product in blocks of over two unknowns is dead
//       for a circuit when its rounds plus applications at width 32, stop=1e-3 are over 2.5 times those of chain=all. (A
//       chain of 32 dense products is guessed at 60 to 160 us an application, beside 40 for the rest.) If it is dead on
//       both digital_pll and caravel_clocking, the card must walk the chain or find another way in layouts
//       layouts, second sitting (written before the first runs; waits = rounds + applications, W = 32, stop=1e-3, against
//       445 on digital_pll and 472 on caravel_clocking with the chain):
//         alpha: dead when with at most 64 shifts made a run its waits are over 1.5 times those on either
//         segment: dead when no s from 2 to 8 gives s x applications under 32 x those of the chain and waits under 2 times
//         thin: dead when no t keeps waits under 1.25 times with at most 100,000 entries read an application of one step
//           (failed on caravel_clocking with by_energy=1, the only cut there was: 400 waits need 442,000 entries, 111,000
//           entries give 1,945. The plain cut, single precision, widths 8 to 32 and stretches of 1 to 4 steps, written before
//           they ran, are judged by the price alone)
//         the winner, priced on an H100 from its bytes, launches and set-up, supply mesh inside: dead when digital_pll's
//         loop is not under 65 ms (50 times ngspice's 3.3 s on one thread with KLU)
//       frozen after digital_pll and caravel_clocking, before any run on another layout: pencil, W=12, segment=2, thin=3e-2,
//         single=1, near=0.05. On gpio_control_block it fails when its waits are over 1.5 times those of the exact matrix
//         with the whole chain at the same width, or its class is not `no worse`
//       all of them: an added error over its limit on any case of gain and attack
// kill-if: note("logic_1k", "applications") + note("logic_1k", "rounds_in_all") > 2000
// record: ParaDiag's averaged Jacobian: 2 to 3 passes when linear, 319 to 540 once a transistor cuts off (round 1, A8, toy)
#include "held_in_time.hpp"
#include <algorithm>
#include <cmath>
#include <memory>

namespace {

double dot(const Vec& a, const Vec& b) { double t = 0; for (size_t i = 0; i < a.size(); i++) t += a[i] * b[i]; return t; }

// y += entries x over the unknowns' rows and columns.
void multiply(const Rows& rows, const Vec& entries, const double* x, double* y) {
    for (int r = 0; r < rows.n; r++) { double t = 0; for (int p = rows.start[r]; p < rows.start[r + 1]; p++) t += entries[p] * x[rows.column[p]]; y[r] += t; }
}

struct Coupled {
    Run& run;
    const Rows& rows;
    const int n, width;
    std::vector<Vec> G, C;                          // each lane's, over the unknowns
    std::vector<Vec> G0, C0, factor;                // the preconditioner's
    std::shared_ptr<StaticLU> small;                // its own solver, over the blocks' entries only
    std::vector<const Vec*> held;                   // that solver's factor for each lane
    int segment = 1 << 30;                          // steps coupled in a row
    std::vector<const Shifted*> shifted;            // in place of `held`: by lane, or by eigenvalue in time
    std::shared_ptr<InTime> in_time_diagonal;
    bool in_time;                                   // does the preconditioner couple the lanes?

    struct Patch { Ints row, start; std::vector<Vec> inverse; };
    std::vector<Patch> patch;                       // by lane, empty: none
    void patched(int k, const Vec& right, Vec& z) const {
        const Patch& p = patch[k];
        const double a = run.window[k].formula.a;
        Vec r(p.row.size());
        for (size_t i = 0; i < p.row.size(); i++) { double t = right[p.row[i]]; for (int q = rows.start[p.row[i]]; q < rows.start[p.row[i] + 1]; q++) t -= (G[k][q] + a * C[k][q]) * z[rows.column[q]]; r[i] = t; }
        for (size_t c = 0; c + 1 < p.start.size(); c++) {
            const int m = p.start[c + 1] - p.start[c];
            for (int i = 0; i < m; i++) { double t = 0; for (int j = 0; j < m; j++) t += p.inverse[c][i * m + j] * r[p.start[c] + j]; z[p.row[p.start[c] + i]] += t; }
        }
    }
    void choose_patches(double far, size_t most) {
        patch.resize(width);
        auto& notes = run.count.notes;
        const bool own = run.option("own", 0) > 0;
        Vec A(rows.column.size());
        Ints diagonal(n), at(n);
        for (int i = 0; i < n; i++) for (int q = rows.start[i]; q < rows.start[i + 1]; q++) if (rows.column[q] == i) diagonal[i] = q;
        for (int k = 0; k < width; k++) {
            const double a = run.window[k].formula.a;
            Patch& p = patch[k];
            std::vector<char> in(n, 0), seen(n, 0);
            for (size_t q = 0; q < A.size(); q++) A[q] = G[k][q] + a * C[k][q];
            if (own) std::fill(in.begin(), in.end(), 1); else for (int i = 0; i < n; i++) { double off = 0; for (int q = rows.start[i]; q < rows.start[i + 1]; q++) off += std::fabs(A[q] - G0[k][q] - a * C0[k][q]); in[i] = off > far * std::fabs(G0[k][diagonal[i]] + a * C0[k][diagonal[i]]); }
            p.start.assign(1, 0);
            for (int s = 0; s < n; s++) {
                if (!in[s] || seen[s]) continue;
                const size_t from = p.row.size();
                p.row.push_back(s); seen[s] = 1;
                if (!own) for (size_t w = from; w < p.row.size(); w++) for (int i = p.row[w], q = rows.start[i]; q < rows.start[i + 1] && p.row.size() - from < most; q++) {
                    const int j = rows.column[q];
                    if (j != i && in[j] && !seen[j] && std::fabs(A[q]) > .05 * std::min(std::fabs(A[diagonal[i]]), std::fabs(A[diagonal[j]]))) { seen[j] = 1; p.row.push_back(j); }
                }
                const int m = p.row.size() - from;
                for (int i = 0; i < m; i++) at[p.row[from + i]] = i + 1;
                Vec M(m * m, 0), I(m * m, 0);
                for (int i = 0; i < m; i++) { I[i * m + i] = 1; for (int q = rows.start[p.row[from + i]]; q < rows.start[p.row[from + i] + 1]; q++) { if (at[rows.column[q]]) M[i * m + at[rows.column[q]] - 1] = A[q]; notes["patch_entries"]++; } }
                for (int i = 0; i < m; i++) at[p.row[from + i]] = 0;
                for (int c = 0; c < m; c++) {               // Gauss and Jordan, rows exchanged
                    int best = c;
                    for (int i = c + 1; i < m; i++) if (std::fabs(M[i * m + c]) > std::fabs(M[best * m + c])) best = i;
                    if (!(std::fabs(M[best * m + c]) > 0)) refuse("a patch is singular");
                    if (best != c) for (int j = 0; j < m; j++) { std::swap(M[c * m + j], M[best * m + j]); std::swap(I[c * m + j], I[best * m + j]); }
                    const double d = 1 / M[c * m + c];
                    for (int j = 0; j < m; j++) { M[c * m + j] *= d; I[c * m + j] *= d; }
                    for (int i = 0; i < m; i++) if (const double f = M[i * m + c]; i != c && f != 0) for (int j = 0; j < m; j++) { M[i * m + j] -= f * M[c * m + j]; I[i * m + j] -= f * I[c * m + j]; }
                }
                p.inverse.push_back(std::move(I));
                p.start.push_back(p.row.size());
                notes["patch_squares"] += m * m; notes["patch_cubes"] += (double)m * m * m; notes["patch_clusters"]++; notes["patch_largest"] = std::max(notes["patch_largest"], (double)m);
            }
            notes["patch_rows"] += p.row.size();
            notes["patch_lanes"]++;
        }
    }

    explicit Coupled(Run& r) : run(r), rows(r.unknown_rows), n(rows.n), width(r.window.size()), in_time(true) {}

    Vec unknown(const Vec& slots) const {
        Vec e(rows.column.size());
        for (size_t s = 0; s < slots.size(); s++) if (run.entry_of_slot[s] >= 0) e[run.entry_of_slot[s]] = slots[s];
        return e;
    }
    // The charge and current every lane hands on, and what the lanes before put into lane k's rows.
    struct Memory { std::vector<Vec> charge, current; };
    void earlier(const Memory& m, int k, Vec& into, int first = 0) const {
        const Formula& f = run.window[k].formula;
        for (int j = 1; j <= Formula::depth && j <= k - first; j++) {
            if (f.q[j] == 0 && f.i[j] == 0) continue;
            for (int u = 0; u < n; u++) into[u] += f.q[j] * m.charge[k - j][u] + f.i[j] * m.current[k - j][u];
        }
    }
    void remember(Memory& m, int k, const Vec& C, const double* x, const Vec& before) const {
        m.charge[k].assign(n, 0);
        multiply(rows, C, x, m.charge[k].data());
        m.current[k] = before;
        for (int u = 0; u < n; u++) m.current[k][u] += run.window[k].formula.a * m.charge[k][u];
    }
    // y = A x for the whole window.
    void apply(const Vec& x, Vec& y) const {
        y.assign(x.size(), 0);
        Memory m{std::vector<Vec>(width), std::vector<Vec>(width)};
        Vec before(n);
        for (int k = 0; k < width; k++) {
            std::fill(before.begin(), before.end(), 0);
            earlier(m, k, before);
            remember(m, k, C[k], &x[(size_t)k * n], before);
            double* out = &y[(size_t)k * n];
            multiply(rows, G[k], &x[(size_t)k * n], out);
            for (int u = 0; u < n; u++) out[u] += m.current[k][u];
        }
        run.count.products += width;
        run.count.product_entries += 2 * width * (long)rows.column.size();
    }
    // x = P^-1 y; counted once, however it is done: constant in time, it has no chain of its own.
    void precondition(const Vec& y, Vec& x) const {
        x.resize(y.size());
        if (in_time_diagonal) {
            const Small &X = in_time_diagonal->X, &back = in_time_diagonal->back;
            std::vector<Complexes> z(width, Complexes(n));
            for (int j = 0; j < width; j++) for (int k = 0; k < width; k++) { const Complex f = back(j, k); const double* from = &y[(size_t)k * n]; for (int u = 0; u < n; u++) z[j][u] += f * from[u]; }
            for (int j = 0; j < width; j++) shifted[j]->solve(*small, z[j]);
            std::fill(x.begin(), x.end(), 0);
            for (int k = 0; k < width; k++) for (int j = 0; j < width; j++) { const Complex f = X(k, j); double* to = &x[(size_t)k * n]; for (int u = 0; u < n; u++) to[u] += (f * z[j][u]).real(); }
            return;
        }
        Memory m{std::vector<Vec>(width), std::vector<Vec>(width)};
        Vec before(n), right(n);
        for (int k = 0; k < width; k++) {
            std::fill(before.begin(), before.end(), 0);
            if (in_time) earlier(m, k, before, k - k % segment);
            for (int u = 0; u < n; u++) right[u] = y[(size_t)k * n + u] - before[u];
            if (!shifted.empty()) {
                static Complexes c;
                c.assign(right.begin(), right.end());
                shifted[k]->solve(*small, c);
                for (int u = 0; u < n; u++) right[u] = c[u].real();
            } else if (small) small->solve(run.window[k].A, *held[k], right, run.count);
            else run.solver->solve(run.window[k].A, factor[k], right, run.count);
            if (!patch.empty()) {
                Vec whole(n);
                for (int u = 0; u < n; u++) whole[u] = y[(size_t)k * n + u] - before[u];
                patched(k, whole, right);
            }
            std::copy(right.begin(), right.end(), x.begin() + (size_t)k * n);
            if (in_time) remember(m, k, C0[k], right.data(), before);
        }
    }
    // The right side: the residuals, with the updates of the source nodes and the shifts of the lanes before.
    Vec right_side() const {
        const Circuit& c = run.circuit;
        std::vector<Vec> charge(width), current(width);
        Vec b((size_t)width * n);
        for (int k = 0; k < width; k++) {
            Lane& lane = run.window[k];
            const Past past{run, (size_t)k};
            Vec dx(c.nodes), carried(c.nodes), residual(c.nodes);
            for (size_t s = 0; s < c.sources.size(); s++) dx[c.sources[s].node] = run.source_at(s, lane.time) - lane.x[c.sources[s].node];
            for (int v = 0; v < c.nodes; v++) lane.I[v] = lane.formula.a * lane.Q[v];     // the lanes behind read it
            for (int j = 1; j <= Formula::depth; j++) {
                const double q = lane.formula.q[j], i = lane.formula.i[j];
                if (q == 0 && i == 0) continue;
                const Point& p = past(j);
                for (int v = 0; v < c.nodes; v++) lane.I[v] += q * p.Q[v] + i * p.I[v];
                if (j <= k) for (int v = 0; v < c.nodes; v++) carried[v] += q * charge[k - j][v] + i * current[k - j][v];
            }
            for (int v = 0; v < c.nodes; v++) residual[v] = lane.static_current[v] + lane.I[v];
            charge[k] = lane.shift;
            run.multiply(lane.C, dx, charge[k]);
            current[k] = carried;
            for (int v = 0; v < c.nodes; v++) current[k][v] += lane.formula.a * charge[k][v];
            run.multiply(lane.G, dx, residual);
            for (int u = 0; u < n; u++) b[(size_t)k * n + u] = -(residual[c.node_of[u]] + current[k][c.node_of[u]]);
        }
        return b;
    }
};

// A symmetric pencil of the wires, the devices' own capacitances as branches and a mean channel conductance, made once.
struct Pencil {
    Vec G, C;
    int blocks = 0, largest = 0;
    Rows thin;                                      // the entries inside blocks
    std::vector<char> rail;                         // by unknown: part of a supply mesh
    Ints size_of;                                   // by unknown: of its block
    double mesh_a = 0;                              // the one step length of the mesh's matrix
    Ints kept;                                      // entry of the pattern -> entry of `thin` or -1
    std::shared_ptr<StaticLU> solver;
    std::vector<std::unique_ptr<Shifted>> shifts;   // every one made, for the whole run
    std::vector<std::pair<double, Vec>> of_step;    // a factor for each coefficient met
    double wanted = 0;                              // how many would have been made had each window made its own
};

void make_pencil(Run& run, const Rows& rows, double mean, bool nets, Pencil& p) {
    const Circuit& c = run.circuit;
    p.G.assign(rows.column.size(), 0);
    p.C = p.G;
    auto branch = [&](Vec& M, int aa, int ab, int ba, int bb, double v) {
        for (auto [slot, value] : {std::pair<int, double>{aa, v}, {ab, -v}, {ba, -v}, {bb, v}}) if (run.entry_of_slot[slot] >= 0) M[run.entry_of_slot[slot]] += value;
    };
    for (size_t i = 0; i < c.resistors.size(); i++) { const auto& t = c.resistor_slots[i]; branch(p.G, t[0], t[1], t[2], t[3], 1 / c.resistors[i].value); }
    for (size_t i = 0; i < c.capacitors.size(); i++) { const auto& t = c.capacitor_slots[i]; branch(p.C, t[0], t[1], t[2], t[3], c.capacitors[i].value); }
    const Lane& lane = run.window[0];
    Vec sum(c.cards.size()), met(c.cards.size());
    for (size_t i = 0; i < c.devices.size(); i++) { sum[c.devices[i].card] += std::fabs(lane.device[i].model.g[0]); met[c.devices[i].card]++; }
    for (size_t i = 0; i < c.devices.size(); i++) {
        const auto& t = c.device_slots[i];
        const auto& m = lane.device[i].model;
        for (int a = 0; a < 4; a++) for (int b = a + 1; b < 4; b++)
            branch(p.C, t[4 * a + a], t[4 * a + b], t[4 * b + a], t[4 * b + b], std::max(0., -(m.c[4 * a + b] + m.c[4 * b + a]) / 2));
        branch(p.G, t[0], t[2], t[8], t[10], mean * sum[c.devices[i].card] / met[c.devices[i].card] + 1e-9);
    }
    Ints parent(rows.n);
    for (int i = 0; i < rows.n; i++) parent[i] = i;
    auto find = [&](int i) { while (parent[i] != i) i = parent[i] = parent[parent[i]]; return i; };
    std::vector<char> rail(rows.n, 0);
    if (nets) {
        for (const auto& w : c.resistors) { const int a = c.unknown_of[w.a], b = c.unknown_of[w.b]; if (a >= 0 && b >= 0) parent[find(a)] = find(b); }
        Ints wide(rows.n);
        for (int i = 0; i < rows.n; i++) wide[find(i)]++;
        for (int i = 0; i < rows.n; i++) rail[i] = wide[find(i)] > run.option("rail", 128);
        run.count.notes["rail_unknowns"] = std::count(rail.begin(), rail.end(), 1);
    }
    for (int r = 0; r < rows.n; r++) for (int q = rows.start[r]; q < rows.start[r + 1]; q++) {
        const int other = rows.column[q];
        if (other == r || !(p.G[q] != 0 || (!nets && p.C[q] != 0))) continue;
        if (!rail[r] && !rail[other]) parent[find(r)] = find(other);
    }
    // Signal order: blocks by the gates they read, loops cut where a walk from the inputs closes them.
    const int group = run.option("flow", 0);
    Ints level(rows.n, 0);
    if (group > 0) {
        std::vector<Ints> feeds(rows.n);
        std::vector<char> read(rows.n, 0), seen(rows.n, 0);
        for (const Device& d : c.devices) {
            const int gate = c.unknown_of[d.node[1]];
            if (gate < 0 || rail[gate]) continue;
            for (int k : {0, 2}) { const int u = c.unknown_of[d.node[k]]; if (u >= 0 && !rail[u] && find(u) != find(gate)) { feeds[find(gate)].push_back(find(u)); read[find(u)] = 1; } }
        }
        Ints after, place(rows.n, -1);
        for (int inputs = 1; inputs >= 0; inputs--) for (int from = 0; from < rows.n; from++) {
            if (find(from) != from || seen[from] || (inputs && read[from])) continue;
            std::vector<std::pair<int, size_t>> walk{{from, 0}};
            seen[from] = 1;
            while (!walk.empty()) {
                auto& [at, next] = walk.back();
                if (next == feeds[at].size()) { after.push_back(at); walk.pop_back(); continue; }
                const int to = feeds[at][next++];
                if (!seen[to]) { seen[to] = 1; walk.push_back({to, 0}); }
            }
        }
        std::reverse(after.begin(), after.end());
        for (size_t i = 0; i < after.size(); i++) place[after[i]] = i;
        int deepest = 0;
        for (int at : after) for (int to : feeds[at]) if (place[to] > place[at]) { level[to] = std::max(level[to], level[at] + 1); deepest = std::max(deepest, level[to]); }
        run.count.notes["flow_levels"] = deepest + 1;
    }
    auto inside_block = [&](int r, int other) {
        const int a = find(r), b = find(other);
        return a == b || (group > 0 && !rail[r] && !rail[other] && level[b] < level[a] && level[b] / group == level[a] / group);
    };
    for (int r = 0; r < rows.n; r++) for (int q = rows.start[r]; q < rows.start[r + 1]; q++)
        if (find(r) != find(rows.column[q])) p.C[q] = p.G[q] = 0;                    // the far end is held
    p.rail = rail;
    p.mesh_a = run.window.back().formula.a;
    p.thin.n = rows.n;
    p.thin.start = {0};
    p.kept.assign(rows.column.size(), -1);
    for (int r = 0; r < rows.n; r++) {
        for (int q = rows.start[r]; q < rows.start[r + 1]; q++) if (inside_block(r, rows.column[q])) { p.kept[q] = p.thin.column.size(); p.thin.column.push_back(rows.column[q]); }
        p.thin.start.push_back(p.thin.column.size());
    }
    p.solver = std::make_shared<StaticLU>();
    Counts apart;
    p.solver->analyse(p.thin, apart);
    run.count.notes["block_levels"] = p.solver->levels;
    run.count.notes["block_entries"] = p.solver->entries();
    Ints size(rows.n);
    for (int i = 0; i < rows.n; i++) p.largest = std::max(p.largest, ++size[find(i)]);
    for (int v : size) p.blocks += v > 0;
    p.size_of.resize(rows.n);
    for (int i = 0; i < rows.n; i++) p.size_of[i] = size[find(i)];
    for (int bound : {2, 8, 64, 1 << 30}) run.count.notes["unknowns_to_" + std::to_string(bound == 1 << 30 ? 0 : bound)] = std::count_if(p.size_of.begin(), p.size_of.end(), [&](int v) { return v <= bound; });
}

void hold(Coupled& s, const std::string& by, double mean, Pencil& pencil) {
    Run& run = s.run;
    const Circuit& c = run.circuit;
    s.G0.resize(s.width); s.C0.resize(s.width); s.factor.resize(s.width);
    Vec G(s.rows.column.size()), C(s.rows.column.size());
    if (by == "pencil" || by == "net" || by == "block") {
        if (pencil.G.empty()) make_pencil(run, s.rows, mean, by != "pencil", pencil);
        run.count.notes["blocks"] = pencil.blocks;
        run.count.notes["largest_block"] = pencil.largest;
        auto inside = [&](const Vec& all) { Vec e = all; for (size_t q = 0; q < e.size(); q++) if (pencil.kept[q] < 0) e[q] = 0; return e; };
        s.small = pencil.solver;
        s.held.resize(s.width);
        if (run.option("segment", 0) > 0) s.segment = run.option("segment", 0);
        const double alpha = run.option("alpha", 0), thin = run.option("thin", 0), near = run.option("near", 0);
        if (alpha > 0 || thin > 0) {
            if (by != "pencil") refuse("alpha and thin are for by=pencil");
            auto& notes = run.count.notes;
            // Conjugate shifts share a matrix: the one with the positive imaginary part is made, the other is its mirror.
            auto held = [&](Complex want) -> const Shifted* {
                const Shifted* best = nullptr;
                double least = std::max(near, 1e-9);
                for (auto& h : pencil.shifts) { const double off = std::abs(h->shift - want) / std::abs(want); if (off <= least) { least = off; best = h.get(); } }
                if (best) return best;
                // ask=file: the start and every length held, for a program that makes the inverses; inverse=file: what it made, in that order.
                if (run.options.count("ask")) {
                    FILE* f = std::fopen(run.options.at("ask").c_str(), pencil.shifts.empty() ? "w" : "a");
                    if (pencil.shifts.empty()) for (int k = 1; k < c.nodes; k++) std::fprintf(f, "node %s %.17g %d\n", c.node_names[k].c_str(), run.history.back().x[k], c.unknown_of[k]);
                    std::fprintf(f, "shift %.17g\n", want.real()); std::fclose(f);
                }
                if (run.options.count("inverse")) {
                    static FILE* made = std::fopen(run.options.at("inverse").c_str(), "rb");
                    if (!made) refuse("inverse: no such file");
                    pencil.shifts.push_back(std::make_unique<Shifted>(*s.small, made));
                    if (std::abs(pencil.shifts.back()->shift - want) > 1e-9 * std::abs(want)) refuse("inverse: made for another length of step");
                } else for (const Complex& c : want.imag() == 0 ? Complexes{want} : Complexes{want, std::conj(want)}) pencil.shifts.push_back(std::make_unique<Shifted>(*s.small, pencil.G, pencil.C, c, thin, run.option("by_energy", 0), run.option("single", 0), run.option("cut_feeds", 0)));
                notes["shifts"]++;
                notes["held_entries"] = std::max(notes["held_entries"], (double)pencil.shifts.back()->entries());
                return pencil.shifts[pencil.shifts.size() - (want.imag() == 0 ? 1 : 2)].get();
            };
            const double made = notes["shifts"];
            for (int k = 0; k < s.width; k++) { s.G0[k] = pencil.G; s.C0[k] = pencil.C; }
            if (alpha > 0) {
                s.in_time_diagonal = std::make_shared<InTime>(run.window, alpha);
                for (const Complex& c : s.in_time_diagonal->shift) s.shifted.push_back(held(std::abs(c.imag()) < 1e-9 * std::abs(c) ? Complex(c.real()) : c));
                notes["condition"] = std::max(notes["condition"], s.in_time_diagonal->condition);
                notes["wrong_in_time"] = std::max(notes["wrong_in_time"], s.in_time_diagonal->wrong);
            } else for (int k = 0; k < s.width; k++) s.shifted.push_back(held(run.window[k].formula.a));
            notes["batches"] += notes["shifts"] > made;        // rounds that had to make some
            return;
        }
        if (pencil.of_step.capacity() < 4096) pencil.of_step.reserve(4096);
        for (int k = 0; k < s.width; k++) {
            const double a = run.window[k].formula.a;
            s.G0[k] = by == "block" ? inside(s.G[k]) : pencil.G;
            s.C0[k] = by == "block" ? inside(s.C[k]) : pencil.C;
            if (run.option("mesh", 0))
                for (int r = 0; r < s.n; r++) if (pencil.rail[r]) for (int q = s.rows.start[r]; q < s.rows.start[r + 1]; q++) {
                    s.G0[k][q] = pencil.G[q] + pencil.mesh_a * pencil.C[q];
                    s.C0[k][q] = 0;
                }
            if (const int longest = run.option("chain", 0); longest > 0)
                for (int r = 0; r < s.n; r++) if (pencil.size_of[r] > longest) for (int q = s.rows.start[r]; q < s.rows.start[r + 1]; q++) { s.G0[k][q] += a * s.C0[k][q]; s.C0[k][q] = 0; }
            const Vec* found = nullptr;
            if (by != "block") for (auto& [of, f] : pencil.of_step) if (std::fabs(of - a) <= 1e-9 * a) found = &f;
            if (!found) {
                Vec values(pencil.thin.column.size());
                for (size_t q = 0; q < pencil.kept.size(); q++) if (pencil.kept[q] >= 0) values[pencil.kept[q]] = s.G0[k][q] + a * s.C0[k][q];
                Vec& f = by == "block" ? s.factor[k] : (pencil.of_step.size() == 4096 ? (pencil.of_step.clear(), pencil.of_step.emplace_back(a, Vec()), pencil.of_step.back().second) : (pencil.of_step.emplace_back(a, Vec()), pencil.of_step.back().second));
                if (!s.small->factor(values, f, run.count)) refuse("the held matrix is singular");
                found = &f;
                if (by != "block") run.count.notes["step_factors"]++;
            }
            s.held[k] = found;
        }
        return;
    }
    else if (by == "exact") { s.G0 = s.G; s.C0 = s.C; }     // the check of this file: one application, whatever the window
    else if (by == "lane") { s.in_time = false; s.G0 = s.G; s.C0 = s.C; }
    else {
        if (by != "free" && by != "window") refuse("cg-couple has no by=" + by);
        for (int k = 0; k < s.width; k++) for (size_t p = 0; p < G.size(); p++) { G[p] += s.G[k][p] / s.width; C[p] += s.C[k][p] / s.width; }
        if (by == "free") {
            std::fill(G.begin(), G.end(), 0);
            auto put = [&](int slot, double v) { if (run.entry_of_slot[slot] >= 0) G[run.entry_of_slot[slot]] += v; };
            for (size_t i = 0; i < c.resistors.size(); i++) { const double g = 1 / c.resistors[i].value; const auto& t = c.resistor_slots[i]; put(t[0], g); put(t[1], -g); put(t[2], -g); put(t[3], g); }
            Vec sum(c.cards.size()), met(c.cards.size());
            for (const Lane& lane : run.window) for (size_t i = 0; i < c.devices.size(); i++) { sum[c.devices[i].card] += std::fabs(lane.device[i].model.g[0]); met[c.devices[i].card]++; }
            for (size_t i = 0; i < c.devices.size(); i++) {
                const auto& t = c.device_slots[i];
                const double g = mean * sum[c.devices[i].card] / met[c.devices[i].card] + 1e-9;
                put(t[0], g); put(t[2], -g); put(t[8], -g); put(t[10], g);
            }
        }
        for (int k = 0; k < s.width; k++) { s.G0[k] = G; s.C0[k] = C; }
    }
    Vec A(G.size());
    std::vector<double> lengths;
    for (int k = 0; k < s.width; k++) {
        const double a = run.window[k].formula.a;
        for (size_t p = 0; p < A.size(); p++) A[p] = s.G0[k][p] + a * s.C0[k][p];
        if (!run.solver->factor(A, s.factor[k], run.count)) refuse("the held matrix is singular");
    }
}

// One window's linear problem for a program on a card (research/campaign/card/kernel/solve.cu): lanes of a value adjacent.
void snapshot(const Coupled& s, const std::string& path, const Vec& b, const Vec& scale, const Vec& x, int used, double stop) {
    FILE* f = std::fopen(path.c_str(), "wb");
    const int entries = s.rows.column.size(), head[4] = {s.n, s.width, entries, used};
    std::fwrite(head, 4, 4, f);
    std::fwrite(&stop, 8, 1, f);
    std::fwrite(s.rows.start.data(), 4, s.n + 1, f);
    std::fwrite(s.rows.column.data(), 4, entries, f);
    Ints inside(entries);
    for (int q = 0; q < entries; q++) for (int k = 0; k < s.width; k++) if (s.G0[k][q] != 0 || s.C0[k][q] != 0) inside[q] = 1;
    std::fwrite(inside.data(), 4, entries, f);
    for (int part = 0; part < 3; part++) for (const Lane& lane : s.run.window) { const double v = part == 0 ? lane.formula.a : part == 1 ? lane.formula.q[1] : lane.formula.i[1]; std::fwrite(&v, 8, 1, f); }
    for (const auto* M : {&s.G, &s.C}) for (int q = 0; q < entries; q++) for (int k = 0; k < s.width; k++) std::fwrite(&(*M)[k][q], 8, 1, f);
    for (const Vec* v : {&b, &scale, &x}) for (int u = 0; u < s.n; u++) for (int k = 0; k < s.width; k++) std::fwrite(&(*v)[(size_t)k * s.n + u], 8, 1, f);
    std::fclose(f);
}

// What stands beside a window whose preconditioner is a thinned held inverse (campaign/card/first/layout.cu reads both): how
// many steps are coupled in a row; the lanes' matrices; each matrix L D L' as Y (by columns) and 1 / D in elimination order,
// in single precision; the held capacitances, over the window's own entries; the patches, their inverses in single precision.
void snapshot_held(const Coupled& s, const std::string& path) {
    FILE* f = std::fopen(path.c_str(), "wb");
    std::vector<const Shifted*> made;
    Ints of;
    for (const Shifted* h : s.shifted) { auto at = std::find(made.begin(), made.end(), h); of.push_back(at - made.begin()); if (at == made.end()) made.push_back(h); }
    const int head[4] = {s.n, std::min(s.segment, s.width), (int)made.size(), (int)s.patch.size()};
    std::fwrite(head, 4, 4, f);
    std::fwrite(of.data(), 4, of.size(), f);
    std::fwrite(s.small->place.data(), 4, s.n, f);
    std::fwrite(s.C0[0].data(), 8, s.C0[0].size(), f);
    auto reals = [&](const std::vector<float>& v) { std::fwrite(v.data(), 4, v.size(), f); };
    for (const Shifted* h : made) {
        std::vector<float> d, y;
        for (const Complex& v : h->f) d.push_back(v.real());
        for (const Complex& v : h->value) y.push_back(v.real());
        std::fwrite(h->start.data(), 4, h->start.size(), f);
        std::fwrite(h->row.data(), 4, h->row.size(), f);
        reals(y); reals(d);
    }
    for (const auto& p : s.patch) {
        const int sizes[2] = {(int)p.row.size(), (int)p.start.size() - 1};
        std::fwrite(sizes, 4, 2, f);
        std::fwrite(p.row.data(), 4, p.row.size(), f);
        std::fwrite(p.start.data(), 4, p.start.size(), f);
        for (const Vec& m : p.inverse) reals(std::vector<float>(m.begin(), m.end()));
    }
    std::fclose(f);
}

// The whole problem for the loop that lives on a card (research/campaign/card/kernel/loop.cu): circuits of transistors and
// grounded sources whose blocks have at most two unknowns.
extern "C" size_t card_words();
void problem(const Run& run, const Coupled& s, const std::string& path) {
    const Circuit& c = run.circuit;
    if (!c.resistors.empty() || !c.capacitors.empty()) refuse("the loop on a card reads circuits of transistors and sources only");
    Ints partner(s.n, -1);
    for (int r = 0; r < s.n; r++) for (int q = s.rows.start[r]; q < s.rows.start[r + 1]; q++) for (int k = 0; k < s.width; k++)
        if (s.rows.column[q] != r && (s.G0[k][q] != 0 || s.C0[k][q] != 0)) { if (partner[r] >= 0 && partner[r] != s.rows.column[q]) refuse("a block of over two unknowns"); partner[r] = s.rows.column[q]; partner[s.rows.column[q]] = r; }
    FILE* f = std::fopen(path.c_str(), "wb");
    const int head[8] = {c.nodes, s.n, (int)c.devices.size(), (int)c.sources.size(), (int)c.cards.size(), (int)card_words(), (int)run.breakpoints.size(), (int)s.rows.column.size()};
    std::fwrite(head, 4, 8, f);
    const Tolerances& t = run.tolerance;
    const double real[10] = {run.end, run.longest_step, run.least_step, run.breakpoint_gap, t.rel, t.volt, t.current, t.charge, t.truncation, c.analysis.print_step};
    std::fwrite(real, 8, 10, f);
    std::fwrite(c.node_of.data(), 4, s.n, f);
    std::fwrite(partner.data(), 4, s.n, f);
    std::fwrite(s.rows.start.data(), 4, s.n + 1, f);
    std::fwrite(s.rows.column.data(), 4, s.rows.column.size(), f);
    for (const Device& d : c.devices) { const int v[6] = {d.card, d.node[0], d.node[1], d.node[2], d.node[3], d.sign < 0 ? -1 : 1}; std::fwrite(v, 4, 6, f); }
    for (const Source& v : c.sources) { const double w[10] = {(double)v.node, (double)v.is_dc, v.value, v.low, v.high, v.delay, v.rise, v.fall, v.width, v.period}; std::fwrite(w, 8, 10, f); }
    for (const Card& k : c.cards) std::fwrite(k.words, 8, card_words(), f);
    std::fwrite(run.breakpoints.data(), 8, run.breakpoints.size(), f);
    std::fwrite(run.history.back().x.data(), 8, c.nodes, f);
    const double origin[4] = {0, 0, 0, 0};
    for (const Card& k : c.cards) { const double von = threshold_at(k, origin); std::fwrite(&von, 8, 1, f); }
    std::fclose(f);
}

} // namespace

IDEA(couple, "cg-couple") {
    const std::string by = run.options.count("by") ? run.options.at("by") : "free";
    const double mean = run.option("mean", 1), stop = run.option("stop", 1e-3), low = run.option("floor", 0);
    const int most = run.option("most", 400);
    auto pencil = std::make_shared<Pencil>();
    run.hooks.couple.replace(idea, [=](Run& run, std::vector<Vec>& dx) {
        Coupled s(run);
        const int n = s.n, width = s.width;
        for (const Lane& lane : run.window) { s.G.push_back(s.unknown(lane.G)); s.C.push_back(s.unknown(lane.C)); }
        hold(s, by, mean, *pencil);
        if (const double far = run.option("patch", 0); far > 0) s.choose_patches(far, run.option("patch_most", 64));
        Vec b = s.right_side(), scale(b.size());
        for (int k = 0; k < width; k++) for (int u = 0; u < n; u++) {
            const Lane& lane = run.window[k];
            double diagonal = 0;
            for (int p = s.rows.start[u]; p < s.rows.start[u + 1]; p++) if (s.rows.column[p] == u) diagonal = std::fabs(lane.A[p]);
            scale[(size_t)k * n + u] = 1 / (diagonal * (run.tolerance.rel * std::fabs(lane.x[run.circuit.node_of[u]]) + run.tolerance.volt));
        }
        // GMRES on the right of the preconditioner, orthogonalised twice, no restart.
        std::vector<Vec> V, Z, H;
        Vec r = b, x(b.size()), g{0}, cosine, sine;
        for (size_t i = 0; i < r.size(); i++) r[i] *= scale[i];
        const double first = std::sqrt(dot(r, r));
        g[0] = first;
        V.push_back(r);
        if (first > 0) for (double& v : V[0]) v /= first;
        int used = 0;
        for (double left = first; first > 0 && left > std::max(low, stop * first) && used < most; used++) {
            Vec y = V.back(), z, w;
            for (size_t i = 0; i < y.size(); i++) y[i] /= scale[i];
            s.precondition(y, z);
            s.apply(z, w);
            for (size_t i = 0; i < w.size(); i++) w[i] *= scale[i];
            Vec h(used + 2);
            for (int pass = 0; pass < 2; pass++) for (int j = 0; j <= used; j++) { const double f = dot(w, V[j]); h[j] += f; for (size_t i = 0; i < w.size(); i++) w[i] -= f * V[j][i]; }
            h[used + 1] = std::sqrt(dot(w, w));
            if (h[used + 1] > 0) for (double& v : w) v /= h[used + 1];
            for (int j = 0; j < used; j++) { const double t = cosine[j] * h[j] + sine[j] * h[j + 1]; h[j + 1] = cosine[j] * h[j + 1] - sine[j] * h[j]; h[j] = t; }
            const double size = std::hypot(h[used], h[used + 1]);
            cosine.push_back(h[used] / size); sine.push_back(h[used + 1] / size);
            h[used] = size;
            g.push_back(-sine[used] * g[used]); g[used] *= cosine[used];
            left = std::fabs(g[used + 1]);
            V.push_back(std::move(w)); Z.push_back(std::move(z)); H.push_back(std::move(h));
        }
        for (int j = used - 1; j >= 0; j--) {
            for (int i = j + 1; i < used; i++) g[j] -= H[i][j] * g[i];
            g[j] /= H[j][j];
            for (size_t i = 0; i < x.size(); i++) x[i] += g[j] * Z[j][i];
        }
        auto& notes = run.count.notes;
        if (run.options.count("problem") && notes["rounds_in_all"] == 0) problem(run, s, run.options.at("problem"));
        if (run.options.count("snapshot") && notes["rounds_in_all"] == run.option("at", 10)) {
            snapshot(s, run.options.at("snapshot"), b, scale, x, used, stop);
            if (!s.shifted.empty() && s.shifted[0]->thin) snapshot_held(s, run.options.at("snapshot") + ".held");
        }
        notes["applications"] += used;
        notes["most"] = std::max(notes["most"], (double)used);
        notes["rounds_in_all"]++;
        notes["given_up"] += used == most;
        dx.assign(width, Vec(n));
        for (int k = 0; k < width; k++) std::copy(x.begin() + (size_t)k * n, x.begin() + (size_t)(k + 1) * n, dx[k].begin());
    });
}
