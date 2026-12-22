// The matrix bench: one real pattern with its values over a run. The reference is KLU; an idea brings a LinearSolver.
// Every matrix is factored and solved in order, so an idea may keep what it likes from one to the next. The answer is
// judged by its own residual and by its distance from KLU's, in units of ngspice's acceptance.
#include "run.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>

struct Sequence { Rows rows; std::vector<Vec> values, right; };

// Written by layouts.py: n, entries, count; row starts; columns; then values and right side, matrix by matrix.
static Sequence read_sequence(const std::string& path) {
    Sequence s;
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) refuse("no matrices at " + path);
    long header[3];
    bool good = std::fread(header, 8, 3, f) == 3;
    s.rows.n = header[0];
    s.rows.start.resize(header[0] + 1);
    s.rows.column.resize(header[1]);
    good = good && std::fread(s.rows.start.data(), 4, header[0] + 1, f) == (size_t)header[0] + 1 && std::fread(s.rows.column.data(), 4, header[1], f) == (size_t)header[1];
    for (long k = 0; good && k < header[2]; k++) {
        Vec a(header[1]), b(header[0]);
        good = std::fread(a.data(), 8, a.size(), f) == a.size() && std::fread(b.data(), 8, b.size(), f) == b.size();
        s.values.push_back(std::move(a));
        s.right.push_back(std::move(b));
    }
    std::fclose(f);
    if (!good) refuse("short file " + path);
    return s;
}

struct Measured { Counts count; double analyse = 0, first = 0, factor = 0, solve = 0; std::vector<Vec> x; };

static Measured measure(LinearSolver& solver, const Sequence& s, int repeats) {
    auto now = [] { return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
    Measured m;
    m.factor = m.solve = 1e300;
    for (int r = 0; r < repeats; r++) {                    // times: the least over repeats of the mean a matrix, in us
        Counts count;
        Vec factor;
        double t = now(), first = 0, factors = 0, solves = 0;
        solver.analyse(s.rows, count);
        const double analyse = now() - t;
        m.x.clear();
        for (size_t k = 0; k < s.values.size(); k++) {
            t = now();
            if (!solver.factor(s.values[k], factor, count)) refuse(std::string(solver.name()) + ": singular matrix");
            (k ? factors : first) += now() - t;
            Vec y = s.right[k];
            t = now();
            solver.solve(s.values[k], factor, y, count);
            solves += now() - t;
            m.x.push_back(std::move(y));
        }
        const size_t later = std::max<size_t>(1, s.values.size() - 1);
        if (r == 0 || analyse < m.analyse) m.analyse = analyse;
        if (r == 0 || first < m.first) m.first = first;
        m.factor = std::min(m.factor, factors / later);
        m.solve = std::min(m.solve, solves / s.values.size());
        m.count = count;
    }
    return m;
}

static double worst_residual(const Sequence& s, const Measured& m) {
    double worst = 0;
    for (size_t k = 0; k < s.values.size(); k++)
        for (int r = 0; r < s.rows.n; r++) {
            double sum = -s.right[k][r], size = std::fabs(s.right[k][r]);
            for (int p = s.rows.start[r]; p < s.rows.start[r + 1]; p++) {
                const double term = s.values[k][p] * m.x[k][s.rows.column[p]];
                sum += term;
                size += std::fabs(term);
            }
            if (size > 0) worst = std::max(worst, std::fabs(sum) / size);
        }
    return worst;
}

static void print(const char* what, const std::string& name, const Measured& m, double residual) {
    std::printf("\"%s\": {\"solver\": \"%s\", \"us\": {\"analyse\": %.3f, \"first\": %.3f, \"factor\": %.3f, \"solve\": %.3f}, \"residual\": %.3g, \"counts\": {", what, name.c_str(), m.analyse, m.first, m.factor, m.solve, residual);
    bool first = true;
    m.count.each([&](const char* field, auto value) { std::printf("%s\"%s\": %.12g", first ? "" : ", ", field, (double)value); first = false; });
    std::printf("}, \"notes\": {");
    first = true;
    for (auto& [field, value] : m.count.notes) { std::printf("%s\"%s\": %.12g", first ? "" : ", ", field.c_str(), value); first = false; }
    std::printf("}}");
}

int run_matrix_bench(Run& run, const std::string& path) {
    const Sequence s = read_sequence(path);
    const int repeats = run.option("repeats", 1);
    Klu klu;
    const Measured reference = measure(klu, s, repeats);
    std::printf("{\"size\": {\"unknowns\": %d, \"entries\": %zu, \"matrices\": %zu}, ", s.rows.n, s.rows.column.size(), s.values.size());
    print("reference", "KLU", reference, worst_residual(s, reference));
    if (run.solver) {
        const Measured own = measure(*run.solver, s, repeats);
        std::printf(", ");
        print("idea", run.solver->name(), own, worst_residual(s, own));
        double apart = 0;
        for (size_t k = 0; k < own.x.size(); k++)
            for (int n = 0; n < s.rows.n; n++) {
                const double a = own.x[k][n], b = reference.x[k][n];
                apart = std::max(apart, std::fabs(a - b) / (1e-3 * std::max(std::fabs(a), std::fabs(b)) + 1e-6));
            }
        std::printf(", \"apart\": %.3g", apart);
    }
    std::printf("}\n");
    return 0;
}
