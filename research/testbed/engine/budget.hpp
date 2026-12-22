// When may a device keep its linear model? The rule of ce-budget, for every idea that replays (its proof and its trials stand
// in ideas/ce-budget.cpp). Use:
//
//     ReplayBudget rule = ReplayBudget::of(run);            // the tolerances and the length of the run
//     std::vector<Curve> curve(devices);                    // one a device; a lane or a block that solves alone keeps its own
//     if (!limited && rule.replays(curve[i], point, model.at)) ...keep the model...
//     else { const Linear before = model; ...evaluate...; rule.learn(curve[i], model, before); }
//
// What protects the answer is the bound at a NODE: a device may use its own part of the node's diagonal, and the parts of all
// devices at a node add up to at most the whole of it, so any number of replaying devices together keep the node's
// current and charge within `theta` of ngspice's voltage tolerance there. The bound on one device is only the way to that sum,
// and rests on an estimate of curvature: in 41 million audited replays ten devices passed their own part, by up to 2.43
// times, and no node its budget (0.46 of it at worst). An idea that solves nodes in blocks keeps the bound as long as every
// device at a node is held to the same rule.
//
// It says whether a device is evaluated, never whether Newton may stop. Judged with ce-publish (class `no worse`); alone it
// is inside the limits only up to theta = 0.003.
#pragma once
#include "device.hpp"
#include "run.hpp"
#include <algorithm>
#include <cmath>

// What a device has shown of its curvature. The directions are drain, gate and bulk, each against the source.
struct Curve {
    double current[3][4] = {}, charge[3][4] = {};       // by direction and row: the remainder over |d_k| max|d|
    double travelled[3] = {1e9, 1e9, 1e9};              // volts since that direction was measured; far: unknown
    double weight[3] = {};                              // the worst row of each direction over its budget
};

struct ReplayBudget {
    Tolerances tolerance;
    double length = 0;                                  // of the run; 0: no charges (an operating point)
    double theta = .03;                                 // the share of ngspice's voltage tolerance a node may be off by
    double cap = .02;                                   // no replay over this many volts, nor on a curvature older than that
    double safety = 2;                                  // an exponential's growth within `cap`
    double scale = .3;                                  // no curvature is believed under the slopes over this many volts
    double corner = 0;                                  // volts by which Vds may cross zero, where the charges have a corner

    static ReplayBudget of(const Run& run) {
        ReplayBudget b;
        b.tolerance = run.tolerance;
        b.theta = run.option("theta", b.theta);
        b.cap = run.option("cap", b.cap);
        b.safety = run.option("safety", b.safety);
        b.scale = run.option("scale_volts", b.scale);
        b.corner = run.option("corner", b.corner);
        return b;
    }

    struct Share { double current[4], charge[4]; };
    // A device's own part of what its four nodes can bear.
    Share share(const Linear& m) const {
        Share s;
        for (int r = 0; r < 4; r++) {
            const double volt = theta * (tolerance.rel * std::fabs(m.at[r]) + tolerance.volt), g = std::fabs(m.g[5 * r]), c = std::fabs(m.c[5 * r]);
            s.current[r] = volt * (g + (length > 0 ? c / length : 0));
            s.charge[r] = volt * c;
        }
        return s;
    }

    // May the model made at `at` serve at `point`? The caller asks first whether the device was limited.
    bool replays(const Curve& c, const double point[4], const double at[4]) const {
        double d[3], used = 0;
        const double most = move(point, at, d), vds = point[0] - point[2];
        if (!(most <= cap) || ((vds >= 0) != (at[0] >= at[2]) && std::fabs(vds) > corner)) return false;
        for (int k = 0; k < 3; k++) {
            if (std::fabs(d[k]) <= tolerance.volt) continue;
            if (c.travelled[k] + most > cap) return false;      // unknown, or known too far from here
            used += c.weight[k] * std::fabs(d[k]);
        }
        return used * most <= 1;
    }

    // After an evaluation. `partials` false: only the values are new, so nothing is learned about the slopes.
    void learn(Curve& c, const Linear& now, const Linear& before, bool partials = true) const {
        double d[3];
        const double most = move(now.at, before.at, d);
        for (double& t : c.travelled) t += most;
        if (partials && most >= 1e-6 && most <= 10 * cap) for (int k = 0; k < 3; k++) {
            if (std::fabs(d[k]) < .25 * most) continue;
            c.travelled[k] = 0;
            for (int r = 0; r < 4; r++) {
                double g = 0, q = 0, g_all = 0, q_all = 0;
                for (int l = 4 * r; l < 4 * r + 4; l++) { g += std::fabs(now.g[l] - before.g[l]); q += std::fabs(now.c[l] - before.c[l]); g_all += std::fabs(now.g[l]); q_all += std::fabs(now.c[l]); }
                c.current[k][r] = .5 * std::max(g / most, g_all / scale);
                c.charge[k][r] = .5 * std::max(q / most, q_all / scale);
            }
        }
        const Share s = share(now);
        for (int k = 0; k < 3; k++) {
            c.weight[k] = 0;
            for (int r = 0; r < 4; r++) {
                c.weight[k] = std::max(c.weight[k], safety * c.current[k][r] / (s.current[r] + 1e-300));
                if (length > 0) c.weight[k] = std::max(c.weight[k], safety * c.charge[k][r] / (s.charge[r] + 1e-300));
            }
        }
    }

private:
    static double move(const double* now, const double* at, double d[3]) {
        const int terminal[3] = {0, 1, 3};
        for (int k = 0; k < 3; k++) d[k] = (now[terminal[k]] - now[2]) - (at[terminal[k]] - at[2]);
        return std::max({std::fabs(d[0]), std::fabs(d[1]), std::fabs(d[2])});
    }
};
