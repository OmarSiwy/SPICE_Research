// testbed tran|op|dc <case> [ideas=a,b] [data=folder] [name=value ...]: one run, one JSON object on standard output.
// testbed matrix <case> [ideas=..]: see matrix.cpp. testbed list: the ideas compiled in.
//
// Options every bench knows: rel, volt, current, charge, truncation (tolerances); scale (all of them at once, the
// longest step by its root: the knob of a comparison at equal error); rounds=<file>, waveform=<file>,
// matrices=<file> with matrix_every=<n>; added=1: the distance from the converged solution on the run's own grid.
#include "run.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <sstream>

int run_matrix_bench(Run& run, const std::string& path);    // matrix.cpp

// A table written by cases.py: rows of the scale (time, sweep value) and then every node but ground.
struct Table {
    long rows = 0, columns = 0;
    Vec values;
    const double* row(long r) const { return &values[r * (columns + 1)]; }
    bool read(const std::string& path) {
        FILE* f = std::fopen(path.c_str(), "rb");
        if (!f) return false;
        long header[2];
        bool good = std::fread(header, 8, 2, f) == 2;
        rows = header[0]; columns = header[1];
        values.resize(rows * (columns + 1));
        good = good && std::fread(values.data(), 8, values.size(), f) == values.size();
        std::fclose(f);
        return good;
    }
};

struct Error { double worst = 0, rms = 0; };

// The times at which a source bends, ascending, 0 and the end among them.
static Vec corners_of(const Circuit& c) {
    const double end = c.analysis.end;
    Vec all{0, end};
    for (const Source& s : c.sources) {
        if (s.is_dc) continue;
        for (int n = 0; s.delay + n * s.period < end; n++) {
            const double t = s.delay + n * s.period;
            for (double corner : {t, t + s.rise, t + s.rise + s.width, t + s.rise + s.width + s.fall}) if (corner < end) all.push_back(corner);
        }
    }
    std::sort(all.begin(), all.end());
    return all;
}

// The error at the run's own points against the fine table, which is read by the cubic through four of its points that no
// corner parts (fine.py's `read`). Every node counts.
static Error against(const Table& fine, const Vec& corners, const std::vector<Point>& points) {
    const double near = 1e-17;
    std::vector<long> edges{0};                 // the rows at corners
    for (double corner : corners) {
        long r = edges.back();
        while (r < fine.rows - 1 && fine.row(r)[0] < corner - near) r++;
        if (r > edges.back()) edges.push_back(r);
    }
    if (edges.back() < fine.rows - 1) edges.push_back(fine.rows - 1);
    Error e;
    double sum = 0, weight = 0;
    long at = 0;
    size_t piece = 0;
    for (const Point& p : points) {
        while (at + 2 < fine.rows && fine.row(at + 1)[0] <= p.time + near) at++;
        while (piece + 2 < edges.size() && edges[piece + 1] <= at) piece++;
        const long low = edges[piece], high = edges[piece + 1], count = std::min(high - low + 1, 4L);
        const long first = std::max(low, std::min(at - 1, high - count + 1));
        double w[4];
        for (long j = 0; j < count; j++) {
            w[j] = 1;
            for (long m = 0; m < count; m++) if (m != j) w[j] *= (p.time - fine.row(first + m)[0]) / (fine.row(first + j)[0] - fine.row(first + m)[0]);
        }
        double square = 0;
        for (long n = 1; n <= fine.columns; n++) {
            double d = p.x[n];
            for (long j = 0; j < count; j++) d -= w[j] * fine.row(first + j)[n];
            e.worst = std::max(e.worst, std::fabs(d));
            square += d * d;
        }
        sum += p.h * square / fine.columns;
        weight += p.h;
    }
    e.rms = std::sqrt(sum / weight);
    return e;
}

// The same against the fine run's own times, the run read along its lines: for ideas that move the grid.
static Error at_fine_times(const Table& fine, const Vec& start, const std::vector<Point>& points) {
    Error e;
    double sum = 0, weight = 0;
    size_t k = 0;
    for (long r = 1; r < fine.rows && fine.row(r)[0] <= points.back().time; r++) {
        const double* f = fine.row(r);
        while (k + 1 < points.size() && points[k].time < f[0]) k++;
        const double low = k ? points[k - 1].time : 0, u = (f[0] - low) / (points[k].time - low), h = f[0] - fine.row(r - 1)[0];
        const Vec& before = k ? points[k - 1].x : start;
        double square = 0;
        for (long n = 1; n <= fine.columns; n++) {
            const double d = before[n] + u * (points[k].x[n] - before[n]) - f[n];
            e.worst = std::max(e.worst, std::fabs(d));
            square += d * d;
        }
        sum += h * square / fine.columns;
        weight += h;
    }
    e.rms = std::sqrt(sum / weight);
    return e;
}

// Between two runs on one grid.
static Error apart_on_grid(const std::vector<Point>& a, const std::vector<Point>& b) {
    Error e;
    double sum = 0, weight = 0;
    for (size_t k = 0; k < a.size(); k++) {
        double square = 0;
        for (size_t n = 1; n < a[k].x.size(); n++) { const double d = a[k].x[n] - b[k].x[n]; e.worst = std::max(e.worst, std::fabs(d)); square += d * d; }
        sum += a[k].h * square / (a[k].x.size() - 1);
        weight += a[k].h;
    }
    e.rms = std::sqrt(sum / weight);
    return e;
}

// One number for every bit of an answer: a bitwise idea must not change it.
static unsigned long digest(unsigned long h, const Vec& x) {
    for (double v : x) { unsigned long bits; std::memcpy(&bits, &v, 8); h = (h ^ bits) * 1099511628211ul; }
    return h;
}

static void print(const Run& run, const std::string& extra) {
    std::ostringstream out;
    out.precision(12);
    out << "{" << extra << "\"counts\": {";
    bool first = true;
    run.count.each([&](const char* name, auto value) { out << (first ? "" : ", ") << "\"" << name << "\": " << value; first = false; });
    out << "}, \"notes\": {";
    first = true;
    for (auto& [name, value] : run.count.notes) { out << (first ? "" : ", ") << "\"" << name << "\": " << value; first = false; }
    out << "}}\n";
    std::fputs(out.str().c_str(), stdout);
}

static std::string sizes(const Run& run) {
    std::ostringstream out;
    out << "\"size\": {\"devices\": " << run.circuit.devices.size() << ", \"unknowns\": " << run.circuit.unknowns << ", \"sites\": " << run.circuit.sites()
        << ", \"entries\": " << run.circuit.pattern.entries() << ", \"resistors\": " << run.circuit.resistors.size() << ", \"capacitors\": " << run.circuit.capacitors.size() << "}, ";
    return out.str();
}

int main(int argc, char** argv) {
    if (argc < 3) {
        if (argc == 2 && !std::strcmp(argv[1], "list")) { for (auto& i : ideas()) std::printf("%s\n", i.id.c_str()); return 0; }
        std::fprintf(stderr, "testbed tran|op|dc|matrix <case> [ideas=a,b] [name=value ...]\n");
        return 2;
    }
    const std::string bench = argv[1], name = argv[2];
    Run run;
    for (int i = 3; i < argc; i++) {
        const char* equals = std::strchr(argv[i], '=');
        if (!equals) { std::fprintf(stderr, "%s is not name=value\n", argv[i]); return 2; }
        run.options[std::string(argv[i], equals - argv[i])] = equals + 1;
    }
    const std::string data = run.options.count("data") ? run.options["data"] : "/home/claude/work/testbed-data";

    ngspice_hooks(run);
    const double scale = run.option("scale", 1);
    if (scale != 1 && !run.options.count("longest_step_scale")) run.options["longest_step_scale"] = std::to_string(std::sqrt(scale));
    Tolerances& t = run.tolerance;
    t.rel = run.option("rel", t.rel) * scale;
    t.volt = run.option("volt", t.volt) * scale;
    t.current = run.option("current", t.current) * scale;
    t.charge = run.option("charge", t.charge) * scale;
    t.truncation = run.option("truncation", t.truncation);

    if (bench != "matrix") run.circuit = Circuit::read(data + "/cases/" + name + ".txt");
    std::istringstream wanted(run.options["ideas"]);
    for (std::string id; std::getline(wanted, id, ',');) {
        auto found = std::find_if(ideas().begin(), ideas().end(), [&](const IdeaEntry& i) { return i.id == id; });
        if (found == ideas().end()) refuse("no idea " + id + " in this program");
        found->install(run, id);
    }
    if (bench == "matrix") return run_matrix_bench(run, data + "/matrices/" + name + ".matrices");
    if (run.options.count("rounds")) run.round_log = std::fopen(run.options["rounds"].c_str(), "w");
    if (run.options.count("matrices")) run.matrix_every = run.option("matrix_every", 1);
    if (bench == "op") run.circuit.analysis.kind = Analysis::Op;
    run.prepare();
    std::ostringstream extra;
    extra.precision(12);
    extra << sizes(run) << "\"solver\": \"" << run.solver->name() << "\", ";

    const auto began = std::chrono::steady_clock::now();
    auto seconds = [&] { return std::chrono::duration<double>(std::chrono::steady_clock::now() - began).count(); };
    if (bench == "tran") {
        Table ngspice, fine;
        if (!ngspice.read(data + "/cases/" + name + ".ngspice")) { std::fprintf(stderr, "no reference for %s: run cases.py\n", name.c_str()); return 2; }
        Vec start(run.circuit.nodes, 0);
        for (long n = 1; n <= ngspice.columns; n++) start[n] = ngspice.row(0)[n];
        run_transient(run, start);
        extra << "\"seconds\": " << seconds() << ", ";
        if (run.clocked) { extra << "\"parts\": {"; const char* comma = ""; for (auto& [what, v] : run.seconds) { extra << comma << "\"" << what << "\": " << v; comma = ", "; } extra << "}, "; }
        unsigned long bits = 14695981039346656037ul;
        for (const Point& p : run.published) bits = digest(bits, p.x);
        extra << "\"answer\": \"" << std::hex << bits << std::dec << "\", ";
        // The same grid as ngspice's own run, and how far from its values there.
        bool same = ngspice.rows == (long)run.published.size() + 1;
        double apart = 0;
        for (size_t k = 0; same && k < run.published.size(); k++) {
            if (std::fabs(run.published[k].time - ngspice.row(k + 1)[0]) > 1e-6 * run.longest_step) same = false;
            for (long n = 1; n <= ngspice.columns; n++) apart = std::max(apart, std::fabs(run.published[k].x[n] - ngspice.row(k + 1)[n]));
        }
        extra << "\"same_grid\": " << (same ? "true" : "false") << ", ";
        if (same) extra << "\"from_ngspice\": " << apart << ", ";
        if (fine.read(data + "/cases/" + name + ".fine")) {
            const Error e = against(fine, corners_of(run.circuit), run.published);
            extra << "\"error\": {\"worst\": " << e.worst << ", \"rms\": " << e.rms << "}, ";
            const Error f = at_fine_times(fine, start, run.published);
            extra << "\"error_at_fine\": {\"worst\": " << f.worst << ", \"rms\": " << f.rms << "}, ";
        }
        // How far the grid is from ngspice's: the largest shift of a point, in steps; -1 when the number of points differs.
        double moved = ngspice.rows == (long)run.published.size() + 1 ? 0 : -1;
        for (size_t k = 0; moved >= 0 && k < run.published.size(); k++) moved = std::max(moved, std::fabs(run.published[k].time - ngspice.row(k + 1)[0]) / run.published[k].h);
        extra << "\"grid_moved\": " << moved << ", ";
        if (run.option("added", 0)) {
            std::vector<Point> converged;
            if (converged_on_grid(run, start, converged)) {
                const Error a = apart_on_grid(run.published, converged);
                extra << "\"added\": {\"worst\": " << a.worst << ", \"rms\": " << a.rms << "}, ";
            }
        }
        if (run.options.count("waveform")) {
            FILE* f = std::fopen(run.options["waveform"].c_str(), "wb");
            const long header[2] = {(long)run.published.size(), run.circuit.nodes - 1};
            std::fwrite(header, 8, 2, f);
            for (const Point& p : run.published) { std::fwrite(&p.time, 8, 1, f); std::fwrite(&p.x[1], 8, header[1], f); }
            std::fclose(f);
        }
    } else {
        std::vector<Vec> points = bench == "op" ? std::vector<Vec>{run_operating_point(run)} : run_sweep(run);
        extra << "\"seconds\": " << seconds() << ", ";
        unsigned long bits = 14695981039346656037ul;
        for (const Vec& x : points) bits = digest(bits, x);
        extra << "\"answer\": \"" << std::hex << bits << std::dec << "\", ";
        Table ngspice;
        if (ngspice.read(data + "/cases/" + name + (bench == "op" ? ".op" : ".ngspice"))) {
            double apart = 0, over = 0;
            for (size_t k = 0; k < points.size() && (long)k < ngspice.rows; k++)
                for (long n = 1; n <= ngspice.columns; n++) {
                    const double a = points[k][n], b = ngspice.row(k)[n], d = std::fabs(a - b);
                    apart = std::max(apart, d);
                    over = std::max(over, d / (1e-3 * std::max(std::fabs(a), std::fabs(b)) + 1e-6));
                }
            extra << "\"same_grid\": " << ((long)points.size() == ngspice.rows ? "true" : "false") << ", \"from_ngspice\": " << apart
                  << ", \"error\": {\"worst\": " << apart << ", \"over_tolerance\": " << over << "}, ";
        }
    }
    if (run.matrix_every) run.write_matrices(run.options["matrices"]);
    print(run, extra.str());
    return 0;
}
