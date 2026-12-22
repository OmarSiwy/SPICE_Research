// idea: mx-window
// name: A window of steps on thinned held inverses
// changes: r5w-W's coupled system is solved for all its steps by GMRES. Each step is held by the device-free matrix of its
//          own length, as a thinned inverse (mx-inverse); the coupling in time is exact in the Krylov product. walk=0: the
//          preconditioner leaves it out, so that one application serves all steps at once. walk=1: it is walked, step after
//          step, inside the preconditioner
// class: no worse (with ce-publish)
// bench: tran
// hooks: couple, the linear solver
// term: rounds
// options: width of r5w-W; walk=0, inverted=3e-2 (0: the triangular sweeps), incomplete=1e-3, stop=1e-3 (share of the first
//          residual, as in cg-couple), most=400
// kill: with ce-publish, on digital_pll, no form (walk 0 or 1, width 8 or 16) prices its linear part under 40 ms on 16 cores
//       with Newton's rounds within 5% of the exact window's and the added error inside its limit.
//       The price, fixed here: runs x W steps of e held entries, m applications a round on the mean, B = 0.92 us a barrier;
//         all at once: 2 e 0.84 ns f / 16 + 2 B  +  16.4 us W / 16  +  1.4 us (m / 2) W / 16 + 3 B,   f = 2.8 (W = 8), 5.2 (16)
//         walked:      W (2 e 0.84 ns / 16 + 2 B + 8.2 us / 16 + B)  +  16.4 us W / 16  +  1.4 us (m / 2) W / 16 + 3 B
//       (measured on one EPYC 9654: 0.84 ns an entry and f, 16.4 us a product and 1.4 us an earlier direction of digital_pll)
// record: cg-couple by=block, width 32: 44 rounds and 956 applications on digital_pll, 44 and 366 on caravel_clocking
//
// The recursion of charges and currents through a window is cg-couple's (branch c-card).
#include "../engine/device_free.hpp"
#include "../engine/sparse_factor.hpp"
#include <map>

namespace {

struct Nothing : LinearSolver {             // the window needs no factor of its own matrices
    const char* name() const override { return "held inverses for a window"; }
    void analyse(const Rows&, Counts&) override {}
    bool factor(const Vec&, Vec&, Counts&) override { return true; }
    void solve(const Vec&, const Vec&, Vec&, Counts&) override { refuse("mx-window solves whole windows only"); }
};

double dot(const Vec& a, const Vec& b) { double t = 0; for (size_t i = 0; i < a.size(); i++) t += a[i] * b[i]; return t; }

struct Window {
    Run& run;
    const Rows& rows;
    const int n, width;
    std::vector<Vec> G, C;                  // each step's, over the unknowns
    std::vector<const SparseFactor*> held;
    bool walk;

    struct Memory { std::vector<Vec> charge, current; explicit Memory(int w) : charge(w), current(w) {} };

    Vec unknown(const Vec& slots) const { Vec e(rows.column.size()); for (size_t s = 0; s < slots.size(); s++) if (run.entry_of_slot[s] >= 0) e[run.entry_of_slot[s]] = slots[s]; return e; }
    void multiply(const Vec& entries, const double* x, double* y) const { for (int r = 0; r < n; r++) { double t = 0; for (int p = rows.start[r]; p < rows.start[r + 1]; p++) t += entries[p] * x[rows.column[p]]; y[r] += t; } }
    // What the steps before put into step k's rows.
    void earlier(const Memory& m, int k, Vec& into) const {
        const Formula& f = run.window[k].formula;
        std::fill(into.begin(), into.end(), 0);
        for (int j = 1; j <= Formula::depth && j <= k; j++) if (f.q[j] != 0 || f.i[j] != 0) for (int u = 0; u < n; u++) into[u] += f.q[j] * m.charge[k - j][u] + f.i[j] * m.current[k - j][u];
    }
    void remember(Memory& m, int k, const double* x, const Vec& before) const {
        m.charge[k].assign(n, 0);
        multiply(C[k], x, m.charge[k].data());
        m.current[k] = before;
        for (int u = 0; u < n; u++) m.current[k][u] += run.window[k].formula.a * m.charge[k][u];
    }
    void apply(const Vec& x, Vec& y) const {
        y.assign(x.size(), 0);
        Memory m(width);
        Vec before(n);
        for (int k = 0; k < width; k++) {
            earlier(m, k, before);
            remember(m, k, &x[(size_t)k * n], before);
            multiply(G[k], &x[(size_t)k * n], &y[(size_t)k * n]);
            for (int u = 0; u < n; u++) y[(size_t)k * n + u] += m.current[k][u];
        }
        run.count.products += width;
        run.count.product_entries += 2L * width * rows.column.size();
    }
    void precondition(const Vec& y, Vec& x) const {
        x = y;
        Memory m(width);
        Vec before(n);
        for (int k = 0; k < width; k++) {
            double* at = &x[(size_t)k * n];
            if (walk) { earlier(m, k, before); for (int u = 0; u < n; u++) at[u] -= before[u]; }
            held[k]->solve(at);
            if (walk) remember(m, k, at, before);
        }
        run.count.solves += width;
    }
    Vec right_side() const {
        const Circuit& c = run.circuit;
        Memory m(width);
        Vec b((size_t)width * n);
        for (int k = 0; k < width; k++) {
            Lane& lane = run.window[k];
            const Past past{run, (size_t)k};
            Vec dx(c.nodes), carried(c.nodes), residual(c.nodes);
            for (size_t s = 0; s < c.sources.size(); s++) dx[c.sources[s].node] = run.source_at(s, lane.time) - lane.x[c.sources[s].node];
            for (int v = 0; v < c.nodes; v++) lane.I[v] = lane.formula.a * lane.Q[v];
            for (int j = 1; j <= Formula::depth; j++) {
                const double q = lane.formula.q[j], i = lane.formula.i[j];
                if (q == 0 && i == 0) continue;
                const Point& p = past(j);
                for (int v = 0; v < c.nodes; v++) lane.I[v] += q * p.Q[v] + i * p.I[v];
                if (j <= k) for (int v = 0; v < c.nodes; v++) carried[v] += q * m.charge[k - j][v] + i * m.current[k - j][v];
            }
            for (int v = 0; v < c.nodes; v++) residual[v] = lane.static_current[v] + lane.I[v];
            m.charge[k] = lane.shift;
            run.multiply(lane.C, dx, m.charge[k]);
            m.current[k] = carried;
            for (int v = 0; v < c.nodes; v++) m.current[k][v] += lane.formula.a * m.charge[k][v];
            run.multiply(lane.G, dx, residual);
            for (int u = 0; u < n; u++) b[(size_t)k * n + u] = -(residual[c.node_of[u]] + m.current[k][c.node_of[u]]);
        }
        return b;
    }
};

struct Shelf {
    std::unique_ptr<DeviceFree> matrix;     // for its held_values alone
    Ints order;
    std::map<int, SparseFactor> of;         // by the logarithm of the coefficient, a tenth apart
};

} // namespace

IDEA(window_held, "mx-window") {
    run.install_solver(idea, std::make_shared<Nothing>());
    auto shelf = std::make_shared<Shelf>();
    const bool walk = run.option("walk", 0);
    const double inverted = run.option("inverted", 3e-2), thin = run.option("incomplete", 1e-3), stop = run.option("stop", 1e-3);
    const int most = run.option("most", 400);
    run.hooks.couple.replace(idea, [=](Run& run, std::vector<Vec>& dx) {
        const Rows& rows = run.unknown_rows;
        const int n = rows.n, width = run.window.size();
        auto& notes = run.count.notes;
        if (!shelf->matrix) { shelf->matrix = std::make_unique<DeviceFree>(run, StaleOptions::device_free()); shelf->order = order_for(rows, run.options.count("order") ? run.options.at("order") : ""); }
        Window w{run, rows, n, width, {}, {}, {}, walk};
        for (const Lane& lane : run.window) {
            w.G.push_back(w.unknown(lane.G));
            w.C.push_back(w.unknown(lane.C));
            const int key = std::lround(std::log(lane.formula.a) / std::log(1.1));
            auto [found, fresh] = shelf->of.try_emplace(key);
            if (fresh) {
                Vec values;
                shelf->matrix->held_values(&lane, lane.A, values);
                if (!found->second.factor(rows, values.data(), shelf->order, thin)) refuse("the held matrix is singular");
                if (inverted > 0) found->second.invert(inverted);
                notes["held_entries"] = inverted > 0 ? found->second.inverse_value.size() : found->second.value.size();
                notes["held_factors"]++;
            }
            w.held.push_back(&found->second);
        }
        Vec r = w.right_side(), scale(r.size()), x(r.size());
        for (int k = 0; k < width; k++) for (int u = 0; u < n; u++) {
            const Lane& lane = run.window[k];
            double diagonal = 0;
            for (int p = rows.start[u]; p < rows.start[u + 1]; p++) if (rows.column[p] == u) diagonal = std::fabs(lane.A[p]);
            scale[(size_t)k * n + u] = 1 / (diagonal * (run.tolerance.rel * std::fabs(lane.x[run.circuit.node_of[u]]) + run.tolerance.volt));
        }
        for (size_t i = 0; i < r.size(); i++) r[i] *= scale[i];
        // GCR written as GMRES: A Z = V R with V orthonormal.
        const double first = std::sqrt(dot(r, r));
        std::vector<Vec> Z, V, R;
        Vec part;
        int used = 0;
        for (double left = first; first > 0 && left > stop * first && used < most; used++) {
            Vec y = r, z, v;
            for (size_t i = 0; i < y.size(); i++) y[i] /= scale[i];
            w.precondition(y, z);
            w.apply(z, v);
            for (size_t i = 0; i < v.size(); i++) v[i] *= scale[i];
            Vec column(used + 1);
            for (int pass = 0; pass < 2; pass++) for (int j = 0; j < used; j++) { const double f = dot(v, V[j]); column[j] += f; for (size_t i = 0; i < v.size(); i++) v[i] -= f * V[j][i]; }
            const double length = column[used] = std::sqrt(dot(v, v));
            if (!(length > 0) || !std::isfinite(length)) refuse("the window's solve broke down");
            for (double& q : v) q /= length;
            part.push_back(dot(r, v));
            for (size_t i = 0; i < r.size(); i++) r[i] -= part[used] * v[i];
            left = std::sqrt(dot(r, r));
            Z.push_back(std::move(z)); V.push_back(std::move(v)); R.push_back(std::move(column));
        }
        for (int j = used - 1; j >= 0; j--) {
            for (int i = j + 1; i < used; i++) part[j] -= R[i][j] * part[i];
            part[j] /= R[j][j];
            for (size_t i = 0; i < x.size(); i++) x[i] += part[j] * Z[j][i];
        }
        notes["applications"] += used;
        notes["most_applications"] = std::max(notes["most_applications"], (double)used);
        notes["rounds_in_all"]++;
        notes["given_up"] += used == most;
        dx.assign(width, Vec(n));
        for (int k = 0; k < width; k++) std::copy(x.begin() + (size_t)k * n, x.begin() + (size_t)(k + 1) * n, dx[k].begin());
    });
}
