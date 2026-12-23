// Is the recycling of stale.cpp a sound projection? A small dense case with an answer known by hand.
//
// P is held; every matrix is A = P + U V' with U V' of rank 3. A P^-1 is the identity but for three dimensions, so a solve
// from nothing takes at most 4 directions and the one that shows it is done. Once 3 directions that span those dimensions are
// kept, what is left of the operator is the identity: one direction, and the one that shows it.
#include "../../testbed/engine/stale.hpp"
#include <cmath>
#include <random>

int main() {
    const int n = 60, rank = 3;
    Rows rows;
    rows.n = n;
    for (int r = 0; r <= n; r++) rows.start.push_back(r * n);
    for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) rows.column.push_back(c);
    std::mt19937 random(3);
    std::normal_distribution<double> normal;
    Vec p(n * n), u(n * rank), v(n * rank);
    for (double& x : p) x = 0.1 * normal(random) / std::sqrt(n);
    for (int i = 0; i < n; i++) p[i * n + i] += 1;
    for (Vec* m : {&u, &v}) for (double& x : *m) x = normal(random) / std::sqrt(n);
    for (int keep : {0, 3, 6}) for (bool single : {false, true}) {
        Run run;
        StaleOptions o;
        o.recycle = keep; o.single = single; o.ratio = 1e9; o.volts = 1e-12; o.most = 40;
        StaleSolver solver(run, o);
        Counts count;
        solver.analyse(rows, count);
        Vec none;
        solver.factor(p, none, count);
        std::printf("keep %d, held in %s:", keep, single ? "f32" : "f64");
        double off = 0;
        for (int k = 0; k < 5; k++) {
            Vec a = p, x(n), b(n);
            for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) for (int q = 0; q < rank; q++) a[r * n + c] += (3 + 0.5 * k) * u[r * rank + q] * v[c * rank + q];   // the same three dimensions, other sizes
            for (double& value : x) value = normal(random);
            for (int r = 0; r < n; r++) for (int c = 0; c < n; c++) b[r] += a[r * n + c] * x[c];
            const long before = count.solves;
            solver.solve(a, none, b, count);
            for (int r = 0; r < n; r++) off = std::max(off, std::fabs(b[r] - x[r]));
            std::printf(" %ld", count.solves - before);
        }
        std::printf(" sweeps a solve, answers off by %.1e\n", off);
    }
}
