// idea: r7c-rate
// name: Solve no further than the next round will undo: the linear stop from the last step's own rounds
// changes: mx-incomplete's solve (GCR on the exact matrix behind a thinned device-free L D L') with another stop. Newton's rounds of one
//          step look like those of the step before: updates of 300, 5 and 0.02 tests, say. What a solve leaves unsolved is met by the
//          next round, so round k stops at `rate` times the update that round k + 1 made in the last steps, where that is looser than candidate A's
//          stop. A round that may be the step's last keeps candidate A's stop: its own update says whether it may (under 3 tests)
// class: tolerance
// bench: tran
// hooks: the linear solver, accept (wraps, to read the updates)
// term: solves
//
// Outside: rate control in video encoders, which spends bits by what the last frame of the same kind took. Inexact Newton (Eisenstat and Walker)
// ties the stop to the residual that was; this ties it to the update that will be, read from the step before.
//
// options: rate=0.03 (0: candidate A's stop, the control); loose=1e-3, share=1e-5, incomplete=1e-3: candidate A's.
//          A second thing tried in the same solver, off by default: after each sweep an exact solve of the few rows on which
//          the matrix has left the held one, in small dense clusters (reflexes: the spinal cord answers first). far=1e9: a row is patched where
//          the entries of A - P sum to more than this share of its diagonal; grow=0: 1 takes the rows joined to those too; twice=0: 1 patches before
//          the sweep as well; largest=64: rows of a cluster at most
// notes: directions, directions_1 .. _4 and solves_1 .. _4 by round of the step; looser (solves stopped by the rate); patch_rows, patch_clusters, patch_largest,
//        patch_factor (products), patch_sweep (entries read), patch_products (entries of A read for the patched columns)
// kill: written before the first run on a runner, in research/round7/c-lines.md
#include "../engine/device_free.hpp"

namespace {
struct Patches {
    Ints row, start;                    // the rows, cluster after cluster
    std::vector<Vec> lower;             // dense L U by rows, no pivoting: the diagonal rules a transistor's block with capacitances on it
    double products = 0, entries = 0;
    int largest = 0;
    void solve(const Vec& r, Vec& z) const {        // z += block^-1 r on the rows
        Vec y;
        for (size_t c = 0; c + 1 < start.size(); c++) {
            const int m = start[c + 1] - start[c];
            const Vec& a = lower[c];
            y.resize(m);
            for (int i = 0; i < m; i++) { double t = r[row[start[c] + i]]; for (int j = 0; j < i; j++) t -= a[i * m + j] * y[j]; y[i] = t; }
            for (int i = m - 1; i >= 0; i--) { double t = y[i]; for (int j = i + 1; j < m; j++) t -= a[i * m + j] * y[j]; y[i] = t / a[i * m + i]; }
            for (int i = 0; i < m; i++) z[row[start[c] + i]] += y[i];
        }
    }
};

// The largest update of each round, in Newton's tests, for the last two accepted steps.
struct Rounds { double now[8] = {}, one[8] = {}, two[8] = {}; };

struct Patched : LinearSolver {
    std::shared_ptr<Rounds> rounds;
    double rate;
    Run& run;
    DeviceFree free;
    Rows rows;
    Ints order, diagonal;
    struct Kept { double a; Vec held; SparseFactor factor; };
    std::vector<Kept> shelf;
    double loose, share, cut, far;
    bool grow, twice;
    int largest;

    Patched(Run& r, std::shared_ptr<Rounds> of) : rounds(std::move(of)), rate(r.option("rate", .03)), run(r), free(r, StaleOptions::device_free()), loose(r.option("loose", 1e-3)), share(r.option("share", 1e-5)), cut(r.option("incomplete", 1e-3)), far(r.option("far", 1e9)), grow(r.option("grow", 0)), twice(r.option("twice", 0)), largest(r.option("largest", 64)) {}
    const char* name() const override { return "held factor and patches"; }
    int kind() const override { return 2; }
    double leaves() const override { return loose; }
    double left_over(const Lane&, Counts&) const override { return 1e300; }
    void analyse(const Rows& r, Counts& count) override {
        rows = r;
        order = order_for(rows, run.options.count("order") ? run.options.at("order") : "");
        diagonal.assign(rows.n, -1);
        for (int i = 0; i < rows.n; i++) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) if (rows.column[p] == i) diagonal[i] = p;
        count.analyses++;
    }
    const Lane* lane_of(const Vec& values) const { for (const Lane& lane : run.window) if (&lane.A == &values) return &lane; return nullptr; }
    int find(double a) const { for (size_t k = 0; k < shelf.size(); k++) if (std::fabs(std::log(a / shelf[k].a)) <= std::log(1.1)) return k; return -1; }

    bool factor(const Vec& values, Vec&, Counts& count) override {
        const Lane* lane = lane_of(values);
        if (!lane) refuse("r7c-patch is for transients");
        if (find(lane->formula.a) >= 0) return true;
        if (shelf.size() == 40) shelf.erase(shelf.begin());
        shelf.emplace_back();
        Kept& k = shelf.back();
        k.a = lane->formula.a;
        free.held_values(lane, values, k.held);
        if (!k.factor.factor(rows, k.held.data(), order, cut)) refuse("the held factor is singular");
        count.factors++;
        count.factor_pairs += (long)k.factor.products;
        count.factor_entries += k.factor.value.size();
        count.notes["left"] = k.factor.value.size();
        return true;
    }

    void choose(const Vec& values, const Kept& k, Patches& patch) const {
        const int n = rows.n;
        std::vector<char> in(n, 0);
        for (int i = 0; i < n; i++) { double off = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) off += std::fabs(values[p] - k.held[p]); in[i] = off > far * std::fabs(k.held[diagonal[i]]); }
        const auto joined = [&](int i, int p) { return rows.column[p] != i && std::fabs(values[p]) > .05 * std::min(std::fabs(values[diagonal[i]]), std::fabs(values[diagonal[rows.column[p]]])); };
        if (grow) { std::vector<char> more(in); for (int i = 0; i < n; i++) if (in[i]) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) if (joined(i, p)) more[rows.column[p]] = 1; in.swap(more); }
        patch.start.assign(1, 0);
        std::vector<char> seen(n, 0);
        for (int s = 0; s < n; s++) {
            if (!in[s] || seen[s]) continue;
            const size_t from = patch.row.size();
            patch.row.push_back(s); seen[s] = 1;
            for (size_t q = from; q < patch.row.size(); q++) {
                const int i = patch.row[q];
                for (int p = rows.start[i]; p < rows.start[i + 1] && patch.row.size() - from < (size_t)largest; p++) { const int j = rows.column[p]; if (in[j] && !seen[j] && joined(i, p)) { seen[j] = 1; patch.row.push_back(j); } }
            }
            const int m = patch.row.size() - from;
            Vec a(m * m, 0);
            std::vector<std::pair<int, int>> place;
            for (int i = 0; i < m; i++) place.push_back({patch.row[from + i], i});
            std::sort(place.begin(), place.end());
            for (int i = 0; i < m; i++) for (int r = patch.row[from + i], p = rows.start[r]; p < rows.start[r + 1]; p++) { auto at = std::lower_bound(place.begin(), place.end(), std::make_pair(rows.column[p], 0)); if (at != place.end() && at->first == rows.column[p]) a[i * m + at->second] = values[p]; }
            for (int j = 0; j < m; j++) for (int i = j + 1; i < m; i++) { const double f = a[i * m + j] /= a[j * m + j]; if (f != 0) for (int q = j + 1; q < m; q++) a[i * m + q] -= f * a[j * m + q]; }
            patch.products += m * double(m) * m / 3; patch.entries += m * m; patch.largest = std::max(patch.largest, m);
            patch.lower.push_back(std::move(a));
            patch.start.push_back(patch.row.size());
        }
    }

    void solve(const Vec& values, const Vec&, Vec& y, Counts& count) override {
        const Lane* lane = lane_of(values);
        const Kept& k = shelf[find(lane->formula.a)];
        const int n = rows.n, most = 100;
        auto& note = count.notes;
        Patches patch;
        if (far < 1e8) choose(values, k, patch);
        long columns = 0;
        for (int i : patch.row) columns += rows.start[i + 1] - rows.start[i];
        Vec scale(n), test(n), r(y), x(n, 0), left(n);
        for (int i = 0; i < n; i++) { test[i] = run.tolerance.rel * std::fabs(lane->x[run.circuit.node_of[i]]) + run.tolerance.volt; scale[i] = 1 / (std::fabs(values[diagonal[i]]) * test[i]); }
        std::vector<Vec> Z, C;
        int used = 0;
        bool done = false;
        const int next = std::min(std::max(lane->iterations, 1) + 1, 7);
        const double ahead = std::min(rounds->one[next], rounds->two[next]);
        for (; used < most && !done; used++) {
            double reach = 1, worst = 0;
            for (int i = 0; i < n; i++) reach = std::max(reach, std::fabs(x[i]) / test[i]);
            const double usual = std::max(share * reach, reach > 3 ? loose : 0.), stop = reach > 3 ? std::max(usual, rate * ahead) : usual;
            Vec z(n, 0), c(n);
            const auto rest_of_rows = [&] { left = r; for (int i : patch.row) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) left[i] -= values[p] * z[rows.column[p]]; };
            if (twice && !patch.row.empty()) {
                patch.solve(r, z);                      // then the residual of every row that a patched column reaches (the pattern is symmetric)
                left = r;
                for (int j : patch.row) for (int p = rows.start[j]; p < rows.start[j + 1]; p++) { const int i = rows.column[p]; const int q = std::lower_bound(&rows.column[rows.start[i]], &rows.column[rows.start[i + 1] - 1] + 1, j) - rows.column.data(); left[i] -= values[q] * z[j]; }
                Vec s(left);
                k.factor.solve(s.data());
                for (int i = 0; i < n; i++) z[i] += s[i];
                note["patch_products"] += columns;
            } else { z = r; k.factor.solve(z.data()); }
            if (!patch.row.empty()) { rest_of_rows(); patch.solve(left, z); note["patch_products"] += columns; note["patch_sweep"] += (1 + twice) * patch.entries; }
            for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(z[i]) / test[i]);
            if (worst <= stop) { note["looser"] += stop > usual; for (int i = 0; i < n; i++) x[i] += z[i]; done = true; continue; }
            for (int i = 0; i < n; i++) { double t = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) t += values[p] * z[rows.column[p]]; c[i] = t * scale[i]; }
            for (size_t j = 0; j < C.size(); j++) { double h = 0; for (int i = 0; i < n; i++) h += c[i] * C[j][i]; for (int i = 0; i < n; i++) { c[i] -= h * C[j][i]; z[i] -= h * Z[j][i]; } }
            double length = 0, along = 0;
            for (int i = 0; i < n; i++) length += c[i] * c[i];
            length = std::sqrt(length);
            if (!(length > 0) || !std::isfinite(length)) refuse("the patched solve broke down");
            for (int i = 0; i < n; i++) { c[i] /= length; z[i] /= length; along += c[i] * r[i] * scale[i]; }
            for (int i = 0; i < n; i++) { r[i] -= along * c[i] / scale[i]; x[i] += along * z[i]; }
            count.vector_entries += (4 * C.size() + 5) * n;
            Z.push_back(std::move(z)); C.push_back(std::move(c));
        }
        if (!done) refuse("the patched solve did not end");
        y = x;
        count.solves += used;
        count.solve_entries += used * 2 * (long)k.factor.value.size();
        count.products += used - 1;
        count.product_entries += (used - 1) * (long)rows.column.size();
        count.reductions += 2 * used;
        const std::string at = std::to_string(std::min(std::max(lane->iterations, 1), 4));
        note["directions"] += used; note["directions_" + at] += used; note["solves_" + at]++;
        note["solutions"]++;
        note["most_directions"] = std::max(note["most_directions"], double(used));
        note["patch_rows"] += double(patch.row.size()) / n; note["patch_clusters"] += double(patch.lower.size()); note["patch_factor"] += patch.products;
        note["patch_largest"] = std::max(note["patch_largest"], double(patch.largest));
    }
};
}

IDEA(rate, "r7c-rate") {
    auto rounds = std::make_shared<Rounds>();
    run.install_solver(idea, std::make_shared<Patched>(run, rounds));
    run.hooks.accept.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            Rounds& r = *rounds;
            const double worst = lane.worst;
            const int at = std::min(std::max(lane.iterations, 1), 7);
            const Answer answer = inner(run, lane);
            r.now[at] = worst;
            if (answer == Answer::accept) { std::copy(r.one, r.one + 8, r.two); std::copy(r.now, r.now + 8, r.one); std::fill(r.now, r.now + 8, 0); }
            return answer;
        };
    });
}
