// See stale.hpp.
#include "stale.hpp"
#include <algorithm>
#include <cmath>
#include <ctime>

static double cpu() { timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }

StaleOptions StaleOptions::from(const Run& run) {
    StaleOptions o;
    o.single = run.option("single", o.single);
    o.inner = run.option("inner", o.inner);
    o.forcing = run.option("forcing", o.forcing);
    o.most = run.option("most", o.most);
    o.ratio = run.option("ratio", o.ratio);
    o.recycle = run.option("recycle", o.recycle);
    o.same_a = run.option("same_a", o.same_a);
    if (run.options.count("order")) o.order = run.options.at("order");
    return o;
}

struct Direction { Vec z, az, pz; };        // az and pz carry the row scaling of the solve they belong to

struct StaleSolver::State {
    Fronts<float> single;
    Fronts<double> twice;
    bool held = false, tired = false;
    double held_a = 0;
    double spent = 0;                       // since the factor was made, in solves, the factor included
    long solves = 0;
    std::vector<Direction> kept;            // z and pz unscaled
};

StaleSolver::StaleSolver(Run& r, StaleOptions o) : run(r), options(std::move(o)), state(new State) {}
StaleSolver::~StaleSolver() = default;

void StaleSolver::analyse(const Rows& r, Counts& count) {
    rows = r;
    plan.build(rows, order_for(rows, options.order));
    count.analyses++;
    count.notes["exact_pairs"] = plan.exact_pairs;
    count.notes["stored"] = plan.stored;
}

const Lane* StaleSolver::lane_of(const Vec& values) const {
    for (const Lane& lane : run.window) if (&lane.A == &values) return &lane;
    return nullptr;
}

void StaleSolver::renew(const Lane* lane, const Vec& values, Counts& count) {
    State& s = *state;
    static Vec held;
    held_values(lane, values, held);
    const double from = cpu();
    const bool good = options.single ? s.single.factor(plan, held.data()) : s.twice.factor(plan, held.data());
    count.notes["factor_s"] += cpu() - from;
    if (!good) refuse("the held factor is singular");
    s.held = true;
    s.tired = false;
    s.held_a = lane ? lane->formula.a : 0;
    s.spent = options.ratio;
    s.solves = 0;
    s.kept.clear();
    count.factors++;
    count.factor_pairs += (long)plan.exact_pairs;
    count.factor_entries += plan.stored;
}

bool StaleSolver::factor(const Vec& values, Vec&, Counts& count) {
    const Lane* lane = lane_of(values);
    State& s = *state;
    const double a = lane ? lane->formula.a : 0;
    const bool moved = options.same_a > 0 && s.held && (a > options.same_a * s.held_a || s.held_a > options.same_a * a);
    if (!s.held || s.tired || moved) renew(lane, values, count);
    return true;
}

static double dot(const Vec& a, const Vec& b) { double t = 0; const size_t n = a.size(); for (size_t i = 0; i < n; i++) t += a[i] * b[i]; return t; }
static void add(Vec& y, double f, const Vec& x) { const size_t n = y.size(); for (size_t i = 0; i < n; i++) y[i] += f * x[i]; }

// The eigenvectors of a small symmetric matrix by Jacobi's rotations, largest value first.
static void eigen(int n, std::vector<double>& a, std::vector<double>& v) {
    v.assign(n * n, 0);
    for (int i = 0; i < n; i++) v[i * n + i] = 1;
    for (int sweep = 0; sweep < 30; sweep++) {
        double off = 0, all = 0;
        for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) (i == j ? all : off) += a[i * n + j] * a[i * n + j];
        if (off <= 1e-20 * (all + off)) break;
        for (int p = 0; p < n; p++) for (int q = p + 1; q < n; q++) {
            if (a[p * n + q] == 0) continue;
            const double theta = (a[q * n + q] - a[p * n + p]) / (2 * a[p * n + q]);
            const double t = (theta >= 0 ? 1 : -1) / (std::fabs(theta) + std::sqrt(theta * theta + 1)), c = 1 / std::sqrt(t * t + 1), s = t * c;
            for (int k = 0; k < n; k++) { const double x = a[k * n + p], y = a[k * n + q]; a[k * n + p] = c * x - s * y; a[k * n + q] = s * x + c * y; }
            for (int k = 0; k < n; k++) { const double x = a[p * n + k], y = a[q * n + k]; a[p * n + k] = c * x - s * y; a[q * n + k] = s * x + c * y; }
            for (int k = 0; k < n; k++) { const double x = v[k * n + p], y = v[k * n + q]; v[k * n + p] = c * x - s * y; v[k * n + q] = s * x + c * y; }
        }
    }
}

void StaleSolver::solve(const Vec& values, const Vec&, Vec& y, Counts& count) {
    State& s = *state;
    const int n = rows.n;
    const Lane* lane = lane_of(values);
    const double began = cpu();
    static Vec scale;
    scale.assign(n, 1);
    for (int r = 0; r < n; r++) {
        double diagonal = 0;
        for (int p = rows.start[r]; p < rows.start[r + 1]; p++) if (rows.column[p] == r) diagonal = std::fabs(values[p]);
        const double volts = lane ? run.tolerance.rel * std::fabs(lane->x[run.circuit.node_of[r]]) + run.tolerance.volt : 1e-6;
        scale[r] = 1 / (diagonal * volts);
    }
    auto multiply = [&](const Vec& x, Vec& out) {
        out.resize(n);
        for (int r = 0; r < n; r++) { double t = 0; for (int p = rows.start[r]; p < rows.start[r + 1]; p++) t += values[p] * x[rows.column[p]]; out[r] = t * scale[r]; }
        count.products++;
        count.product_entries += values.size();
    };
    Vec r(n), x(n, 0);
    for (int i = 0; i < n; i++) r[i] = y[i] * scale[i];
    double size = std::sqrt(dot(r, r));
    const double goal = std::max(options.inner, options.forcing * size);
    std::vector<Direction> space;
    space.reserve(s.kept.size() + options.most);
    auto join = [&](Direction&& d) {        // orthogonal to the space so far, then the residual's part along it leaves
        for (int pass = 0; pass < 2; pass++)
            for (const Direction& e : space) { const double f = dot(d.az, e.az); add(d.az, -f, e.az); add(d.z, -f, e.z); if (options.recycle) add(d.pz, -f, e.pz); }
        const double length = std::sqrt(dot(d.az, d.az));
        count.vector_entries += (8 * space.size() + 6) * n;
        if (!(length > 0)) return;
        const double f = 1 / length;
        for (Vec* v : {&d.z, &d.az, &d.pz}) for (double& q : *v) q *= f;
        const double part = dot(r, d.az);
        add(r, -part, d.az);
        add(x, part, d.z);
        space.push_back(std::move(d));
    };
    if (size > goal) for (Direction& d : s.kept) {
        Direction again;
        again.z = d.z;
        again.pz = d.pz;
        for (int i = 0; i < n; i++) again.pz[i] *= scale[i];
        multiply(again.z, again.az);
        join(std::move(again));
    }
    const size_t old = space.size();
    if (old) size = std::sqrt(dot(r, r));
    int used = 0;
    bool fresh = false;
    while (size > goal) {
        if (used == options.most) {
            if (fresh) refuse("no convergence on the matrix's own factor");
            renew(lane, values, count);
            fresh = true;
            count.notes["given_up"]++;
            used = 0;
            space.clear();
        }
        Direction d;
        d.z.resize(n);
        for (int i = 0; i < n; i++) d.z[i] = r[i] / scale[i];
        if (options.recycle) d.pz = r;
        const double from = cpu();
        options.single ? s.single.solve<1>(d.z.data()) : s.twice.solve<1>(d.z.data());
        count.notes["sweep_s"] += cpu() - from;
        multiply(d.z, d.az);
        join(std::move(d));
        const double now = std::sqrt(dot(r, r));
        used++;
        if (!std::isfinite(now)) refuse("the held factor's solve is not finite");
        size = now;
    }
    y = x;
    count.solves += used;
    count.solve_entries += used * plan.stored;
    count.notes["directions"] += used;
    count.notes["solutions"]++;
    count.notes["most_directions"] = std::max(count.notes["most_directions"], (double)used);

    // Renew when one more solve costs more than the mean since the factor was made, the factor included.
    s.solves++;
    s.spent += used;
    if (used * (double)s.solves > s.spent) s.tired = true;

    // Keep the directions along which A and P differ most: the largest of |(A - P) z| over |P z| in the space.
    if (options.recycle && !fresh && (space.size() > old || space.size() > (size_t)options.recycle)) {
        const int m = space.size();
        std::vector<double> top(m * m), low(m * m), v, w;
        for (int i = 0; i < m; i++) for (int j = 0; j <= i; j++) {
            double t = 0, b = 0;
            const Vec &ai = space[i].az, &aj = space[j].az, &pi = space[i].pz, &pj = space[j].pz;
            for (int q = 0; q < n; q++) { t += (ai[q] - pi[q]) * (aj[q] - pj[q]); b += pi[q] * pj[q]; }
            top[i * m + j] = top[j * m + i] = t;
            low[i * m + j] = low[j * m + i] = b;
        }
        count.vector_entries += 3L * m * m / 2 * n;
        eigen(m, low, v);                   // low = V diag V'
        std::vector<double> root(m);
        double largest = 0;
        for (int i = 0; i < m; i++) largest = std::max(largest, low[i * m + i]);
        for (int i = 0; i < m; i++) root[i] = low[i * m + i] > 1e-12 * largest ? 1 / std::sqrt(low[i * m + i]) : 0;
        std::vector<double> half(m * m), both(m * m);
        for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) { double t = 0; for (int q = 0; q < m; q++) t += top[i * m + q] * v[q * m + j]; half[i * m + j] = t * root[j]; }
        for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) { double t = 0; for (int q = 0; q < m; q++) t += v[q * m + i] * half[q * m + j]; both[i * m + j] = t * root[i]; }
        eigen(m, both, w);
        Ints rank(m);
        for (int i = 0; i < m; i++) rank[i] = i;
        std::sort(rank.begin(), rank.end(), [&](int p, int q) { return both[p * m + p] > both[q * m + q]; });
        std::vector<Direction> next(std::min(m, options.recycle));
        for (size_t k = 0; k < next.size(); k++) {
            next[k].z.assign(n, 0);
            next[k].pz.assign(n, 0);
            for (int i = 0; i < m; i++) {
                double c = 0;
                for (int q = 0; q < m; q++) c += v[i * m + q] * root[q] * w[q * m + rank[k]];
                add(next[k].z, c, space[i].z);
                add(next[k].pz, c, space[i].pz);
            }
            for (int i = 0; i < n; i++) next[k].pz[i] /= scale[i];
        }
        s.kept = std::move(next);
    }
    count.notes["krylov_s"] += cpu() - began;
}
