// idea: r7c-wildfire
// name: A held solve that follows only the values that still matter
// changes: mx-incomplete's solve (GCR on the exact matrix behind a thinned device-free L D L', candidate A's stop) in which a sweep is a
//          fire: a node is lit only if what stands on it could move some voltage by more than `gate` of what the
//          largest one could, or by more than `floor` of the stop, whichever is more. What is not lit stays in the residual,
//          which is kept exactly, and is met again when it has become the largest. An unlit node's update is an exact zero, so
//          its transistors need no test, no new current and no stamp in the next iteration
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: solve_entries
//
// How much a residual can do. The held matrix is an M-matrix (wires, capacitances, mean conductances), so its inverse
// is positive and the largest entry of a column is its diagonal one: a current r at node j moves no voltage by more than r Z_jj.
// Z_jj is taken from the thinned inverse of L, once a factor.
//
// Outside: the wildfire step of incremental smoothing in robot mapping (iSAM2), the push form of personalised PageRank.
//
// options: gate=0.03, floor=0.1 (both 0: every node, the control); loose=1e-3, share=1e-5: candidate A's stop; incomplete=1e-3; near: none;
//          verify=0: 1 makes one whole sweep at the end of each solve, uncounted, and notes the largest update it would still make over the stop (`left_worst`, `left_over`)
// notes: entries of L, of A and of vectors read by the fires (`lit_*`) and what a whole solve of as many directions reads (`all_*`);
//        nodes lit in a solve, and transistors with a lit terminal, by iteration of the step (`moved_1`, `touched_1`, ...)
// kill: written before the first run, in research/round7/c-lines.md
#include "../engine/device_free.hpp"
#include <queue>

namespace {
struct Fire : LinearSolver {
    Run& run;
    DeviceFree free;
    Rows rows;
    Ints order;
    struct Kept { double a; SparseFactor factor; Vec reach; Ints back_start, back_row; std::vector<float> back_value; };    // reach: Z_jj by step; back: L by rows
    std::vector<Kept> shelf;
    double gate, down, hem, soft, inner, least, loose, share, cut;
    bool verify, weigh;
    std::vector<Ints> devices_at;

    Fire(Run& r) : run(r), free(r, StaleOptions::device_free()), gate(r.option("gate", .03)), down(r.option("down", .01)), hem(r.option("hem", .1)), soft(r.option("soft", 0)), inner(r.option("inner_goal", .05)), least(r.option("floor", .1)), loose(r.option("loose", 1e-3)), share(r.option("share", 1e-5)), cut(r.option("incomplete", 1e-3)), verify(r.option("verify", 0)), weigh(r.option("weigh", 1)) {}
    const char* name() const override { return "held factor, lit nodes only"; }
    int kind() const override { return 2; }
    double leaves() const override { return loose; }
    double left_over(const Lane&, Counts&) const override { return 1e300; }
    void analyse(const Rows& r, Counts& count) override { rows = r; order = order_for(rows, run.options.count("order") ? run.options.at("order") : ""); count.analyses++; }
    const Lane* lane_of(const Vec& values) const { for (const Lane& lane : run.window) if (&lane.A == &values) return &lane; return nullptr; }

    int find(double a) const { for (size_t k = 0; k < shelf.size(); k++) if (std::fabs(std::log(a / shelf[k].a)) <= std::log(1.1)) return k; return -1; }
    bool factor(const Vec& values, Vec&, Counts& count) override {
        const Lane* lane = lane_of(values);
        if (!lane) refuse("r7c-wildfire is for transients");
        if (find(lane->formula.a) >= 0) return true;
        Vec held;
        free.held_values(lane, values, held);
        if (shelf.size() == 40) shelf.erase(shelf.begin());
        shelf.emplace_back();
        Kept& k = shelf.back();
        k.a = lane->formula.a;
        if (!k.factor.factor(rows, held.data(), order, cut)) refuse("the held factor is singular");
        const int n = rows.n;
        k.factor.invert(cut);
        k.reach.assign(n, 0);
        for (int j = 0; j < n; j++) for (int p = k.factor.inverse_start[j]; p < k.factor.inverse_start[j + 1]; p++) k.reach[j] += double(k.factor.inverse_value[p]) * k.factor.inverse_value[p] * k.factor.inverse[k.factor.inverse_row[p]];
        count.notes["inverse_entries"] = k.factor.inverse_value.size();
        k.back_start.assign(n + 1, 0);
        for (int r : k.factor.row) k.back_start[r + 1]++;
        for (int r = 0; r < n; r++) k.back_start[r + 1] += k.back_start[r];
        k.back_row.resize(k.factor.row.size()); k.back_value.resize(k.factor.row.size());
        Ints next(k.back_start.begin(), k.back_start.end() - 1);
        for (int j = 0; j < n; j++) for (int p = k.factor.start[j]; p < k.factor.start[j + 1]; p++) { const int to = next[k.factor.row[p]]++; k.back_row[to] = j; k.back_value[to] = k.factor.value[p]; }
        count.factors++;
        count.factor_pairs += (long)k.factor.products;
        count.factor_entries += k.factor.value.size();
        count.notes["left"] = k.factor.value.size();
        return true;
    }

    // z = P^-1 r by the lit nodes alone; r and z by unknown, volts by step. Returns the entries read.
    long fire(const Kept& k, const Vec& r, const Vec& bears, double level, Vec& z) const {
        const int n = rows.n;
        static Vec w, v;
        w.assign(n, 0); v.assign(n, 0);
        long read = 0;
        for (int i = 0; i < n; i++) w[i] = r[order[i]];
        // A node owes only what it was handed; a small sum is dropped where it stands and stays in the residual.
        for (int j = 0; j < n; j++) {
            if (w[j] == 0 || std::fabs(w[j]) * k.reach[j] <= down * level * bears[order[j]]) { w[j] = 0; continue; }
            for (int p = k.factor.start[j]; p < k.factor.start[j + 1]; p++) w[k.factor.row[p]] -= k.factor.value[p] * w[j];
            read += k.factor.start[j + 1] - k.factor.start[j] + 1;
        }
        for (int j = n - 1; j >= 0; j--) {
            v[j] += w[j] * k.factor.inverse[j];
            if (v[j] == 0 || std::fabs(v[j]) <= hem * level * bears[order[j]]) { v[j] = 0; continue; }
            for (int p = k.back_start[j]; p < k.back_start[j + 1]; p++) v[k.back_row[p]] -= k.back_value[p] * v[j];
            read += k.back_start[j + 1] - k.back_start[j] + 1;
        }
        z.assign(n, 0);
        // What is handed out is the update less the level, never less than nothing: a hard edge between two nodes that a wire joins
        // would leave a current through the wire far above any that was there before.
        for (int j = 0; j < n; j++) { const double off = soft * level * bears[order[j]]; z[order[j]] = std::fabs(v[j]) > off ? v[j] - std::copysign(off, v[j]) : 0; }
        return read;
    }

    // Rounds. A fire at the level of the round chooses the lit set; inside it GCR solves the matrix's own block, the rest held still, down
    // to `inner` of where it began; then every row's residual takes the change. The set is fixed while the directions are
    // made, since a Krylov method behind a sweep that changes its mind stands still.
    template <class Stop> void solve_by_rounds(const Vec& values, const Kept& k, const Vec& test, const Vec& bears, const Vec& high, const Stop& stop_at, Vec& r, Vec& x, std::map<std::string, double>& note, Counts&, long& lit, long& product, long& vector, int& used, bool& done) const {
        const int n = rows.n;
        double share_of_bound = 1;
        std::vector<char> in(n);
        static Vec w;
        for (int round = 0; round < 60 && !done; round++) {
            double top = 0;
            for (int i = 0; i < n; i++) top = std::max(top, std::fabs(r[i]) * high[i] / bears[i]);
            const double stop = stop_at();
            double level = std::max(gate * share_of_bound * top, least * stop);
            Vec z;
            const auto size_of = [&](const Vec& v) { double most = 0; for (int i = 0; i < n; i++) most = std::max(most, std::fabs(v[i]) / test[i]); return most; };
            lit += fire(k, r, bears, level, z);
            double worst = size_of(z);
            if (worst <= stop && level > least * stop) { level = least * stop; lit += fire(k, r, bears, level, z); note["fires_again"]++; worst = size_of(z); }
            if (top > 0) share_of_bound = std::min(1., worst / top);
            note["rounds"]++;
            used++;
            if (worst <= stop) { for (int i = 0; i < n; i++) x[i] += z[i]; done = true; break; }
            Ints set;                                           // by step
            for (int j = 0; j < n; j++) if ((in[order[j]] = z[order[j]] != 0)) set.push_back(j);
            note["set"] += double(set.size()) / n;
            long columns = 0, matrix = 0;
            for (int j : set) { columns += k.factor.start[j + 1] - k.factor.start[j] + k.back_start[j + 1] - k.back_start[j] + 2; matrix += rows.start[order[j] + 1] - rows.start[order[j]]; }
            std::vector<Vec> Z, C;
            Vec own(r), change(n, 0);
            const double goal = std::max(inner * worst, least * stop);
            for (int turn = 0; turn < 40; turn++) {
                if (turn) {
                    w.assign(n, 0);
                    for (int j : set) w[j] = own[order[j]];
                    for (int j : set) for (int p = k.factor.start[j]; p < k.factor.start[j + 1]; p++) if (in[order[k.factor.row[p]]]) w[k.factor.row[p]] -= k.factor.value[p] * w[j];
                    for (int j : set) w[j] *= k.factor.inverse[j];
                    for (size_t q = set.size(); q-- > 0;) { const int j = set[q]; for (int p = k.back_start[j]; p < k.back_start[j + 1]; p++) if (in[order[k.back_row[p]]]) w[k.back_row[p]] -= k.back_value[p] * w[j]; }
                    z.assign(n, 0);
                    for (int j : set) z[order[j]] = w[j];
                    lit += columns; used++;
                    if (size_of(z) <= goal) { for (int j : set) change[order[j]] += z[order[j]]; break; }
                }
                Vec c(n, 0);
                for (int j : set) { const int i = order[j]; double t = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) t += values[p] * z[rows.column[p]]; c[i] = t * high[i] / bears[i]; }
                product += matrix;
                for (size_t q = 0; q < C.size(); q++) { double h = 0; for (int j : set) h += c[order[j]] * C[q][order[j]]; for (int j : set) { c[order[j]] -= h * C[q][order[j]]; z[order[j]] -= h * Z[q][order[j]]; } }
                double length = 0, along = 0;
                for (int j : set) length += c[order[j]] * c[order[j]];
                length = std::sqrt(length);
                if (!(length > 0) || !std::isfinite(length)) refuse("the lit solve broke down");
                for (int j : set) { const int i = order[j]; c[i] /= length; z[i] /= length; along += c[i] * own[i] * high[i] / bears[i]; }
                for (int j : set) { const int i = order[j]; own[i] -= along * c[i] * bears[i] / high[i]; change[i] += along * z[i]; }
                vector += (4 * C.size() + 5) * set.size();
                Z.push_back(std::move(z)); C.push_back(std::move(c));
            }
            for (int j : set) { const int i = order[j]; x[i] += change[i]; }
            for (int i = 0; i < n; i++) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) r[i] -= values[p] * change[rows.column[p]];
            product += matrix;
        }
    }

    void solve(const Vec& values, const Vec&, Vec& y, Counts& count) override {
        const Lane* lane = lane_of(values);
        const Kept& k = shelf[find(lane->formula.a)];
        const int n = rows.n, most = 100;
        auto& note = count.notes;
        static Vec scale, test, r, x, high;
        scale.assign(n, 0); test.assign(n, 0); x.assign(n, 0); high.assign(n, 0);
        r = y;
        for (int i = 0; i < n; i++) {
            for (int p = rows.start[i]; p < rows.start[i + 1]; p++) if (rows.column[p] == i) scale[i] += values[p];
            test[i] = run.tolerance.rel * std::fabs(lane->x[run.circuit.node_of[i]]) + run.tolerance.volt;
            scale[i] = 1 / (std::fabs(scale[i]) * test[i]);
        }
        for (int i = 0; i < n; i++) high[order[i]] = k.reach[i];
        // What a node may be off by is not its own tolerance: a net at 1.2 V beside one at 0 V, whose tolerance is a thousand times
        // smaller, hands its error on by the coupling between them. The least tolerance over the paths, a few edges long.
        static Vec bears, before;
        bears = test;
        for (int turn = 0; turn < 3; turn++) {
            before = bears;
            for (int i = 0; i < n; i++) for (int p = rows.start[i]; p < rows.start[i + 1]; p++) { const int j = rows.column[p]; if (j != i && values[p] != 0) bears[j] = std::min(bears[j], before[i] / (std::fabs(values[p]) * scale[i] * test[i])); }
        }
        // Directions are weighed by what a residual can do to a voltage, not by its own row's diagonal: the many small ones that
        // stay unlit would else outweigh the lit ones, and the solve stands still.
        if (weigh) for (int i = 0; i < n; i++) scale[i] = high[i] / bears[i];
        std::vector<Vec> Z, C;
        std::vector<long> width;                                // how many places of C are not zero
        const long L = k.factor.value.size(), whole = 2 * (L + n);
        long lit = 0, product = 0, vector = 0;
        int used = 0;
        bool done = false;
        double share_of_bound = 1;                              // what the last fire reached over what the bound allowed
        const auto stop_at = [&] { double far = 1; for (int i = 0; i < n; i++) far = std::max(far, std::fabs(x[i]) / test[i]); return std::max(share * far, far > 3 ? loose : 0.); };
        if (gate > 0) solve_by_rounds(values, k, test, bears, high, stop_at, r, x, note, count, lit, product, vector, used, done);
        else for (; used < most && !done; used++) {
            double top = 0;
            for (int i = 0; i < n; i++) top = std::max(top, std::fabs(r[i]) * high[i] / bears[i]);
            const double stop = stop_at();
            double level = std::max(gate * share_of_bound * top, least * stop);
            Vec z, c(n, 0);
            lit += fire(k, r, bears, level, z);
            double worst = 0;
            for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(z[i]) / test[i]);
            if (gate == 0 && least == 0) {                      // the control: what a fire that knew the answer would read
                for (int e = 0; e < 4; e++) {
                    const double part[4] = {.1 * stop, stop, std::max(stop, .03 * worst), std::max(.1 * stop, .1 * worst)};
                    long would = 0;
                    for (int j = 0; j < n; j++) if (std::fabs(z[order[j]]) > part[e] * (e == 1 ? test : bears)[order[j]]) would += k.back_start[j + 1] - k.back_start[j] + k.factor.start[j + 1] - k.factor.start[j] + 2;
                    note["would_" + std::to_string(e) + "_" + std::to_string(std::min(lane->iterations + (lane->iterations == 0), 4))] += double(would) / whole;
                }
                note["fires_" + std::to_string(std::min(lane->iterations + (lane->iterations == 0), 4))]++;
            }
            if (worst <= stop && level > least * stop) {        // nothing lit at this level: once more down to the floor
                level = least * stop;
                lit += fire(k, r, bears, level, z);
                note["fires_again"]++;
                for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(z[i]) / test[i]);
            }
            if (top > 0) share_of_bound = std::min(1., worst / top);
            if (worst <= stop) { for (int i = 0; i < n; i++) x[i] += z[i]; done = true; continue; }
            for (int i = 0; i < n; i++) if (z[i] != 0) { product += rows.start[i + 1] - rows.start[i]; }
            for (int i = 0; i < n; i++) { double t = 0; for (int p = rows.start[i]; p < rows.start[i + 1]; p++) t += values[p] * z[rows.column[p]]; c[i] = t * scale[i]; }
            // Both follow the combination, so that x is kept up as it goes.
            for (size_t j = 0; j < C.size(); j++) { double h = 0; for (int i = 0; i < n; i++) h += c[i] * C[j][i]; if (h == 0) continue; for (int i = 0; i < n; i++) { c[i] -= h * C[j][i]; z[i] -= h * Z[j][i]; } }
            double length = 0, along = 0;
            for (int i = 0; i < n; i++) length += c[i] * c[i];
            length = std::sqrt(length);
            if (!(length > 0) || !std::isfinite(length)) refuse("the lit solve broke down");
            for (int i = 0; i < n; i++) { c[i] /= length; z[i] /= length; along += c[i] * r[i] * scale[i]; }
            for (int i = 0; i < n; i++) { r[i] -= along * c[i] / scale[i]; x[i] += along * z[i]; }
            long here = 0;
            for (int i = 0; i < n; i++) here += c[i] != 0;
            for (long w : width) vector += 2 * std::min(w, here) + 2 * w;
            vector += 5 * here;
            width.push_back(here);
            Z.push_back(std::move(z)); C.push_back(std::move(c));
        }
        if (!done) refuse("the lit solve did not end");
        if (verify) {
            // What a whole sweep of the residual that is left would still move. The last z was added and its product never made: leave it out of both.
            Vec z;
            fire(k, r, bears, 0, z);
            double worst = 0;
            for (int i = 0; i < n; i++) worst = std::max(worst, std::fabs(z[i]) / test[i]);
            worst /= stop_at();
            note["left_worst"] = std::max(note["left_worst"], worst);
            note["left_over"] += worst > 1; note["left_over_3"] += worst > 3;
        }
        y = x;
        count.solves += used;
        count.solve_entries += lit;
        count.products += used - 1;
        count.product_entries += product;
        count.vector_entries += vector;
        count.reductions += 2 * used;
        note["directions"] += used;
        note["solutions"]++;
        note["most_directions"] = std::max(note["most_directions"], double(used));
        note["lit_L"] += lit; note["lit_A"] += product; note["lit_vector"] += vector;
        const double A = rows.column.size();
        note["all_L"] += double(whole) * used; note["all_A"] += A * (used - 1);
        for (int j = 0; j < used - 1; j++) note["all_vector"] += (4. * j + 5) * n;

        const Circuit& c = run.circuit;
        long moved = 0, touched = 0;
        for (int i = 0; i < n; i++) moved += x[i] != 0;
        for (const Device& d : c.devices) { bool any = false; for (int q = 0; q < 4; q++) if (c.unknown_of[d.node[q]] >= 0) any |= x[c.unknown_of[d.node[q]]] != 0; touched += any; }
        const std::string at = std::to_string(std::min(lane->iterations + (lane->iterations == 0), 4));
        note["moved_" + at] += double(moved) / n; note["touched_" + at] += double(touched) / c.devices.size(); note["solves_" + at]++;
    }
};
}

IDEA(wildfire, "r7c-wildfire") { run.install_solver(idea, std::make_shared<Fire>(run)); }
