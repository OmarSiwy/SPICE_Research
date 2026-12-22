// idea: r3-S4
// name: Warped envelope for oscillators: does a transistor ring fit a harmonic axis? (with D-P13)
// changes: nothing in time. The run settles a free ring by ngspice's transient, cuts one period out of it, and solves the
//          periodic orbit with an unknown period by collocation in K harmonics (harmonic balance with a phase condition), for
//          K = 4, 6, 8, 12, 16, 24, 32, 48. A warped envelope carries this fast axis at every slow point
// class: approximate (another analysis)
// bench: tran
// hooks: transient
// term: iterations
// options: node (the unknown whose phase is held, 0)
// kill: over 30 harmonics are needed for 1% in frequency (the ledger's line)
// kill-if: note("ring_11", "harmonics_for_1_percent") > 30
// record: 127 Newton iterations against 6,281 on a two-state oscillator (round 3)
#include "stepper.hpp"

namespace {

bool solve_dense(std::vector<Vec>& a, Vec& b) {
    const int n = b.size();
    for (int k = 0; k < n; k++) {
        int p = k;
        for (int i = k + 1; i < n; i++) if (std::fabs(a[i][k]) > std::fabs(a[p][k])) p = i;
        if (a[p][k] == 0) return false;
        std::swap(a[p], a[k]); std::swap(b[p], b[k]);
        for (int i = k + 1; i < n; i++) {
            const double f = a[i][k] / a[k][k];
            if (f == 0) continue;
            for (int j = k; j < n; j++) a[i][j] -= f * a[k][j];
            b[i] -= f * b[k];
        }
    }
    for (int k = n - 1; k >= 0; k--) { for (int j = k + 1; j < n; j++) b[k] -= a[k][j] * b[j]; b[k] /= a[k][k]; }
    return true;
}

} // namespace

IDEA(ring_on_harmonics, "r3-S4") {
    run.hooks.transient.replace(idea, [](Run& run) {
        const Circuit& c = run.circuit;
        const Vec start = run.history.front().x;
        run.hooks.transient.call = nullptr;
        run_transient(run, start);
        const std::vector<Point> path = run.published;
        const int n = c.unknowns, held = c.node_of[(int)run.option("node", 0)];
        const double level = .5 * c.sources[0].value;
        Vec rise;                                               // times at which the held node rises through the level
        for (size_t k = 1; k < path.size(); k++) {
            const double a = path[k - 1].x[held], b = path[k].x[held];
            if (a < level && b >= level) rise.push_back(path[k - 1].time + (level - a) / (b - a) * (path[k].time - path[k - 1].time));
        }
        if (rise.size() < 3) refuse("no oscillation");
        const double from = rise[rise.size() - 2], guess = rise.back() - from;
        auto along = [&](double t) {
            size_t k = 1;
            while (k + 1 < path.size() && path[k].time < t) k++;
            const double u = (t - path[k - 1].time) / (path[k].time - path[k - 1].time);
            Vec x = path[k - 1].x;
            for (size_t i = 0; i < x.size(); i++) x[i] += u * (path[k].x[i] - x[i]);
            return x;
        };
        Vec frequency;
        const Ints orders{4, 6, 8, 12, 16, 24, 32, 48};
        Ints rounds;
        for (int K : orders) {
            const int S = 2 * K + 1, size = n * S + 1;
            std::vector<Vec> D(S, Vec(S, 0));                   // d/dtheta on S even samples of one turn
            for (int i = 0; i < S; i++) for (int j = 0; j < S; j++) if (i != j) D[i][j] = .5 * ((i - j) % 2 ? -1. : 1.) / std::sin(M_PI * (i - j) / S);
            std::vector<Lane> lanes;
            for (int s = 0; s < S; s++) { lanes.push_back(run.make_lane()); lanes[s].x = along(from + guess * s / S); Stepper::evaluate_at(run, lanes[s]); }
            double omega = 2 * M_PI / guess;
            int round = 1;
            for (; round <= 60; round++) {
                std::vector<Vec> J(size, Vec(size, 0));
                Vec b(size, 0);
                for (int s = 0; s < S; s++) {
                    for (int u = 0; u < n; u++) {
                        const int row = s * n + u, node = c.node_of[u];
                        double turn = 0;
                        for (int m = 0; m < S; m++) turn += D[s][m] * (lanes[m].Q[node] + lanes[m].shift[node]);
                        b[row] = -(omega * turn + lanes[s].static_current[node]);
                        J[row][size - 1] = turn;
                        for (int p = c.pattern.row_start[node]; p < c.pattern.row_start[node + 1]; p++) {
                            const int v = c.unknown_of[c.pattern.column[p]];
                            if (v < 0) continue;
                            J[row][s * n + v] += lanes[s].G[p];
                            for (int m = 0; m < S; m++) J[row][m * n + v] += omega * D[s][m] * lanes[m].C[p];
                        }
                    }
                }
                J[size - 1][c.unknown_of[held]] = 1;            // the held node starts the turn at the level
                b[size - 1] = level - lanes[0].x[held];
                if (!solve_dense(J, b)) refuse("singular");
                double worst = 0, scale = 1;
                for (int k = 0; k + 1 < size; k++) worst = std::max(worst, std::fabs(b[k]));
                if (worst > .3) scale = .3 / worst;
                omega += scale * b[size - 1];
                for (int s = 0; s < S; s++) {
                    for (int u = 0; u < n; u++) lanes[s].x[c.node_of[u]] += scale * b[s * n + u];
                    Stepper::evaluate_at(run, lanes[s]);
                }
                if (worst < 1e-7) break;
            }
            frequency.push_back(round <= 60 ? omega / 2 / M_PI : 0);
            rounds.push_back(round);
        }
        auto& notes = run.count.notes;
        notes["frequency_GHz"] = frequency.back() * 1e-9;
        notes["frequency_of_the_transient_GHz"] = 1e-9 / guess;
        int enough = 999;
        for (int k = (int)orders.size() - 1; k >= 0; k--) { if (frequency[k] > 0 && std::fabs(frequency[k] / frequency.back() - 1) < .01) enough = orders[k]; else break; }
        notes["harmonics_for_1_percent"] = enough;
        for (size_t k = 0; k < orders.size(); k++) { notes["error_percent_at_" + std::to_string(orders[k])] = 100 * (frequency[k] / frequency.back() - 1); notes["newton_at_" + std::to_string(orders[k])] = rounds[k]; }
    });
}
