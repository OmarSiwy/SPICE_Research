// idea: cp-explicit
// name: No Newton and no factor: an explicit method that solves with the capacitances only
// changes: C(v) v' = -i(v) is stepped by Bogacki and Shampine's pair of orders 3 and 2, three evaluations a step in a row, its
//          own error estimate sets the step, and every corner of a source ends one. The only matrix is C
// class: approximate (its own grid)
// bench: tran
// hooks: transient
// term: evaluations
// options: tol=1e-3 volts (the pair's difference, worst node), sweeps=0 (k: solve with C by k sweeps of Jacobi instead of
//          exactly), first=0.1e-12
// kill: evaluations in a row where both the worst error and the rms are ngspice's or less, read at the fine run's times.
//       For a CPU: more than ngspice's Newton iterations on two of logic_100, sram_100, ring_100, tran_chain_100,
//       sampler_100, or on logic_10k. For a card: more than 350 on logic_10k, where the window's loop is priced at 21.5 ms on
//       an H100 and an evaluation with its sums and four sweeps at 61 us. Out of its reach by construction: nodes without
//       capacitance, and wires, whose time constant is 1 to 100 fs
// kill-if: False
// record: cF12-LIM and lin-lim, closed by an argument of 4,000 steps on a gate node of 1 ps; measured on logic_100's own
//         matrices the fastest time constant is 2.85 ps, 351 Euler steps for its 2 ns
#include "stepper.hpp"

IDEA(without_newton, "cp-explicit") {
    run.hooks.transient.replace(idea, [](Run& run) {
        const Circuit& c = run.circuit;
        const double tol = run.option("tol", 1e-3);
        const int sweeps = run.option("sweeps", 0), n = c.unknowns;
        Lane lane = run.make_lane();
        auto& notes = run.count.notes;
        // The slope of every node at (x, t), the sources moving as they do over the step from t0 to t1.
        auto slope = [&](const Vec& x, double t, double t0, double t1, Vec& k) {
            lane.x = x;
            for (size_t s = 0; s < c.sources.size(); s++) lane.x[c.sources[s].node] = run.source_at(s, t);
            Stepper::evaluate_at(run, lane);
            notes["in_a_row"]++;
            k.assign(c.nodes, 0);
            for (size_t s = 0; s < c.sources.size(); s++) k[c.sources[s].node] = (run.source_at(s, t1) - run.source_at(s, t0)) / (t1 - t0);
            Vec moved(c.nodes);
            run.multiply(lane.C, k, moved);
            Vec C(lane.A.size()), y(n);
            for (size_t s = 0; s < lane.C.size(); s++) if (run.entry_of_slot[s] >= 0) C[run.entry_of_slot[s]] = lane.C[s];
            for (int u = 0; u < n; u++) y[u] = -(lane.static_current[c.node_of[u]] + moved[c.node_of[u]]);
            if (sweeps == 0) {
                if (!run.solver->factor(C, lane.factor, run.count)) refuse("a node without capacitance");
                run.solver->solve(C, lane.factor, y, run.count);
            } else {
                const Rows& rows = run.unknown_rows;
                Vec z(n), next(n);
                for (int sweep = 0; sweep < sweeps; sweep++) {
                    for (int u = 0; u < n; u++) {
                        double sum = y[u], own = 0;
                        for (int p = rows.start[u]; p < rows.start[u + 1]; p++) if (rows.column[p] == u) own = C[p]; else sum -= C[p] * z[rows.column[p]];
                        next[u] = sum / own;
                    }
                    z.swap(next);
                }
                y = z;
            }
            for (int u = 0; u < n; u++) k[c.node_of[u]] = y[u];
        };
        auto at = [&](const Vec& x, double h, std::initializer_list<std::pair<double, const Vec*>> parts) {
            Vec out = x;
            for (auto& [w, k] : parts) for (int v : c.node_of) out[v] += h * w * (*k)[v];
            return out;
        };
        Vec x = run.history.front().x, k1, k2, k3, k4;
        double t = 0, h = run.option("first", .1e-12);
        size_t corner = 0;
        const double least = 1e-9 * run.end;
        while (t < run.end - least) {
            while (corner < run.breakpoints.size() && run.breakpoints[corner] <= t + least) corner++;
            const double stop = corner < run.breakpoints.size() ? std::min(run.breakpoints[corner], run.end) : run.end;
            const bool lands = t + h > stop - .1 * h;
            const double step = lands ? stop - t : h, to = lands ? stop : t + step;
            slope(x, t, t, to, k1);     // not carried over from the last stage: the sources may have turned here
            slope(at(x, step, {{.5, &k1}}), t + .5 * step, t, to, k2);
            slope(at(x, step, {{.75, &k2}}), t + .75 * step, t, to, k3);
            Vec y = at(x, step, {{2. / 9, &k1}, {1. / 3, &k2}, {4. / 9, &k3}});
            for (size_t s = 0; s < c.sources.size(); s++) y[c.sources[s].node] = run.source_at(s, to);
            slope(y, to, t, to, k4);
            double worst = 0;
            for (int v : c.node_of) worst = std::max(worst, step * std::fabs(-5. / 72 * k1[v] + 1. / 12 * k2[v] + 1. / 9 * k3[v] - 1. / 8 * k4[v]));
            const double ask = step * std::min(3., std::max(.2, .9 * std::cbrt(tol / std::max(worst, 1e-30))));
            if (!(worst <= tol)) { run.count.rejected++; h = std::min(ask, .7 * step); if (h < 1e-18) refuse("explicit step too small"); continue; }
            notes["reusable"]++;        // k4 is the next step's k1 when no source turned: one evaluation a step to be taken off
            t = to; x = y;
            if (!lands || ask > h) h = std::min(ask, run.longest_step * run.option("cap", 1e9));
            run.count.steps++;
            Point p;
            p.time = t; p.h = step; p.x = x;
            run.published.push_back(p);
        }
    });
}
