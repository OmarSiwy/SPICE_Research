// One implicit step on its own, for ideas that bring their own time loop (parallel in time, periodic): from x at t0 to x at
// t0 + h, by ngspice's Newton. The state is the node voltages alone: the charge current at the start is minus the resistive one.
#pragma once
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>

struct Stepper {
    Run& run;
    Lane lane;
    explicit Stepper(Run& r) : run(r), lane(r.make_lane()) {}

    // Devices evaluated where they stand: static_current, Q, G and C at x.
    static void evaluate_at(Run& run, Lane& lane) {
        const auto& devices = run.circuit.devices;
        Ints all(devices.size());
        std::vector<std::array<double, 4>> points(devices.size());
        for (size_t i = 0; i < devices.size(); i++) { all[i] = i; for (int k = 0; k < 4; k++) points[i][k] = lane.x[devices[i].node[k]]; }
        lane.values_only = false;
        run.evaluate_devices(lane, all, points);
        run.hooks.assemble(run, lane);
    }

    // True when `lane` passes ngspice's test after this update.
    static double over(const Run& run, const Lane& lane) {
        const Tolerances& t = run.tolerance;
        double worst = 0;
        for (int n : run.circuit.node_of) {
            const double o = std::fabs(lane.dx[n]) / (t.rel * std::max(std::fabs(lane.x[n] + lane.dx[n]), std::fabs(lane.x[n])) + t.volt);
            if (!(o <= worst)) worst = o;
        }
        return worst;
    }

    // The step; returns the Newton rounds it took, or 0 when it did not converge. `from` is replaced by the new state.
    int step(Vec& from, double t0, double h, int order, int most = 40) {
        const Circuit& c = run.circuit;
        lane.x = from;
        lane.clear_work();
        evaluate_at(run, lane);
        const Vec q0 = lane.Q, f0 = lane.static_current;
        const double a = (order == 1 ? 1 : 2) / h, theta = order == 1 ? 0 : 1;
        for (size_t s = 0; s < c.sources.size(); s++) lane.x[c.sources[s].node] = run.source_at(s, t0 + h);
        for (int round = 1; round <= most; round++) {
            lane.limited = false;
            run.hooks.evaluate(run, lane);
            run.hooks.assemble(run, lane);
            for (size_t s = 0; s < lane.G.size(); s++) if (run.entry_of_slot[s] >= 0) lane.A[run.entry_of_slot[s]] = lane.G[s] + a * lane.C[s];
            if (!run.solver->factor(lane.A, lane.factor, run.count)) refuse("singular matrix");
            Vec y(c.unknowns);
            for (int u = 0; u < c.unknowns; u++) { const int n = c.node_of[u]; y[u] = -(a * (lane.Q[n] + lane.shift[n] - q0[n]) + lane.static_current[n] + theta * f0[n]); }
            run.solve(lane, y);
            std::fill(lane.dx.begin(), lane.dx.end(), 0);
            for (int u = 0; u < c.unknowns; u++) lane.dx[c.node_of[u]] = y[u];
            run.count.iterations++;
            const bool settled = over(run, lane) <= 1 && !lane.limited && round > 1;
            for (int n : c.node_of) lane.x[n] += lane.dx[n];
            if (settled) { from = lane.x; return round; }
        }
        return 0;
    }
};
