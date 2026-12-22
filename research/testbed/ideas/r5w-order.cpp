// idea: r5w-order
// name: Wave order in time: waveform relaxation, block after block in signal-flow order
// changes: the circuit is cut into blocks at gates and capacitors. Over a window of steps each block is solved alone, all
//          steps, on the newest waveforms of what it reads, then the next block in signal-flow order; sweeps repeat until
//          no waveform moves by more than ngspice's tolerance. No global matrix. A block is solved again at a step only if
//          something it reads, or its own past, moved by over `still` tolerances
// class: tolerance
// bench: tran
// hooks: transient
// term: evaluations
// options: window=100e-12 (seconds), merge=16 (unknowns of a loop of blocks that is solved as one), still=0.1,
//          line=0: the first sweep's guess for what is read backwards: 0 the window's start held, 1 the line through it
//          inner=50: Newton iterations a block and step may take in one sweep; 1 lets the sweeps do Newton's work too.
//          jacobi=0: 1 reads the sweep before, so that no block waits for another (for a card)
// kill: on logic_100, one 100 ps window, over 4 sweeps until every node is within 1 mV of the solved step; or one block
//       holds half of the unknowns of logic_100, sram_100 or sampler_100 (the line of the verdict)
// kill-if: note("logic_100", "sweeps_to_1mV") > 4 or max(note("logic_100", "largest_share"), note("sampler_100", "largest_share"), note("sram_100", "largest_share")) > 0.5
// record: none on transistors; 12 sweeps to 1e-5 across an inductor, 60 across a junction (toy)
//
// The grid and the orders are ngspice's own, from a first run that is not counted: this measures the relaxation, not
// the step control. The same file stands for cA11-WR (the method), cF07 (the sorting of the equations) and, with
// window=0 (one step at a time), for the nonlinear Gauss-Seidel of cA11-MOTIS (sweeps=1) and cA11-MLN's inner solves.
// Notes: total_us and longest_us are the priced work and the longest dependent path of it (block, step, sweep); waves is
// that path in block iterations, each a launch on a card that takes every block that is ready.
#include "flow.hpp"
#include <cmath>

IDEA(wave_order, "r5w-order") {
    run.hooks.transient.replace(idea, [](Run& run) {
        const Circuit& c = run.circuit;
        const Tolerances& t = run.tolerance;
        // ngspice's grid.
        struct Taken { double time, h; int order; Vec x; };
        std::vector<Taken> grid;
        const Point start = run.history.front();
        {
            const auto judge = run.hooks.judge.call;
            std::vector<Step> steps;
            run.hooks.judge.call = [&](Run& r, Clock& clock, const Step& step, const Bound& bound) { const bool good = judge(r, clock, step, bound); if (good) steps.push_back(step); return good; };
            run.hooks.transient.call = nullptr;
            FILE* log = run.round_log;
            run.round_log = nullptr;
            run_transient(run, start.x);
            run.round_log = log;
            run.hooks.judge.call = judge;
            for (size_t k = 0; k < steps.size(); k++) grid.push_back({run.published[k].time, steps[k].h, steps[k].order, run.published[k].x});
            run.published.clear();
            run.window.clear();
            const long analyses = run.count.analyses;
            run.count = {};
            run.count.analyses = analyses;
        }
        const Flow flow = signal_flow(c, run.option("merge", 16));
        const double span = run.option("window", 100e-12), still = run.option("still", .1), most = run.option("sweeps", 200);
        const bool line = run.option("line", 0), jacobi = run.option("jacobi", 0);
        const int inner = run.option("inner", 50);
        auto& notes = run.count.notes;
        notes["blocks"] = flow.blocks.size();
        notes["largest_share"] = double(flow.largest) / c.unknowns;
        notes["largest"] = flow.largest;
        notes["depth"] = flow.levels;
        notes["backward"] = flow.backward;
        if (flow.largest > 2000) refuse("one block of " + std::to_string(flow.largest) + " unknowns");

        const int K = grid.size(), nodes = c.nodes, blocks = flow.blocks.size();
        std::vector<Vec> X(K + 1), Q(K + 1), I(K + 1), ready(K + 1), wave(K + 1), Old(K + 1);
        X[0] = start.x; Q[0] = start.Q; I[0] = Vec(nodes, 0); ready[0] = Vec(nodes, 0); wave[0] = Vec(nodes, 0);
        Lane lane = run.make_lane();
        lane.device = start.device;
        double total = 0, longest = 0, waves = 0, sweep_wave = 0, sweeps = 0, to_millivolt = 0, windows = 0, worst_sweeps = 0, worst_millivolt = 0;
        std::vector<std::vector<Vec>> used(blocks);             // what a block read when it was last solved, a step of the window
        Ints column(nodes, -1);
        std::vector<std::array<double, 4>> points;
        for (int from = 0; from < K;) {
            int to = from + 1;
            while (to < K && grid[to].time <= (from ? grid[from - 1].time : 0) + span * (1 + 1e-9)) to++;
            const int W = to - from;
            for (int k = from + 1; k <= to; k++) {
                X[k] = X[from];
                if (line && from > 0) for (int n : c.node_of) X[k][n] += (grid[k - 1].time - grid[from - 1].time) / grid[from - 1].h * (X[from][n] - X[from - 1][n]);
                for (size_t s = 0; s < c.sources.size(); s++) X[k][c.sources[s].node] = run.source_at(s, grid[k - 1].time);
                Q[k].assign(nodes, 0); I[k].assign(nodes, 0); ready[k] = ready[from]; wave[k] = wave[from];
            }
            for (auto& u : used) u.assign(W, {});
            bool near = false;
            for (int sweep = 1; sweep <= most; sweep++) {
                double moved = 0;
                lane.clear_work();
                if (jacobi) for (int k = from + 1; k <= to; k++) Old[k] = X[k];
                const double sweep_begins = sweep_wave;
                for (int b = 0; b < blocks; b++) {
                    const Block& block = flow.blocks[b];
                    const int n = block.nodes.size();
                    for (int j = 0; j < n; j++) column[block.nodes[j]] = j;
                    bool past_moved = false;
                    for (int k = from + 1; k <= to; k++) {
                        Vec x = X[k];                           // what the block sees: its own newest, the others' newest or last
                        if (jacobi) for (int m : block.reads) x[m] = Old[k][m];
                        Vec& seen = used[b][k - from - 1];
                        bool dirty = past_moved || seen.empty();
                        for (size_t j = 0; !dirty && j < block.reads.size(); j++) dirty = std::fabs(x[block.reads[j]] - seen[j]) > still * (t.rel * std::fabs(seen[j]) + t.volt);
                        run.count.tests++;
                        if (!dirty) continue;
                        if (sweep == 1) {                       // from the block's own past, along its last move
                            const double slope = k > 1 ? grid[k - 1].h / grid[k - 2].h : 0;
                            for (int m : block.nodes) x[m] = X[k - 1][m] + (k > 1 ? slope * (X[k - 1][m] - X[k - 2][m]) : 0);
                        }
                        seen.clear();
                        for (int m : block.reads) seen.push_back(x[m]);
                        Vec before(n);
                        for (int j = 0; j < n; j++) before[j] = x[block.nodes[j]];
                        const bool second = grid[k - 1].order == 2;
                        const double a = (second ? 2 : 1) / grid[k - 1].h;
                        double cost = 0;
                        Vec A(n * n), y(n), charge(n);
                        int iterations = 0;
                        for (int iteration = 1; iteration <= inner; iteration++) {
                            iterations++;
                            points.resize(block.devices.size());
                            for (size_t j = 0; j < block.devices.size(); j++) for (int q = 0; q < 4; q++) points[j][q] = x[c.devices[block.devices[j]].node[q]];
                            run.evaluate_devices(lane, block.devices, points);
                            std::fill(A.begin(), A.end(), 0); std::fill(y.begin(), y.end(), 0); std::fill(charge.begin(), charge.end(), 0);
                            for (int i : block.devices) {
                                const Linear& m = lane.device[i].model;
                                const int* node = c.devices[i].node;
                                for (int r = 0; r < 4; r++) {
                                    const int row = column[node[r]];
                                    if (row < 0) continue;
                                    y[row] -= m.f[r];
                                    charge[row] += m.q[r];
                                    for (int q = 0; q < 4; q++) if (column[node[q]] >= 0) A[row * n + column[node[q]]] += m.g[4 * r + q] + a * m.c[4 * r + q];
                                }
                            }
                            auto two = [&](const TwoTerminal& e, double g, bool is_charge) {
                                const double u = (is_charge ? e.value : g) * (x[e.a] - x[e.b]), slope = is_charge ? a * e.value : g;
                                const int p = column[e.a], q = column[e.b];
                                if (p >= 0) { (is_charge ? charge : y)[p] += is_charge ? u : -u; A[p * n + p] += slope; if (q >= 0) A[p * n + q] -= slope; }
                                if (q >= 0) { (is_charge ? charge : y)[q] -= is_charge ? u : -u; A[q * n + q] += slope; if (p >= 0) A[q * n + p] -= slope; }
                            };
                            for (int i : block.resistors) two(c.resistors[i], 1 / c.resistors[i].value, false);
                            for (int i : block.capacitors) two(c.capacitors[i], 0, true);
                            for (int j = 0; j < n; j++) {
                                const int m = block.nodes[j];
                                Q[k][m] = charge[j];
                                I[k][m] = a * (charge[j] - Q[k - 1][m]) - (second ? I[k - 1][m] : 0);
                                y[j] -= I[k][m];
                            }
                            if (!solve_dense(n, A, y)) refuse("a block's matrix is singular");
                            const long pairs = (long)n * n * n / 3 + 1, entries = (long)n * n + n;
                            run.count.factor_pairs += pairs; run.count.solve_entries += entries;
                            lane.pairs += pairs; lane.solved += entries;
                            notes["block_iterations"]++;
                            cost += block.devices.size() * (.0805 + 40 * .000125) + pairs * .00035 + entries * .0022 + .02;
                            double worst = 0;
                            for (int j = 0; j < n; j++) worst = std::max(worst, std::fabs(y[j]) / (t.rel * std::max(std::fabs(x[block.nodes[j]] + y[j]), std::fabs(x[block.nodes[j]])) + t.volt));
                            if (worst <= 1 && iteration > 1) break;    // as ngspice: the point evaluated is the answer
                            for (int j = 0; j < n; j++) x[block.nodes[j]] += std::min(std::max(y[j], -.3), .3);
                            if (iteration == 50 && inner == 50) notes["blocks_not_solved"]++;
                        }
                        for (int m : block.nodes) X[k][m] = x[m];
                        past_moved = false;
                        double at = 0, step_wave = jacobi ? sweep_begins : 0;
                        for (int j = 0; j < n; j++) {
                            const double over = std::fabs(x[block.nodes[j]] - before[j]) / (t.rel * std::max(std::fabs(before[j]), std::fabs(x[block.nodes[j]])) + t.volt);
                            if (sweep == 1 || over > still) past_moved = true;
                            if (sweep > 1) moved = std::max(moved, over);
                            at = std::max(at, std::max(ready[k - 1][block.nodes[j]], ready[k][block.nodes[j]]));
                            step_wave = std::max(step_wave, std::max(wave[k - 1][block.nodes[j]], wave[k][block.nodes[j]]));
                        }
                        if (!jacobi) for (int m : block.reads) { at = std::max(at, ready[k][m]); step_wave = std::max(step_wave, wave[k][m]); }
                        step_wave += iterations;
                        waves = std::max(waves, step_wave);
                        for (int m : block.nodes) wave[k][m] = step_wave;
                        at += cost;
                        total += cost;
                        longest = std::max(longest, at);
                        for (int m : block.nodes) ready[k][m] = at;
                    }
                    for (int m : block.nodes) column[m] = -1;
                }
                sweep_wave = waves;
                double away = 0;
                for (int k = from + 1; k <= to; k++) for (int n : c.node_of) away = std::max(away, std::fabs(X[k][n] - grid[k - 1].x[n]));
                if (!near && away <= 1e-3) { near = true; to_millivolt += sweep; worst_millivolt = std::max(worst_millivolt, (double)sweep); }
                run.count.rounds++;
                if (sweep > 1 && moved <= 1) { sweeps += sweep; worst_sweeps = std::max(worst_sweeps, (double)sweep); break; }
                if (sweep >= most) { sweeps += sweep; worst_sweeps = most; notes["windows_not_settled"]++; }
            }
            if (!near) notes["windows_over_1mV"]++;
            windows++;
            for (int k = from + 1; k <= to; k++) {
                Point point;
                point.time = grid[k - 1].time; point.h = grid[k - 1].h; point.x = X[k];
                run.published.push_back(std::move(point));
            }
            from = to;
        }
        run.count.steps = K;
        run.count.iterations = run.count.rounds;
        notes["windows"] = windows;
        notes["sweeps"] = sweeps / windows;
        notes["most_sweeps"] = worst_sweeps;
        const double reached = windows - notes["windows_over_1mV"];
        notes["sweeps_to_1mV"] = reached > 0 ? to_millivolt / reached : 1e9;
        notes["most_to_1mV"] = worst_millivolt;
        notes["total_us"] = total;
        notes["longest_us"] = longest;
        notes["waves"] = waves;
    });
}
