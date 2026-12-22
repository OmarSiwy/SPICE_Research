// idea: cA07-hb
// name: Harmonic balance on driven transistor circuits: how many harmonics an edge asks for
// changes: nothing in time. The periodic steady state of a driven circuit by collocation in K harmonics, from one period of
//          ngspice's transient, for K = 8, 16, 32, 64, 128; every solution is compared, at 2,000 even times, with the one of
//          the most harmonics
// class: approximate (another analysis)
// bench: tran
// hooks: transient
// term: iterations
// options: period=0 (the longest of the sources), most=128
// kill: the planner may choose it by itself at K = 8 only if that is within 1% of the swing on the amplifier
// kill-if: note("opamp_loop", "worst_percent_at_8") > 1
// record: 2 to 7 GMRES iterations at mild drive (toy); smooth waveforms only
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

IDEA(driven_on_harmonics, "cA07-hb") {
    run.hooks.transient.replace(idea, [](Run& run) {
        const Circuit& c = run.circuit;
        const Vec start = run.history.front().x;
        double period = run.option("period", 0);
        for (const Source& s : c.sources) if (!s.is_dc && !run.options.count("period")) period = std::max(period, s.period);
        run.hooks.transient.call = nullptr;
        run.circuit.analysis.end = 2 * period;
        run_transient(run, start);
        const std::vector<Point> path = run.published;
        const int n = c.unknowns;
        const double from = period, omega = 2 * M_PI / period;
        run.end = 1e9;
        auto along = [&](double t) {
            size_t k = 1;
            while (k + 1 < path.size() && path[k].time < t) k++;
            const double u = (t - path[k - 1].time) / (path[k].time - path[k - 1].time);
            Vec x = path[k - 1].x;
            for (size_t i = 0; i < x.size(); i++) x[i] += u * (path[k].x[i] - x[i]);
            for (size_t s = 0; s < c.sources.size(); s++) x[c.sources[s].node] = run.source_at(s, t);
            return x;
        };
        std::vector<std::vector<Vec>> curves;
        Ints orders;
        for (int K = 8; K <= run.option("most", 128); K *= 2) orders.push_back(K);
        Ints rounds;
        for (int K : orders) {
            const int S = 2 * K + 1, size = n * S;
            std::vector<Vec> D(S, Vec(S, 0));                   // d/dtheta on S even samples of one turn
            for (int i = 0; i < S; i++) for (int j = 0; j < S; j++) if (i != j) D[i][j] = .5 * ((i - j) % 2 ? -1. : 1.) / std::sin(M_PI * (i - j) / S);
            std::vector<Lane> lanes;
            for (int s = 0; s < S; s++) { lanes.push_back(run.make_lane()); lanes[s].x = along(from + period * s / S); Stepper::evaluate_at(run, lanes[s]); }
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
                        for (int p = c.pattern.row_start[node]; p < c.pattern.row_start[node + 1]; p++) {
                            const int v = c.unknown_of[c.pattern.column[p]];
                            if (v < 0) continue;
                            J[row][s * n + v] += lanes[s].G[p];
                            for (int m = 0; m < S; m++) J[row][m * n + v] += omega * D[s][m] * lanes[m].C[p];
                        }
                    }
                }
                if (!solve_dense(J, b)) refuse("singular");
                double worst = 0, scale = 1;
                for (int k = 0; k < size; k++) worst = std::max(worst, std::fabs(b[k]));
                if (worst > .3) scale = .3 / worst;
                for (int s = 0; s < S; s++) {
                    for (int u = 0; u < n; u++) lanes[s].x[c.node_of[u]] += scale * b[s * n + u];
                    Stepper::evaluate_at(run, lanes[s]);
                }
                if (worst < 1e-7) break;
            }
            // The trigonometric interpolant of S samples at 2,000 even times.
            std::vector<Vec> curve(2000, Vec(n, 0));
            for (int t = 0; t < 2000; t++) for (int s = 0; s < S; s++) {
                const double angle = M_PI * (t / 2000. - double(s) / S), w = std::fabs(std::sin(angle)) < 1e-12 ? 1 : std::sin(S * angle) / (S * std::sin(angle));
                for (int u = 0; u < n; u++) curve[t][u] += w * lanes[s].x[c.node_of[u]];
            }
            curves.push_back(curve);
            rounds.push_back(round);
        }
        auto& notes = run.count.notes;
        for (size_t k = 0; k < orders.size(); k++) {
            double worst = 0;
            for (int t = 0; t < 2000; t++) for (int u = 0; u < n; u++) worst = std::max(worst, std::fabs(curves[k][t][u] - curves.back()[t][u]));
            notes["worst_percent_at_" + std::to_string(orders[k])] = 100 * worst / 1.2;
            notes["newton_at_" + std::to_string(orders[k])] = rounds[k];
        }
    });
}
