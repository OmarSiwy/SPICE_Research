// The counted primitives.
#include "run.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>

std::vector<IdeaEntry>& ideas() { static std::vector<IdeaEntry> list; return list; }

void refuse(const std::string& why) { std::fprintf(stderr, "refused: %s\n", why.c_str()); std::exit(3); }

double Run::option(const std::string& name, double otherwise) const {
    auto found = options.find(name);
    return found == options.end() ? otherwise : std::atof(found->second.c_str());
}

double Run::source_at(size_t source, double time) const {
    if (circuit.analysis.kind == Analysis::Tran && end > 0) return circuit.sources[source].at(time);
    if (circuit.analysis.kind == Analysis::Dc && (int)source == circuit.analysis.source) return sweep_value;
    return source_factor * circuit.sources[source].value;
}

bool Run::device_point(Lane& lane, size_t i, std::array<double, 4>& point) {
    const Device& device = circuit.devices[i];
    const double* previous = lane.device[i].point;
    double x[4], gate_move = 0;
    for (int k = 0; k < 4; k++) x[k] = lane.x[device.node[k]];
    // The threshold matters to DEVfetlim only when the controlling gate voltage moves by more than half a volt.
    for (int reference : {0, 2}) gate_move = std::max(gate_move, std::fabs((x[1] - x[reference]) - (previous[1] - previous[reference])));
    static const double origin[4] = {0, 0, 0, 0};       // zero_bias=1: DEVfetlim's threshold as the loop on a card has it (campaign/card)
    const double threshold = gate_move > .5 ? threshold_at(circuit.cards[device.card], option("zero_bias", 0) ? origin : previous) : 0;
    const Limited limited = limit_point(device.sign, threshold, x, previous, point.data());
    if (limited.junction) lane.limited = true;
    if (limited.moved) count.limited++;
    return limited.moved;
}

void Run::evaluate_devices(Lane& lane, const Ints& devices, const std::vector<std::array<double, 4>>& points) {
    const bool partials = !lane.values_only;
    static std::vector<Ints> of_card;
    static std::vector<std::array<double, 4>> in;
    static std::vector<std::array<double, 40>> out;
    of_card.resize(circuit.cards.size());
    for (auto& list : of_card) list.clear();
    for (size_t j = 0; j < devices.size(); j++) of_card[circuit.devices[devices[j]].card].push_back(j);
    for (size_t card = 0; card < of_card.size(); card++) {
        const Ints& list = of_card[card];
        if (list.empty()) continue;
        in.resize(list.size());
        out.resize(list.size());
        for (size_t j = 0; j < list.size(); j++) in[j] = points[list[j]];
        const auto began = std::chrono::steady_clock::now();
        if (threads <= 1) evaluate_points(circuit.cards[card], list.size(), (const double(*)[4])in.data(), (double(*)[40])out.data());
        else {
            const long part = 64, parts = (list.size() + part - 1) / part;
#pragma omp parallel for schedule(static) num_threads(threads)
            for (long k = 0; k < parts; k++)
                evaluate_points(circuit.cards[card], std::min<size_t>(part, list.size() - k * part), (const double(*)[4])(in.data() + k * part), (double(*)[40])(out.data() + k * part));
        }
        if (clocked) seconds["evaluate"] += std::chrono::duration<double>(std::chrono::steady_clock::now() - began).count();
        for (size_t j = 0; j < list.size(); j++) {
            DeviceState& state = lane.device[devices[list[j]]];
            const auto& v = out[j];
            std::copy(in[j].begin(), in[j].end(), state.point);
            std::copy(in[j].begin(), in[j].end(), state.model.at);
            std::copy(v.begin(), v.begin() + 4, state.model.f);
            std::copy(v.begin() + 20, v.begin() + 24, state.model.q);
            if (!partials) continue;
            std::copy(v.begin() + 4, v.begin() + 20, state.model.g);
            std::copy(v.begin() + 24, v.begin() + 40, state.model.c);
        }
    }
    (partials ? count.evaluations : count.value_evaluations) += devices.size();
    (partials ? lane.evaluated_devices : lane.value_devices) += devices.size();
    count.bytes += devices.size() * (partials ? 8. * 44 : 8. * 12);
}

void Run::solve(Lane& lane, Vec& y) {
    if (matrix_every && count.solves % matrix_every == matrix_every - 1) matrices.push_back({lane.A, y});
    const Counts before = count;
    solver->solve(lane.A, lane.factor, y, count);
    lane.solved += count.solve_entries - before.solve_entries;
    lane.sweeps += count.solves - before.solves;
    lane.products += count.products - before.products;
    lane.product_entries += count.product_entries - before.product_entries;
    lane.vector_entries += count.vector_entries - before.vector_entries;
    lane.reductions += count.reductions - before.reductions;
    lane.pairs += count.factor_pairs - before.factor_pairs;      // a factor renewed inside the solve
    lane.factored += count.factor_entries - before.factor_entries;
}

void Run::write_matrices(const std::string& path) const {
    FILE* f = std::fopen(path.c_str(), "wb");
    const long header[3] = {unknown_rows.n, (long)unknown_rows.column.size(), (long)matrices.size()};
    std::fwrite(header, 8, 3, f);
    std::fwrite(unknown_rows.start.data(), 4, unknown_rows.start.size(), f);
    std::fwrite(unknown_rows.column.data(), 4, unknown_rows.column.size(), f);
    for (auto& [values, right] : matrices) { std::fwrite(values.data(), 8, values.size(), f); std::fwrite(right.data(), 8, right.size(), f); }
    std::fclose(f);
}

void Run::multiply(const Vec& entries, const Vec& x, Vec& y) {
    const Pattern& p = circuit.pattern;
    for (int r = 0; r < circuit.nodes; r++) {
        double t = 0;
        for (int s = p.row_start[r]; s < p.row_start[r + 1]; s++) t += entries[s] * x[p.column[s]];
        y[r] += t;
    }
    count.products++;
    count.product_entries += p.entries();
    count.bytes += 20. * p.entries();
}

void Run::install_solver(const std::string& idea, std::shared_ptr<LinearSolver> s) {
    if (!solver_owner.empty()) refuse(idea + " and " + solver_owner + " both bring a linear solver");
    solver_owner = idea;
    solver = std::move(s);
}

// A line of the round log: lanes, retired, then per lane: evaluations, value evaluations, tests, stamped values, factor
// pairs, factor entries, solve entries, sweeps, products, product entries, vector entries, reductions, the solver's kind.
static void log_lane(FILE* log, const Lane& l, int kind) {
    std::fprintf(log, " %ld %ld %ld %ld %ld %ld %ld %ld %ld %ld %ld %ld %d", l.evaluated_devices, l.value_devices, l.tested_devices, l.stamped, l.pairs, l.factored, l.solved,
                 l.sweeps, l.products, l.product_entries, l.vector_entries, l.reductions, kind);
}

void Run::end_round(size_t retired) {
    count.rounds++;
    if (!round_log) return;
    std::fprintf(round_log, "%zu %zu", window.size(), retired);
    for (const Lane& lane : window) log_lane(round_log, lane, solver->kind());
    std::fprintf(round_log, "\n");
}

void Run::end_round_of(Lane& lane) {
    count.rounds++;
    if (round_log) { std::fprintf(round_log, "1 0"); log_lane(round_log, lane, solver->kind()); std::fprintf(round_log, "\n"); }
    lane.clear_work();
}

Lane Run::make_lane() {
    Lane lane;
    const size_t slots = circuit.pattern.entries();
    lane.id = lanes_made++;
    for (Vec* v : {&lane.x, &lane.Q, &lane.I, &lane.static_current, &lane.shift, &lane.dx}) v->assign(circuit.nodes, 0);
    for (Vec* v : {&lane.G, &lane.C}) v->assign(slots, 0);
    for (Vec* v : {&lane.charge, &lane.current}) v->assign(circuit.sites(), 0);
    lane.A.assign(unknown_rows.column.size(), 0);
    lane.source_current.assign(circuit.sources.size(), 0);
    lane.device.resize(circuit.devices.size());
    return lane;
}

// The solver behind a clock, for `clock=1`.
namespace {
struct Clocked : LinearSolver {
    std::shared_ptr<LinearSolver> inner;
    std::map<std::string, double>& seconds;
    Clocked(std::shared_ptr<LinearSolver> s, std::map<std::string, double>& into) : inner(std::move(s)), seconds(into) {}
    template <class F> auto time(const char* what, F f) {
        const auto began = std::chrono::steady_clock::now();
        auto r = f();
        seconds[what] += std::chrono::duration<double>(std::chrono::steady_clock::now() - began).count();
        return r;
    }
    const char* name() const override { return inner->name(); }
    void analyse(const Rows& rows, Counts& count) override { inner->analyse(rows, count); }
    void choose_pivots() override { inner->choose_pivots(); }
    bool factor(const Vec& values, Vec& factor, Counts& count) override { return time("factor", [&] { return inner->factor(values, factor, count); }); }
    void solve(const Vec& values, const Vec& factor, Vec& y, Counts& count) override { time("solve", [&] { inner->solve(values, factor, y, count); return 0; }); }
};
} // namespace

void Run::prepare() {
    const Pattern& p = circuit.pattern;
    unknown_rows = {};
    unknown_rows.n = circuit.unknowns;
    unknown_rows.start.push_back(0);
    entry_of_slot.assign(p.entries(), -1);
    for (int n : circuit.node_of) {
        for (int s = p.row_start[n]; s < p.row_start[n + 1]; s++) {
            const int u = circuit.unknown_of[p.column[s]];
            if (u < 0) continue;
            entry_of_slot[s] = unknown_rows.column.size();
            unknown_rows.column.push_back(u);
        }
        unknown_rows.start.push_back(unknown_rows.column.size());
    }
    // An operating point starts far from any solution, where pivots on the diagonal lose the answer: KLU, as ngspice.
    if (!solver && circuit.analysis.kind != Analysis::Tran) solver = std::make_shared<Klu>();
    if (!solver && option("klu", 0)) solver = std::make_shared<Klu>();      // ngspice's own, refactored on its first pivots
    if (!solver) solver = std::make_shared<StaticLU>();
    threads = option("threads", 1);
    if (option("clock", 0)) { clocked = true; solver = std::make_shared<Clocked>(solver, seconds); }
    solver->analyse(unknown_rows, count);
}
