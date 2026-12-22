// See stale.hpp.
#include "stale.hpp"
#include <algorithm>
#include <cmath>
#include <ctime>

bool stale_parts = true;
static double cpu() { if (!stale_parts) return 0; timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return t.tv_sec + 1e-9 * t.tv_nsec; }

StaleOptions StaleOptions::from(const Run& run, StaleOptions o) {
    o.single = run.option("single", o.single);
    o.inner = run.option("inner", o.inner);
    o.forcing = run.option("forcing", o.forcing);
    o.share = run.option("share", o.share);
    o.relative = run.option("relative", o.relative);
    // A stop named on the command line replaces the default one.
    o.volts = run.options.count("volts") ? run.option("volts", 0) : run.options.count("share") || run.options.count("inner") ? 0 : o.volts;
    if (run.options.count("dump")) o.dump = run.options.at("dump");
    o.dump_at = run.option("dump_at", o.dump_at);
    if (run.options.count("trace")) o.trace = run.options.at("trace");
    o.most = run.option("most", o.most);
    o.ratio = run.option("ratio", o.ratio);
    o.recycle = run.option("recycle", o.recycle);
    o.lump = run.option("lump", o.lump);
    o.incomplete = run.option("incomplete", o.incomplete);
    o.whole = run.option("whole", o.whole);
    o.whole_ratio = run.option("whole_ratio", o.whole_ratio);
    o.renew = run.option("renew", o.renew);
    o.inverted = run.option("inverted", o.inverted);
    o.cut = run.option("cut", o.cut);
    o.bits = run.option("bits", o.bits);
    o.drop = run.option("drop", o.drop);
    o.shelf = run.option("shelf", o.shelf);
    o.symmetric = run.option("symmetric", o.symmetric);
    o.same_a = run.option("same_a", o.same_a);
    if (run.options.count("order")) o.order = run.options.at("order");
    return o;
}

StaleOptions StaleOptions::device_free() { StaleOptions o; o.ratio = 1e9; o.shelf = 40; o.same_a = 1.1; o.most = 100; return o; }

struct Direction { Vec z, az, pz; };        // az and pz carry the row scaling of the solve they belong to

struct Held {
    bool exact = false;                     // `twice` holds a factor of a whole matrix: the fallback
    SparseFactor sparse;
    Fronts<float> single;
    Fronts<double> twice;
    Fronts<float, true> single_symmetric;
    Fronts<double, true> twice_symmetric;
    bool tired = false;
    Vec of;                                 // the matrix it was made of, kept for the trace
    double a = 0;                           // the coefficient of the formula it was made for
    double spent = 0;                       // since it was made, in solves, the factor included
    long solves = 0, used_at = 0;
    std::vector<Direction> kept;            // z and pz unscaled
};
// A thinned L U of a whole matrix, and the device-free matrices that the choice is made against, by their coefficient.
struct Whole { SparseLU factor; double a = 0, spent = 0; long solves = 0; bool tired = false; };
struct StaleSolver::State {
    std::vector<std::unique_ptr<Held>> shelf;
    long clock = 0;
    std::vector<Whole> wholes;
    std::vector<std::pair<double, Vec>> free;
};

StaleSolver::StaleSolver(Run& r, StaleOptions o) : run(r), options(std::move(o)), state(new State) {}
StaleSolver::~StaleSolver() = default;

void StaleSolver::analyse(const Rows& r, Counts& count) {
    rows = r;
    row_diagonal.assign(rows.n, -1);
    row_of.resize(rows.column.size());
    for (int i = 0; i < rows.n; i++) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) { row_of[p] = i; if (rows.column[p] == i) row_diagonal[i] = p; }
    count.analyses++;
    if (options.drop > 0) return;           // the values choose the pattern
    order = order_for(rows, options.order);
    if (options.incomplete > 0) return;
    plan.build(rows, order);
    count.notes["exact_pairs"] = plan.exact_pairs;
    count.notes["stored"] = plan.stored;
}

const Lane* StaleSolver::lane_of(const Vec& values) const {
    for (const Lane& lane : run.window) if (&lane.A == &values) return &lane;
    return nullptr;
}

void StaleSolver::squeeze(std::vector<float>& lower, Counts& count) const {
    double left = 0, all = 0;
    for (int s = 0; s < plan.count; s++) {
        const int k = plan.width[s], n = k + plan.border[s];
        for (int j = 0; j < k; j++) {
            float* l = &lower[plan.lower_at[s] + (size_t)j * n];
            for (int from = j + 1; from < n; from += 64) {
                const int to = std::min(n, from + 64);
                float largest = 0;
                for (int i = from; i < to; i++) largest = std::max(largest, std::fabs(l[i]));
                const float unit = options.bits ? largest / float((1 << (options.bits - 1)) - 1) : 0;
                for (int i = from; i < to; i++) {
                    if (std::fabs(l[i]) < options.cut) l[i] = 0;
                    else if (unit > 0) l[i] = std::nearbyint(l[i] / unit) * unit;
                    left += l[i] != 0;
                }
            }
            all += n - j - 1;
        }
    }
    count.notes["left"] = left / all;
}

void StaleSolver::thin(const Vec& held) {
    const int n = rows.n;
    entry_kept.assign(held.size(), -1);
    thinned = {};
    thinned.n = n;
    thinned.start.push_back(0);
    // Both entries of a pair must be small: the pattern stays symmetric. The columns of a row ascend.
    auto mirror = [&](int r, int c) { return int(std::lower_bound(&rows.column[rows.start[c]], &rows.column[rows.start[c + 1] - 1] + 1, r) - rows.column.data()); };
    for (int r = 0; r < n; r++) {
        for (int p = rows.start[r]; p < rows.start[r + 1]; p++) {
            const int c = rows.column[p], q = c == r ? p : mirror(r, c);
            const double size = std::max(std::fabs(held[p]), std::fabs(held[q]));
            if (c != r && size < options.drop * std::min(std::fabs(held[row_diagonal[r]]), std::fabs(held[row_diagonal[c]]))) continue;
            entry_kept[p] = thinned.column.size();
            thinned.column.push_back(c);
        }
        thinned.start.push_back(thinned.column.size());
    }
    plan.build(thinned, least_degree(thinned));
}

void StaleSolver::renew(const Lane* lane, const Vec& values, Counts& count, int place) {
    State& s = *state;
    if (place == (int)s.shelf.size()) s.shelf.push_back(std::make_unique<Held>());
    Held& h = *s.shelf[place];
    static Vec held;
    held_values(lane, values, held);
    if (!options.trace.empty() || !options.dump.empty()) h.of = held;
    if (options.drop > 0) {
        if (entry_kept.empty()) {
            thin(held);
            count.notes["exact_pairs"] = plan.exact_pairs;
            count.notes["stored"] = plan.stored;
            count.notes["kept"] = double(thinned.column.size()) / rows.column.size();
        }
        static Vec less;
        less.assign(thinned.column.size(), 0);
        for (size_t p = 0; p < held.size(); p++) if (entry_kept[p] >= 0) less[entry_kept[p]] += held[p]; else if (options.lump) less[entry_kept[row_diagonal[row_of[p]]]] += held[p];
        held.swap(less);
    }
    const double from = cpu();
    const bool good = options.incomplete > 0 ? h.sparse.factor(rows, held.data(), order, options.incomplete) : options.symmetric ? (options.single ? h.single_symmetric.factor(plan, held.data()) : h.twice_symmetric.factor(plan, held.data()))
                                        : (options.single ? h.single.factor(plan, held.data()) : h.twice.factor(plan, held.data()));
    count.notes["factor_s"] += cpu() - from;
    if (!good) refuse("the held factor is singular");
    if (options.cut > 0 || options.bits) {
        if (!options.symmetric || !options.single) refuse("cut and bits are for a symmetric factor in f32");
        squeeze(h.single_symmetric.lower, count);
    }
    h.exact = false;
    h.tired = false;
    h.a = lane ? lane->formula.a : 0;
    h.spent = options.ratio;
    h.solves = 0;
    h.kept.clear();
    count.factors++;
    if (options.incomplete > 0) {
        count.factor_pairs += (long)h.sparse.products;
        count.factor_entries += h.sparse.value.size();
        if (options.inverted > 0) { h.sparse.invert(options.inverted); count.notes["inverse_entries"] = h.sparse.inverse_value.size(); }
        count.notes["left"] = h.sparse.value.size();
        count.notes["levels"] = h.sparse.levels();
        return;
    }
    count.factor_pairs += (long)(options.symmetric ? plan.exact_pairs / 2 : plan.exact_pairs);
    count.factor_entries += options.symmetric ? plan.stored / 2 : plan.stored;
}

// The held factor failed this matrix. An exact f64 factor of the matrix itself takes its place on the shelf, and serves
// until a solve costs more than the mean, as any held factor does.
void StaleSolver::fall_back(const Lane* lane, const Vec& values, Counts& count, int place) {
    Held& h = *state->shelf[place];
    if (!whole.n) whole.build(rows, order_for(rows, options.order));
    const double from = cpu();
    if (!h.twice.factor(whole, values.data())) refuse("singular matrix");
    count.notes["factor_s"] += cpu() - from;
    count.notes["fallbacks"]++;
    h.exact = true;
    h.tired = false;
    h.a = lane ? lane->formula.a : 0;
    h.spent = options.ratio;
    h.solves = 0;
    h.kept.clear();
    count.factors++;
    count.factor_pairs += (long)whole.exact_pairs;
    count.factor_entries += whole.stored;
}

void StaleSolver::sweep(int place, double* y) const {
    const Held& h = *state->shelf[place];
    if (h.exact) h.twice.solve<1>(y);
    else if (options.incomplete > 0) h.sparse.solve(y);
    else if (options.symmetric) options.single ? h.single_symmetric.solve<1>(y) : h.twice_symmetric.solve<1>(y);
    else options.single ? h.single.solve<1>(y) : h.twice.solve<1>(y);
}

int StaleSolver::choose(const Lane* lane) const {
    int best = -1;
    double least = 1e300;
    for (size_t k = 0; k < state->shelf.size(); k++) {
        const double off = lane ? std::fabs(std::log(lane->formula.a / state->shelf[k]->a)) : 0;
        if (off < least) { least = off; best = k; }
    }
    return best >= 0 && options.same_a > 0 && least > std::log(options.same_a) ? -1 : best;
}

int StaleSolver::choose_whole(const Lane* lane, const Vec& values, Counts& count, bool now) {
    if (options.whole < 0 || !lane) return -1;
    State& s = *state;
    const double a = lane->formula.a;
    if (options.whole > 0 && !now) {
        const Vec* near = nullptr;
        for (auto& [of, v] : s.free) if (std::fabs(std::log(a / of)) < std::log(1.1)) near = &v;
        if (!near) { s.free.emplace_back(a, Vec()); held_values(lane, values, s.free.back().second); near = &s.free.back().second; }
        static Vec off;
        off.assign(rows.n, 0);
        for (size_t p = 0; p < values.size(); p++) off[row_of[p]] += std::fabs(values[p] - (*near)[p]);
        for (int i = 0; i < rows.n; i++) off[i] /= std::fabs((*near)[row_diagonal[i]]);
        std::nth_element(off.begin(), off.begin() + (size_t)(.99 * rows.n), off.end());
        if (off[(size_t)(.99 * rows.n)] <= options.whole) return -1;
    }
    int place = -1;
    for (size_t k = 0; k < s.wholes.size(); k++) if (std::fabs(std::log2(a / s.wholes[k].a)) <= .5) place = k;
    if (place < 0) { place = s.wholes.size(); s.wholes.emplace_back(); s.wholes[place].tired = true; }
    Whole& w = s.wholes[place];
    if (w.tired || now) {
        const double from = cpu();
        if (!w.factor.factor(rows, values.data(), order, options.incomplete)) {
            count.notes["whole_refused"]++;         // a pivot left the diagonal: the exact fallback is for that
            s.wholes.erase(s.wholes.begin() + place);
            return -1;
        }
        count.notes["factor_s"] += cpu() - from;
        w.a = a; w.spent = options.whole_ratio; w.solves = 0; w.tired = false;
        count.factors++;
        count.factor_pairs += (long)w.factor.products;
        count.factor_entries += w.factor.entries();
        count.notes["whole_factors"]++;
        count.notes["whole_entries"] = w.factor.entries();
    }
    return place;
}

bool StaleSolver::factor(const Vec& values, Vec& factor, Counts& count) {
    const Lane* lane = lane_of(values);
    State& s = *state;
    factor.assign(1, choose_whole(lane, values, count));       // what `solve` is told: a whole one, or -1
    if (factor[0] >= 0) return true;
    int place = choose(lane);
    if (place >= 0 && !s.shelf[place]->tired) return true;
    if (place < 0) {
        place = s.shelf.size();
        if (place == options.shelf) for (int k = place = 0; k < options.shelf; k++) if (s.shelf[k]->used_at < s.shelf[place]->used_at) place = k;
    }
    renew(lane, values, count, place);
    return true;
}

double StaleSolver::volts(const Lane& lane, int unknown) const { return run.tolerance.rel * std::fabs(lane.x[run.circuit.node_of[unknown]]) + run.tolerance.volt; }
double StaleSolver::leaves() const { return options.volts > 0 ? options.volts / run.tolerance.volt : options.share > 0 ? options.share : options.inner; }

// The first test `solve` would make if this lane's system came back unchanged, on its true residual: computed with the exact
// matrix, then one sweep of the held factor, or the residual's norm where that is what stops the solve.
double StaleSolver::left_over(const Lane& lane, Counts& count) const {
    if (lane.id != left_of) return 1e300;
    Vec z(rows.n);
    double sum = 0, worst = 0;
    for (int r = 0; r < rows.n; r++) {
        double t = left[r];
        for (int p = rows.start[r]; p < rows.start[r + 1]; p++) t -= lane.A[p] * last[rows.column[p]];
        z[r] = t;
        t /= std::fabs(lane.A[row_diagonal[r]]) * volts(lane, r);
        sum += t * t;
    }
    count.products++;
    count.product_entries += rows.column.size();
    count.vector_entries += rows.n;
    count.reductions++;
    if (options.volts <= 0 && options.share <= 0) return std::sqrt(sum) / options.inner;
    sweep(left_place, z.data());
    count.solves++;
    count.solve_entries += options.incomplete > 0 ? 2 * (long)state->shelf[left_place]->sparse.value.size() : plan.stored;
    for (int r = 0; r < rows.n; r++) worst = std::max(worst, std::fabs(z[r]) / (options.volts > 0 ? options.volts : options.share * volts(lane, r)));
    return worst;
}

static double dot(const double* a, const double* b, size_t n) {
    double t[16] = {};                      // sixteen sums, so that the loop fills vectors without reassociation
    size_t i = 0;
    for (; i + 16 <= n; i += 16) for (int k = 0; k < 16; k++) t[k] += a[i + k] * b[i + k];
    for (; i < n; i++) t[0] += a[i] * b[i];
    double sum = 0;
    for (double v : t) sum += v;
    return sum;
}
static double dot(const Vec& a, const Vec& b) { return dot(a.data(), b.data(), a.size()); }
static void add(double* y, double f, const double* x, size_t n) { for (size_t i = 0; i < n; i++) y[i] += f * x[i]; }
static void add(Vec& y, double f, const Vec& x) { add(y.data(), f, x.data(), y.size()); }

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

void StaleSolver::solve(const Vec& values, const Vec& chosen, Vec& y, Counts& count) {
    const int n = rows.n;
    const Lane* lane = lane_of(values);
    int whole = chosen.empty() ? -1 : (int)chosen[0];
    if (whole >= 0 && state->shelf.empty()) state->shelf.push_back(std::make_unique<Held>());
    const int place = std::max(0, choose(lane));
    Held& s = *state->shelf[place];
    if (whole < 0) s.used_at = ++state->clock;
    const double began = cpu();
    if (++solutions == options.dump_at && !options.dump.empty()) {
        FILE* f = std::fopen(options.dump.c_str(), "wb");
        const long header[3] = {n, (long)values.size(), 2};
        std::fwrite(header, 8, 3, f);
        std::fwrite(rows.start.data(), 4, n + 1, f);
        std::fwrite(rows.column.data(), 4, values.size(), f);
        for (const Vec* v : {(const Vec*)&s.of, &values}) { std::fwrite(v->data(), 8, v->size(), f); std::fwrite(y.data(), 8, n, f); }
        std::fclose(f);
    }
    static Vec scale, test;
    scale.assign(n, 1);
    test.assign(n, 1);
    for (int r = 0; r < n; r++) {
        const double diagonal = std::fabs(values[row_diagonal[r]]);
        const double volts = lane ? run.tolerance.rel * std::fabs(lane->x[run.circuit.node_of[r]]) + run.tolerance.volt : 1e-6;
        scale[r] = 1 / (diagonal * volts);
        test[r] = volts;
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
    count.reductions++;
    count.vector_entries += n;
    last.assign(n, 0);
    const bool by_update = options.volts > 0 || options.share > 0;
    const double goal = by_update ? 0 : std::max(options.inner, options.forcing * size);
    std::vector<Direction> space;
    space.reserve(s.kept.size() + options.most);
    auto join = [&](Direction&& d) {        // orthogonal to the space so far, then the residual's part along it leaves
        for (int pass = 0; pass < 2; pass++)
            for (const Direction& e : space) { const double f = dot(d.az, e.az); add(d.az, -f, e.az); add(d.z, -f, e.z); if (options.recycle) add(d.pz, -f, e.pz); }
        const double length = std::sqrt(dot(d.az, d.az));
        count.vector_entries += (8 * space.size() + 6) * n;
        count.reductions += space.empty() ? 1 : 3;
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
    if (old) count.notes["kept_directions"] += old;
    int used = 0, before = 0;       // directions on the factor in use, and on those given up
    bool fresh = false, renewed = false;
    long given = 0;                 // entries the given-up ones read
    auto entries_of = [&](int whole) { return (long)(whole >= 0 ? (long)state->wholes[whole].factor.entries() : options.inverted > 0 ? 2 * (long)s.sparse.inverse_value.size() : options.incomplete > 0 ? 2 * (long)s.sparse.value.size() : plan.stored); };   // a symmetric factor's entries are read twice
    if (options.recycle) {
        if (old) size = std::sqrt(dot(r, r));
        while (size > goal) {
            if (used == options.most) {
                if (fresh) refuse("no convergence on the matrix's own factor");
                fall_back(lane, values, count, place);
                fresh = true;
                before += used;
                given += used * entries_of(whole);
                used = 0;
                space.clear();
            }
            Direction d;
            d.z.resize(n);
            for (int i = 0; i < n; i++) d.z[i] = r[i] / scale[i];
            if (options.recycle) d.pz = r;
            const double from = cpu();
            sweep(place, d.z.data());
            count.notes["sweep_s"] += cpu() - from;
            if (by_update) {
                double worst = 0, reach = 1;            // the same stop as below: x holds the update so far
                if (options.relative) for (int i = 0; i < n; i++) reach = std::max(reach, std::fabs(x[i]) / test[i]);
                for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(d.z[i]) / (options.volts > 0 ? options.volts : options.share * reach * test[i]));
                count.reductions++;
                if (worst <= 1) { add(x, 1, d.z); last = d.z; used++; break; }
            }
            multiply(d.z, d.az);
            join(std::move(d));
            const double now = std::sqrt(dot(r, r));
            used++;
            if (!std::isfinite(now)) refuse("the held factor's solve is not finite");
            size = now;
        }
    } else {
        // GCR as GMRES keeps it: A Z = C R with C orthonormal, and x = Z y at the end. Z is what the f32 sweep gave.
        static std::vector<Vec> z, c;
        static Vec triangle, part;
        if ((int)z.size() < options.most) { z.resize(options.most); c.resize(options.most); }
        triangle.assign((size_t)options.most * options.most, 0);
        part.assign(options.most, 0);
        auto finish = [&](int k) {
            for (int i = k - 1; i >= 0; i--) {
                double t = part[i];
                for (int j = i + 1; j < k; j++) t -= triangle[(size_t)i * options.most + j] * part[j];
                part[i] = t / triangle[(size_t)i * options.most + i];
                add(x, part[i], z[i]);
            }
        };
        while (size > goal) {
            // A solve that has cost as much as a new thinned factor buys one, of this very matrix.
            if (options.renew > 0 && used == options.renew && !renewed && !fresh) {
                renewed = true;
                const int own = choose_whole(lane, values, count, true);
                if (own >= 0) {
                    finish(used);
                    std::fill(part.begin(), part.end(), 0);
                    std::fill(triangle.begin(), triangle.end(), 0);
                    count.notes["renewed"]++;
                    before += used;
                    given += used * entries_of(whole);
                    whole = own;
                    used = 0;
                }
            }
            if (used == options.most) {
                if (fresh) refuse("no convergence on the matrix's own factor");
                finish(used);
                std::fill(part.begin(), part.end(), 0);
                std::fill(triangle.begin(), triangle.end(), 0);
                fall_back(lane, values, count, place);
                before += used;
                given += used * entries_of(whole);
                if (whole >= 0) state->wholes[whole].tired = true;
                whole = -1;
                fresh = true;
                used = 0;
            }
            Vec &zk = z[used], &ck = c[used];
            zk.resize(n);
            for (int i = 0; i < n; i++) zk[i] = r[i] / scale[i];
            const double from = cpu();
            if (whole >= 0) state->wholes[whole].factor.solve(zk.data()); else sweep(place, zk.data());
            count.notes["sweep_s"] += cpu() - from;
            if (by_update) {
                double worst = 0, reach = 1;
                const double volts = options.volts, share = options.share;
                if (options.relative) {
                    // The update so far, x = Z y with y from the triangle, read at the nodes in units of Newton's test.
                    static Vec so_far, y;
                    so_far = x;           // what a factor given up has found counts too
                    y = part;
                    for (int i = used - 1; i >= 0; i--) {
                        for (int j = i + 1; j < used; j++) y[i] -= triangle[(size_t)i * options.most + j] * y[j];
                        y[i] /= triangle[(size_t)i * options.most + i];
                        add(so_far, y[i], z[i]);
                    }
                    for (int i = 0; i < n; i++) reach = std::max(reach, std::fabs(so_far[i]) / test[i]);
                }
                for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(zk[i]) / (volts > 0 ? volts : share * reach * test[i]));
                count.reductions++;
                count.vector_entries += (options.relative ? used + 2 : 1) * n;
                if (worst <= 1) { finish(used); used++; add(x, 1, zk); last = zk; break; }
            }
            const double product = cpu();
            multiply(zk, ck);
            const double orthogonal = cpu();
            count.notes["product_s"] += orthogonal - product;
            // Against all earlier ones, a piece of the vectors at a time, so that each piece stays in cache.
            double* column = &triangle[0];
            constexpr int piece = 2048;
            std::vector<double> f(used, 0);
            for (int at = 0; at < n; at += piece) { const int here = std::min(piece, n - at); for (int j = 0; j < used; j++) f[j] += dot(&ck[at], &c[j][at], here); }
            for (int at = 0; at < n; at += piece) { const int here = std::min(piece, n - at); for (int j = 0; j < used; j++) add(&ck[at], -f[j], &c[j][at], here); }
            for (int j = 0; j < used; j++) column[(size_t)j * options.most + used] = f[j];
            const double length = std::sqrt(dot(ck, ck));
            if (!(length > 0) || !std::isfinite(length)) refuse("the held factor's solve is not finite");
            column[(size_t)used * options.most + used] = length;
            for (double& v : ck) v /= length;
            part[used] = dot(r, ck);
            add(r, -part[used], ck);
            size = std::sqrt(dot(r, r));
            count.vector_entries += (4L * used + 7) * n;
            count.reductions += used ? 2 : 1;           // the products with the earlier ones at once; then length and part
            count.notes["orthogonal_s"] += cpu() - orthogonal;
            used++;
            if (size <= goal) finish(used);
        }
    }
    if (!options.trace.empty() && !s.of.empty()) {
        if (!traced) traced = std::fopen(options.trace.c_str(), "w");
        static Vec off;
        off.assign(n, 0);
        for (size_t p = 0; p < values.size(); p++) off[row_of[p]] += std::fabs(values[p] - s.of[p]);
        for (int i = 0; i < n; i++) off[i] /= std::fabs(s.of[row_diagonal[i]]);
        std::sort(off.begin(), off.end());
        std::fprintf(traced, "%.6g %d %d %.4g %.4g %.4g\n", lane ? lane->formula.a : 0, used + before, (int)fresh, off[n - 1], off[(size_t)(.99 * n)], off[(size_t)(.9 * n)]);
    }
    y = x;
    left.resize(n);
    for (int i = 0; i < n; i++) left[i] = r[i] / scale[i];
    left_of = lane && whole < 0 ? lane->id : -1;       // a thinned whole matrix is not on the shelf: what it left is not known
    left_place = place;
    count.solves += used + before;
    count.solve_entries += given + used * entries_of(whole);
    count.notes["directions"] += used + before;
    count.notes["solutions"]++;
    count.notes["most_directions"] = std::max(count.notes["most_directions"], (double)(used + before));

    // Renew when one more solve costs more than the mean since the factor was made, the factor included.
    if (whole >= 0) {
        Whole& w = state->wholes[whole];
        w.solves++;
        w.spent += used;
        if (used * (double)w.solves > w.spent) w.tired = true;
        count.notes["whole_solves"]++;
        count.notes["whole_sweeps"] += used;
        return;
    }
    s.solves++;
    s.spent += used;
    if (used * (double)s.solves > s.spent) s.tired = true;

    // Keep what (A - P) P^-1, seen in the space, maps onto itself most strongly: its dominant invariant subspace. (The
    // directions along which A and P differ most are its singular vectors; they are not invariant, and once projected out
    // they come back: recycle_check.cpp.)
    if (options.recycle && !fresh && (space.size() > old || space.size() > (size_t)options.recycle)) {
        const int m = space.size();
        std::vector<double> gap(m * m), low(m * m), v;
        for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) {
            double t = 0, b = 0;
            const Vec &pi = space[i].pz, &aj = space[j].az, &pj = space[j].pz;
            for (int q = 0; q < n; q++) { t += pi[q] * (aj[q] - pj[q]); b += pi[q] * pj[q]; }
            gap[i * m + j] = t;
            low[i * m + j] = b;
        }
        count.vector_entries += 2L * m * m * n;
        eigen(m, low, v);                   // low = V diag V'
        std::vector<double> root(m);
        double largest = 0;
        for (int i = 0; i < m; i++) largest = std::max(largest, low[i * m + i]);
        for (int i = 0; i < m; i++) root[i] = low[i * m + i] > 1e-12 * largest ? 1 / std::sqrt(low[i * m + i]) : 0;
        std::vector<double> half(m * m), both(m * m);
        for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) { double t = 0; for (int q = 0; q < m; q++) t += gap[i * m + q] * v[q * m + j]; half[i * m + j] = t * root[j]; }
        for (int i = 0; i < m; i++) for (int j = 0; j < m; j++) { double t = 0; for (int q = 0; q < m; q++) t += v[q * m + i] * half[q * m + j]; both[i * m + j] = t * root[i]; }
        const int keep = std::min(m, options.recycle);
        std::vector<double> w(m * keep);            // by columns; orthogonal iteration
        for (int k = 0; k < keep; k++) for (int i = 0; i < m; i++) w[k * m + i] = i == k ? 1 : 0.01 * std::cos(1.0 + i * 7 + k * 3);
        for (int turn = 0; turn < 40; turn++) {
            std::vector<double> to(m * keep, 0);
            for (int k = 0; k < keep; k++) for (int i = 0; i < m; i++) for (int q = 0; q < m; q++) to[k * m + i] += both[i * m + q] * w[k * m + q];
            for (int k = 0; k < keep; k++) {
                double* c = &to[k * m];
                const double before = std::sqrt(dot(c, c, m));
                for (int pass = 0; pass < 2; pass++) for (int e = 0; e < k; e++) add(c, -dot(c, &to[e * m], m), &to[e * m], m);
                const double length = std::sqrt(dot(c, c, m));
                if (length > 1e-10 * before && length > 0) for (int i = 0; i < m; i++) c[i] /= length;
                else std::fill(c, c + m, 0.);       // the space holds fewer than asked for
            }
            w = std::move(to);
        }
        std::vector<Direction> next(keep);
        for (size_t k = 0; k < next.size(); k++) {
            next[k].z.assign(n, 0);
            next[k].pz.assign(n, 0);
            for (int i = 0; i < m; i++) {
                double c = 0;
                for (int q = 0; q < m; q++) c += v[i * m + q] * root[q] * w[k * m + q];
                add(next[k].z, c, space[i].z);
                add(next[k].pz, c, space[i].pz);
            }
            for (int i = 0; i < n; i++) next[k].pz[i] /= scale[i];
        }
        next.erase(std::remove_if(next.begin(), next.end(), [](const Direction& d) { return dot(d.z, d.z) == 0; }), next.end());
        s.kept = std::move(next);
    }
    count.notes["krylov_s"] += cpu() - began;
}
