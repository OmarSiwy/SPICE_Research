// op <circuit> [name=value ...]: one operating point on compiled Verilog-A models (OSDI 0.3), by ngspice's Newton and
// ladder (niiter.c, cktop.c), with the step rules of this campaign as options. One line of JSON.
//
//   rule=none|clamp|scale   ES-DVOPT clamps each node's move to `bound` volts, ES-DVscale scales the whole update to it;
//                           either marks the iteration as limited, so that it is never accepted
//   bound=1.2  where=all|ladder    ladder: on the stepping rungs only, as ES-DVscale's author asked
//   floor=node|flow         D-L7: internal nodes judged with vntol and given gmin (node), or as currents (flow: the core)
//   limiter=none|pnjlim|loadline   for the diodes: ngspice's pnjlim, or r1-A7's exact crossing with the load line
//   least=100               dec-C2: the least iterations a rung may take (ngspice: 100)
//   ladder=diagonal|device|transient   the rung after plain Newton: ngspice's diagonal gmin, the models' own, or a
//                           pseudo-transient (a capacitor at every node, implicit steps that grow while they converge); from=last: in a sweep, from the last point
//   elim=1                  ES-elim: before every iteration each device's internal nodes are solved, its terminals held
//   mismatch=0.05           r3-X11: twenty samples of the circuit, started two ways from the nominal solution
//   sweep=60                cA01-arc: the source `in` up and down over so many points, each started from the last
//   arc=1 reach=0.02        cA01-arc itself: past a fold along the solution curve; ladder= only where that fails
//   torn=1.2 giveup=0|10|3  D-ST4: start with a regulated rail at a guess; when to go back to zero
//   hot-<n> rth=<K/W> supply= gate= stack=1 thermal=100     SH-limit: transistors that heat themselves, and ngspice's limiter
//   deck=<file>             write the same circuit as an ngspice deck and stop
//   print=1                 the node voltages too
#include "osdi.h"
#include "klu.h"
#include <algorithm>
#include <cmath>
#include <cstdarg>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <map>
#include <string>
#include <vector>

using Vec = std::vector<double>;
static std::map<std::string, std::string> options;
static double number(const char* name, double otherwise) { auto f = options.find(name); return f == options.end() ? otherwise : atof(f->second.c_str()); }
static std::string word(const char* name, const char* otherwise) { auto f = options.find(name); return f == options.end() ? otherwise : f->second; }
static void log_nothing(void*, const char*, uint32_t) {}

// ---- models ----

struct Library {
    const OsdiDescriptor* d = nullptr;
    std::string path;
    void open(const std::string& file) {
        path = file;
        void* handle = dlopen(file.c_str(), RTLD_NOW | RTLD_LOCAL);
        if (!handle) { fprintf(stderr, "%s\n", dlerror()); exit(2); }
        d = (const OsdiDescriptor*)dlsym(handle, "OSDI_DESCRIPTORS");
        if (auto log = (void (**)(void*, const char*, uint32_t))dlsym(handle, "osdi_log")) *log = log_nothing;
    }
};
struct Card { Library* library; std::string name; std::vector<std::pair<std::string, double>> parameters; void* model = nullptr; };
struct Device { Card* card; std::vector<int> terminals; std::vector<std::pair<std::string, double>> parameters; void* instance = nullptr; };

static double gmin = 1e-12;
static char *names[] = {(char*)"gmin", (char*)"gdev", (char*)"tnom", (char*)"simulatorVersion", (char*)"sourceScaleFactor", (char*)"reltol", (char*)"vntol", (char*)"abstol", (char*)"iniLim", nullptr};
static double values[] = {1e-12, 1e-12, 27, 45, 1, 1e-3, 1e-6, 1e-12, 0};
static char* no_names[] = {nullptr};
static OsdiSimParas simulator() { values[0] = std::max(1e-12, gmin); return {names, values, no_names, nullptr}; }

static void set(const OsdiDescriptor* d, void* instance, void* model, const std::string& name, double value) {
    for (uint32_t id = 0; id < d->num_params; id++)
        for (uint32_t a = 0; a <= d->param_opvar[id].num_alias; a++)
            if (!strcasecmp(d->param_opvar[id].name[a], name.c_str())) {
                const bool of_instance = id < d->num_instance_params && instance;
                void* at = d->access(instance, model, id, ACCESS_FLAG_SET | (of_instance ? ACCESS_FLAG_INSTANCE : 0));
                if ((d->param_opvar[id].flags & PARA_TY_MASK) == PARA_TY_INT) *(int32_t*)at = (int32_t)value; else *(double*)at = value;
                return;
            }
    fprintf(stderr, "%s has no parameter %s\n", d->name, name.c_str());
    exit(2);
}

// ---- the circuit ----

struct Circuit {
    std::vector<std::string> node_names{"0"};
    std::map<std::string, int> index{{"0", 0}};
    std::vector<char> is_flow{0}, internal{0};
    std::map<int, double> held;                                 // node -> volts of its grounded source
    struct R { int a, b; double ohms; };
    struct J { int a, b; double amperes; };                     // from a to b through the source
    std::vector<R> resistors;
    std::vector<J> currents;
    std::vector<Device> devices;
    std::map<int, double> nodesets;

    int node(const std::string& name) {
        auto found = index.find(name);
        if (found != index.end()) return found->second;
        node_names.push_back(name); is_flow.push_back(0); internal.push_back(0);
        return index[name] = node_names.size() - 1;
    }
    void v(const std::string& a, double volts) { held[node(a)] = volts; }
    void r(const std::string& a, const std::string& b, double ohms) { resistors.push_back({node(a), node(b), ohms}); }
    void i(const std::string& a, const std::string& b, double amperes) { currents.push_back({node(a), node(b), amperes}); }
    void device(Card& card, std::initializer_list<std::string> at, std::vector<std::pair<std::string, double>> parameters = {}) {
        Device d{&card, {}, parameters};
        for (auto& n : at) d.terminals.push_back(node(n));
        devices.push_back(d);
    }
};

static Library psp, bsim, diode_library, heated;
static Card nch, pch, junction, nres, pres, hot;
static std::vector<char> thermal;                           // by node: a temperature rise, in kelvin

static void mos(Circuit& c, bool n, double micrometres, const std::string& d, const std::string& g, const std::string& s, const std::string& b) {
    c.device(n ? nch : pch, {d, g, s, b}, {{"w", micrometres * 1e-6}, {"l", .1e-6}});
}
static void inverter(Circuit& c, const std::string& in, const std::string& out, const std::string& vdd = "vdd", const std::string& vss = "0") {
    mos(c, false, 2, out, in, vdd, vdd);
    mos(c, true, 1, out, in, vss, vss);
}
static void diode(Circuit& c, const std::string& a, const std::string& k) { c.device(junction, {a, k}); }

static Circuit build(const std::string& name) {
    Circuit c;
    const std::string kind = name.substr(0, name.find('-'));
    const int n = name.find('-') == std::string::npos ? 0 : atoi(name.c_str() + name.find('-') + 1);
    auto at = [](const char* p, int k) { return p + std::to_string(k); };
    const double supply = 1.2;
    if (kind == "chain" || kind == "middle") {                  // inverters in a row; middle: the input at their threshold
        c.v("vdd", supply); c.v("in", kind == "chain" ? 0 : number("vin", .55));
        for (int k = 0; k < n; k++) inverter(c, k ? at("o", k - 1) : "in", at("o", k));
    } else if (kind == "resist") {                              // the chain on BSIM4 with gate, body and source networks
        c.v("vdd", supply); c.v("in", 0);
        for (int k = 0; k < n; k++) for (Card* card : {&pres, &nres}) {
            const std::string rail = card == &pres ? "vdd" : "0";
            c.device(*card, {at("o", k), k ? at("o", k - 1) : "in", rail, rail}, {{"w", card == &pres ? 2e-6 : 1e-6}, {"l", .1e-6}});
        }
    } else if (kind == "ring") {                                // odd: its only operating point is the metastable one
        c.v("vdd", supply);
        for (int k = 0; k < n; k++) inverter(c, at("o", (k + n - 1) % n), at("o", k));
    } else if (kind == "latch") {                               // cells of two cross-coupled inverters, loaded by one another
        c.v("vdd", supply);
        for (int k = 0; k < n; k++) {
            inverter(c, at("q", k), at("b", k)); inverter(c, at("b", k), at("q", k));
            if (k) c.r(at("q", k - 1), at("b", k), 100e3);
            c.nodesets[c.node(at("q", k))] = supply; c.nodesets[c.node(at("b", k))] = 0;
        }
    } else if (kind == "regulated") {                           // an amplifier and a pass transistor feed a chain's supply
        c.v("vin", 1.8); c.v("ref", .6); c.v("bias", .6); c.v("a", 0);
        mos(c, true, 4, "tail", "bias", "0", "0");
        mos(c, true, 8, "m", "ref", "tail", "0"); mos(c, true, 8, "g", "fb", "tail", "0");
        mos(c, false, 4, "m", "m", "vin", "vin"); mos(c, false, 4, "g", "m", "vin", "vin");
        mos(c, false, 100, "vdd", "g", "vin", "vin");
        c.r("vdd", "fb", 50e3); c.r("fb", "0", 50e3);
        for (int k = 0; k < n; k++) inverter(c, k ? at("o", k - 1) : "a", at("o", k));
    } else if (kind == "follower") {                            // a source follower feeds a chain's supply
        c.v("vin", 1.8); c.v("ref", 1.7); c.v("a", 0);
        mos(c, true, 100, "vin", "ref", "vdd", "0");
        c.r("vdd", "0", 50e3);
        for (int k = 0; k < n; k++) inverter(c, k ? at("o", k - 1) : "a", at("o", k));
    } else if (kind == "hot") {                                 // transistors that heat themselves: each alone on its rails, or
        c.v("vdd", number("supply", 1.2)); c.v("g", number("gate", 1.2));       // (stack=1) in series
        for (int k = 0; k < n; k++) {
            const bool stack = number("stack", 0);
            const std::string t = at("t", k), d = k == 0 || !stack ? "vdd" : at("s", k - 1), low = k + 1 < n && stack ? at("s", k) : "0";
            c.device(hot, {d, "g", low, "0", t}, {{"w", number("w", 10) * 1e-6}, {"l", .1e-6}});
            thermal.resize(c.node(t) + 1, 0);
            thermal[c.node(t)] = 1;
        }
    } else if (kind == "feedback") {                            // inverters each biased by its own resistor, coupled by resistors
        c.v("vdd", supply); c.v("in", .5);
        for (int k = 0; k < n; k++) { c.r(k ? at("o", k - 1) : "in", at("a", k), 10e3); c.r(at("a", k), at("o", k), 100e3); inverter(c, at("a", k), at("o", k)); }
    } else if (kind == "schmitt") {                             // six transistors, a fold at each edge
        c.v("vdd", supply); c.v("in", 0);
        mos(c, false, 2, "p1", "in", "vdd", "vdd"); mos(c, false, 2, "o0", "in", "p1", "vdd"); mos(c, false, 4, "0", "o0", "p1", "vdd");
        mos(c, true, 1, "n1", "in", "0", "0"); mos(c, true, 1, "o0", "in", "n1", "0"); mos(c, true, 2, "vdd", "o0", "n1", "0");
        inverter(c, "o0", "o1");
    } else if (kind == "string") {                              // diodes in series, each with a leak across it, from 5 V a diode
        c.v("in", .8 * n + 4); c.r("in", "n0", 1e3);
        for (int k = 0; k < n; k++) { diode(c, at("n", k), k + 1 < n ? at("n", k + 1) : "0"); c.r(at("n", k), "0", 1e6); }
    } else if (kind == "bridge") {                              // full bridges, one feeding the next through its load
        c.v("p", 12); c.v("m", -12);
        std::string p = "p", m = "m";
        for (int k = 0; k < n; k++) {
            const std::string a = at("a", k), b = at("b", k);
            c.r(p, at("x", k), 10); c.r(m, at("y", k), 10);
            diode(c, at("x", k), a); diode(c, at("y", k), a); diode(c, b, at("x", k)); diode(c, b, at("y", k));
            c.r(a, b, 1e3); c.r(b, "0", 1e5);
            p = a; m = b;
        }
    } else if (kind == "clamps") {                              // a divider ladder with a clamp to two rails at every tap
        c.v("in", 40); c.v("high", 3.3);
        for (int k = 0; k < n; k++) { c.r(k ? at("t", k - 1) : "in", at("t", k), 200); diode(c, at("t", k), "high"); diode(c, "0", at("t", k)); c.r(at("t", k), "0", 5e3); }
    } else if (kind == "logdac") {                              // current sources into diode-and-resistor trees
        for (int k = 0; k < n; k++) { c.i("0", at("d", k), 1e-6 * std::pow(4, k % 8)); diode(c, at("d", k), k ? at("s", k) : "0"); if (k) { diode(c, at("s", k), "0"); c.r(at("d", k), at("d", k - 1), 1e4); } }
    } else { fprintf(stderr, "no circuit %s\n", name.c_str()); exit(2); }
    return c;
}

static void write_deck(const Circuit& c, const std::string& path) {
    FILE* f = fopen(path.c_str(), "w");
    fprintf(f, "* op.cpp\n");
    for (Card* card : {&nch, &pch, &junction, &nres, &pres}) {
        bool used = false;
        for (auto& d : c.devices) used |= d.card == card;
        if (!used) continue;
        // The diodes as ngspice's own model: its parser gives the name to the built-in one, which holds its pnjlim.
        fprintf(f, ".model %s %s", card->name.c_str(), card == &junction ? "d is=1e-14" : card->library->d->name);
        for (auto& [k, v] : card->parameters) fprintf(f, " %s=%.17g", k.c_str(), v);
        fprintf(f, "\n");
    }
    int k = 0;
    auto n = [&](int i) { return c.node_names[i].c_str(); };
    for (auto& [node, volts] : c.held) fprintf(f, "v%d %s 0 dc %.17g\n", k++, n(node), volts);
    for (auto& r : c.resistors) fprintf(f, "r%d %s %s %.17g\n", k++, n(r.a), n(r.b), r.ohms);
    for (auto& i : c.currents) fprintf(f, "i%d %s %s dc %.17g\n", k++, n(i.a), n(i.b), i.amperes);
    for (auto& d : c.devices) {
        fprintf(f, "%s%d", d.card == &junction ? "d" : "n", k++);
        for (int t : d.terminals) fprintf(f, " %s", n(t));
        fprintf(f, " %s", d.card->name.c_str());
        for (auto& [p, v] : d.parameters) fprintf(f, " %s=%.17g", p.c_str(), v);
        fprintf(f, "\n");
    }
    for (auto& [node, volts] : c.nodesets) fprintf(f, ".nodeset v(%s)=%.17g\n", n(node), volts);
    fprintf(f, ".options klu\n.control\npre_osdi %s\n", (c.devices.empty() ? psp : *c.devices[0].card->library).path.c_str());
    fprintf(f, "option numdgt=15\nop\nrusage all\nprint all\nquit\n.endc\n.end\n");
    fclose(f);
}

// ---- Newton ----

struct Simulation {
    Circuit c;
    int n = 0;
    std::vector<int> start, row;                                // compressed columns
    Vec entry;
    std::vector<int> diagonal;
    Vec right, x;
    double diagonal_gmin = 0, factor = 1;
    Vec last_point;                                             // from=last: a sweep's pseudo-transient starts at its last point
    Vec anchor;                                                 // pseudo-transient: where the node capacitors stood
    const bool eliminate = number("elim", 0);
    std::vector<std::vector<int>> inside;                       // by device: its own internal unknowns
    long local_iterations = 0;
    bool ladder = false;
    long iterations = 0, limited = 0, factors = 0;
    double largest_move = 0;
    long over_10 = 0, over_1000 = 0;
    klu_common common;
    klu_symbolic* symbolic = nullptr;
    struct Junction { int a, k; double last = 0, seen = 1e12; };   // seen: ohms of the rest of the circuit between its ends
    std::vector<Junction> junctions;                            // for the limiters that live outside the model
    std::vector<double> driving;                                // the diagonal of the inverse, for the load line
    std::string limiter = word("limiter", "none"), rule = word("rule", "none"), where = word("where", "all"), floor = word("floor", "node");
    double bound = number("bound", 1.2);
    int least = number("least", 100);

    double* place(int r, int col) { for (int p = start[col]; p < start[col + 1]; p++) if (row[p] == r) return &entry[p]; fprintf(stderr, "no entry\n"); exit(2); }

    void prepare() {
        std::vector<std::vector<std::pair<int, int>>> jacobian;
        for (Device& d : c.devices) {
            const OsdiDescriptor* o = d.card->library->d;
            OsdiInitInfo info{};
            if (!d.card->model) {
                d.card->model = calloc(1, o->model_size);
                for (auto& [k, v] : d.card->parameters) set(o, nullptr, d.card->model, k, v);
                OsdiSimParas s = simulator();
                o->setup_model(nullptr, d.card->model, &s, &info);
                if (info.num_errors) { fprintf(stderr, "the model refuses its card\n"); exit(2); }
            }
            d.instance = calloc(1, o->instance_size);
            for (auto& [k, v] : d.parameters) set(o, d.instance, d.card->model, k, v);
            OsdiSimParas s = simulator();
            info = {};
            o->setup_instance(nullptr, d.instance, d.card->model, 300.15, d.terminals.size(), &s, &info);
            if (info.num_errors) { fprintf(stderr, "the model refuses an instance\n"); exit(2); }
            // Collapse as osdisetup.c.
            uint32_t* map = (uint32_t*)((char*)d.instance + o->node_mapping_offset);
            const bool* collapsed = (bool*)((char*)d.instance + o->collapsed_offset);
            const uint32_t terminals = d.terminals.size();
            uint32_t left = o->num_nodes;
            for (uint32_t i = 0; i < o->num_nodes; i++) map[i] = i;
            for (uint32_t i = 0; i < o->num_collapsible; i++) {
                if (!collapsed[i]) continue;
                uint32_t from = o->collapsible[i].node_1, to = o->collapsible[i].node_2;
                if (map[from] < terminals && (to == UINT32_MAX || map[to] < terminals || map[to] == UINT32_MAX)) continue;
                if (to != UINT32_MAX && map[from] < map[to]) std::swap(from, to);
                from = map[from];
                if (to != UINT32_MAX) to = map[to];
                for (uint32_t j = 0; j < o->num_nodes; j++) { if (map[j] == from) map[j] = to; else if (map[j] > from && map[j] != UINT32_MAX) map[j]--; }
                left--;
            }
            inside.emplace_back();
            std::vector<int> ids(d.terminals.begin(), d.terminals.end());
            for (uint32_t i = terminals; i < left; i++) {
                ids.push_back(c.node_names.size());
                inside.back().push_back(c.node_names.size());
                bool flow = false;
                for (uint32_t j = 0; j < o->num_nodes; j++) if (map[j] == i) flow |= o->nodes[j].is_flow;
                c.node_names.push_back("#"); c.is_flow.push_back(flow); c.internal.push_back(1);
            }
            for (uint32_t i = 0; i < o->num_nodes; i++) map[i] = map[i] == UINT32_MAX ? 0 : ids[map[i]];
            std::vector<std::pair<int, int>> at;
            for (uint32_t e = 0; e < o->num_jacobian_entries; e++) at.push_back({(int)map[o->jacobian_entries[e].nodes.node_1], (int)map[o->jacobian_entries[e].nodes.node_2]});
            jacobian.push_back(at);
            if (d.card == &junction) junctions.push_back({d.terminals[0], d.terminals[1]});
        }
        n = c.node_names.size();
        std::vector<std::vector<int>> columns(n);
        for (int i = 0; i < n; i++) columns[i].push_back(i);
        for (auto& list : jacobian) for (auto [r, col] : list) columns[col].push_back(r);
        for (auto& r : c.resistors) { columns[r.a].push_back(r.b); columns[r.b].push_back(r.a); }
        start.push_back(0);
        for (auto& col : columns) { std::sort(col.begin(), col.end()); col.erase(std::unique(col.begin(), col.end()), col.end()); row.insert(row.end(), col.begin(), col.end()); start.push_back(row.size()); }
        entry.assign(row.size(), 0);
        for (int i = 0; i < n; i++) diagonal.push_back(place(i, i) - entry.data());
        for (size_t k = 0; k < c.devices.size(); k++) {
            double** pointers = (double**)((char*)c.devices[k].instance + c.devices[k].card->library->d->jacobian_ptr_resist_offset);
            for (size_t e = 0; e < jacobian[k].size(); e++) pointers[e] = place(jacobian[k][e].first, jacobian[k][e].second);
        }
        klu_defaults(&common);
        x.assign(n, 0);
        driving.assign(n, 0);
    }

    // The point the junctions are evaluated at may differ from the iterate; the model is then linear between the two.
    void limit_junctions(std::vector<double>& at, bool& moved) {
        static const double vt = 0.025864, critical = vt * std::log(vt / (std::sqrt(2.) * 1e-14));
        for (Junction& j : junctions) {
            double now = x[j.a] - x[j.k];
            const double old = j.last, asked = now;
            if (limiter == "pnjlim") {
                if (now > critical && std::fabs(now - old) > 2 * vt) now = old > 0 ? (1 + (now - old) / vt > 0 ? old + vt * std::log(1 + (now - old) / vt) : critical) : vt * std::log(now / vt);
            } else if (limiter == "loadline" && now > critical && std::fabs(now - old) > 2 * vt) {
                // v + k phi(v) = v_N + k i_lin(v_N): the junction's curve against what the linearised rest offers it.
                const double conductance = std::max(1e-12, 1e-14 / vt * std::exp(std::min(old, 1.) / vt)), current = 1e-14 * (std::exp(std::min(old, 1.) / vt) - 1);
                const double line = current + conductance * (asked - old), k = word("seen", "exact") == "exact" ? j.seen : resistance(j);
                double low = std::min(old, 0.), high = asked;
                for (int s = 0; s < 80; s++) { const double v = .5 * (low + high); (v + k * 1e-14 * (std::exp(std::min(v / vt, 200.)) - 1) < asked + k * line ? low : high) = v; }
                now = .5 * (low + high);
            }
            j.last = now;
            if (std::fabs(now - asked) > 1e-12) { moved = true; }
            at.push_back(now);
        }
    }
    double resistance(const Junction& j) const {                // what the rest of the circuit looks like to the junction
        double g = 0;
        for (auto& r : c.resistors) if ((r.a == j.a) != (r.b == j.a) || (r.a == j.k) != (r.b == j.k)) g += 1 / r.ohms;
        return g > 0 ? 1 / g : 1e12;
    }

    // The internal nodes of every device, with its terminals held: they meet no other device.
    void solve_inside() {
        OsdiSimInfo info{};
        info.paras = simulator();
        Vec state(64);
        info.prev_state = info.next_state = state.data();
        info.flags = CALC_RESIST_JACOBIAN | CALC_RESIST_RESIDUAL | ANALYSIS_DC | ANALYSIS_STATIC | CALC_OP;
        for (size_t k = 0; k < c.devices.size(); k++) {
            const std::vector<int>& own = inside[k];
            const int m = own.size();
            if (!m) continue;
            Device& d = c.devices[k];
            const OsdiDescriptor* o = d.card->library->d;
            for (int iteration = 0; iteration < 20; iteration++) {
                std::fill(entry.begin(), entry.end(), 0);
                Vec f(n, 0);
                info.prev_solve = x.data();
                o->eval(nullptr, d.instance, d.card->model, &info);
                o->load_jacobian_resist(d.instance, d.card->model);
                o->load_residual_resist(d.instance, d.card->model, f.data());
                local_iterations++;
                Vec a(m * m), y(m);
                for (int r = 0; r < m; r++) { y[r] = -f[own[r]]; for (int q = 0; q < m; q++) for (int p = start[own[q]]; p < start[own[q] + 1]; p++) if (row[p] == own[r]) a[r * m + q] = entry[p]; }
                bool good = true;
                for (int i = 0; i < m && good; i++) {
                    int pivot = i;
                    for (int r = i + 1; r < m; r++) if (std::fabs(a[r * m + i]) > std::fabs(a[pivot * m + i])) pivot = r;
                    if (!(std::fabs(a[pivot * m + i]) > 0)) { good = false; break; }
                    if (pivot != i) { for (int q = 0; q < m; q++) std::swap(a[i * m + q], a[pivot * m + q]); std::swap(y[i], y[pivot]); }
                    for (int r = i + 1; r < m; r++) { const double l = a[r * m + i] / a[i * m + i]; for (int q = i; q < m; q++) a[r * m + q] -= l * a[i * m + q]; y[r] -= l * y[i]; }
                }
                if (!good) break;
                double move = 0;
                for (int i = m - 1; i >= 0; i--) { for (int q = i + 1; q < m; q++) y[i] -= a[i * m + q] * y[q]; y[i] /= a[i * m + i]; }
                for (int i = 0; i < m; i++) { if (!std::isfinite(y[i])) return; const double step = std::min(std::max(y[i], -1.), 1.); x[own[i]] += step; move = std::max(move, std::fabs(step)); }
                if (move < 1e-7) break;
            }
        }
    }

    // Pseudo-arc-length in (x, source `in`): from `x` at `from`, first along `step`, until the source passes `target` on its
    // way out. Each iteration is one system with two right-hand sides (here two calls, counted once).
    bool arc(int in, double from, double target, const Vec& step, double reach) {
        const double way = target > from ? 1 : -1;
        Vec at = x, tangent = step;
        double v = from, dv = target - from, size = reach;
        bool turned = false;
        const auto normal = [&](Vec& t, double& tv) { double sum = tv * tv; for (int i = 1; i < n; i++) if (!c.internal[i]) sum += t[i] * t[i]; const double by = 1 / std::sqrt(sum); for (double& u : t) u *= by; tv *= by; };
        normal(tangent, dv);
        for (int k = 0; k < 4000 && iterations < 100000; k++) {
            double u = v + size * dv;
            x = at;
            for (int i = 1; i < n; i++) x[i] += size * tangent[i];
            bool good = false;
            const long before = iterations;
            for (int tries = 0; tries < 12; tries++) {
                Vec a, z;
                bool stopped;
                const long counted = iterations;
                c.held[in] = u;
                if (!iterate(a, stopped)) break;
                c.held[in] = u + 1e-3;
                if (!iterate(z, stopped)) break;
                iterations = counted + 1;
                double left = size, slope = dv;
                for (int i = 1; i < n; i++) z[i] = (z[i] - a[i]) / 1e-3;
                left -= dv * (u - v);
                for (int i = 1; i < n; i++) if (!c.internal[i]) { left -= tangent[i] * (a[i] - at[i]); slope += tangent[i] * z[i]; }
                const double du = left / slope;
                double worst = std::fabs(du) / 1e-5;
                for (int i = 1; i < n; i++) { const double next = a[i] + du * z[i]; if (!c.internal[i]) worst = std::max(worst, std::fabs(next - x[i]) / (1e-3 * std::max(std::fabs(next), std::fabs(x[i])) + 1e-6)); x[i] = next; }
                u += du;
                if (!std::isfinite(worst) || worst > 1e7) break;
                if (worst <= 1) { good = true; break; }
            }
            if (!good) { size *= .5; if (size < 1e-6) return false; continue; }
            Vec t = x;
            for (int i = 1; i < n; i++) t[i] -= at[i];
            double tv = u - v;
            normal(t, tv);
            if (tv * way < 0) turned = true;
            if (turned && tv * way > 0 && (u - target) * way >= 0) { c.held[in] = target; return newton(100, false); }
            tangent = t; dv = tv; at = x; v = u;
            if (iterations - before <= 3) size = std::min(size * 2, .5);
        }
        return false;
    }

    // One linear system for the new voltages. False where the matrix is singular or the answer no number.
    bool iterate(Vec& next, bool& stopped) {
        std::fill(entry.begin(), entry.end(), 0);
        right.assign(n, 0);
        OsdiSimInfo info{};
        info.paras = simulator();
        values[4] = factor;
        Vec state(64);
        info.prev_state = info.next_state = state.data();
        info.flags = CALC_RESIST_JACOBIAN | CALC_RESIST_RESIDUAL | ANALYSIS_DC | ANALYSIS_STATIC | CALC_OP;
        stopped = false;
        std::vector<double> at;
        if (limiter != "none") limit_junctions(at, stopped);
        size_t j = 0;
        for (Device& d : c.devices) {
            const OsdiDescriptor* o = d.card->library->d;
            Vec local;
            info.prev_solve = x.data();
            if (!at.empty() && d.card == &junction) { local = x; local[d.terminals[0]] = local[d.terminals[1]] + at[j++]; if (!d.terminals[0]) { local = x; local[d.terminals[1]] = -at[j - 1]; } info.prev_solve = local.data(); }
            o->eval(nullptr, d.instance, d.card->model, &info);
            o->load_jacobian_resist(d.instance, d.card->model);
            o->load_spice_rhs_dc(d.instance, d.card->model, right.data(), info.prev_solve);
        }
        for (auto& r : c.resistors) { const double g = 1 / r.ohms; *place(r.a, r.a) += g; *place(r.b, r.b) += g; *place(r.a, r.b) -= g; *place(r.b, r.a) -= g; }
        for (auto& i : c.currents) { right[i.a] -= factor * i.amperes; right[i.b] += factor * i.amperes; }
        for (int i = 1; i < n; i++) if (!(c.internal[i] && (floor == "flow" || c.is_flow[i]))) { entry[diagonal[i]] += diagonal_gmin; if (!anchor.empty()) right[i] += diagonal_gmin * anchor[i]; }
        if (setting) for (auto& [node, volts] : c.nodesets) hold(node, volts * factor, 1e10);
        for (auto& [node, volts] : c.held) hold(node, volts * factor, 1);
        hold(0, 0, 1);
        if (!symbolic) symbolic = klu_analyze(n, start.data(), row.data(), &common);
        klu_numeric* numeric = klu_factor(start.data(), row.data(), entry.data(), symbolic, &common);
        iterations++; factors++;
        if (!numeric || common.status != KLU_OK) { if (numeric) klu_free_numeric(&numeric, &common); return false; }
        next = right;
        klu_solve(symbolic, numeric, n, 1, next.data(), &common);
        if (limiter == "loadline")                              // the inverse between the junction's ends, its own slope taken out
            for (Junction& j : junctions) {
                Vec z(n, 0);
                z[j.a] += 1; z[j.k] -= 1; z[0] = 0;
                for (auto& [node, volts] : c.held) z[node] = 0;
                klu_solve(symbolic, numeric, n, 1, z.data(), &common);
                const double both = 1 / (z[j.a] - z[j.k]), own = 1e-14 / .025864 * std::exp(std::min(j.last, 1.) / .025864);
                j.seen = both - own > 1e-12 ? 1 / (both - own) : 1e12;
            }
        klu_free_numeric(&numeric, &common);
        for (double v : next) if (!std::isfinite(v)) return false;
        return true;
    }
    bool setting = false;
    void hold(int node, double volts, double scale) {
        for (int col = 0; col < n; col++) for (int p = start[col]; p < start[col + 1]; p++) if (row[p] == node) entry[p] = col == node ? scale : 0;
        right[node] = scale * volts;
    }

    int give_up = 0;                                            // D-ST4: 10 or 3, see KILL.md
    bool newton(int most, bool first) {
        double move2 = 0;
        int taken = 0;
        most = std::max(most, least);
        setting = first && !c.nodesets.empty();
        for (int k = 1;; k++) {
            Vec next;
            bool stopped = false;
            if (eliminate) solve_inside();
            if (!iterate(next, stopped)) return false;
            if (k > most) return false;
            double move = 0;
            bool settled = true;
            const auto is_hot = [&](int i) { return i < (int)thermal.size() && thermal[i]; };
            if (const double most_kelvin = number("thermal", 0); most_kelvin > 0) for (int i = 1; i < n; i++) if (is_hot(i)) {     // SH-limit
                const double d = next[i] - x[i];
                if (std::fabs(d) > most_kelvin) { next[i] = x[i] + std::copysign(most_kelvin + std::log10(std::fabs(d) / most_kelvin), d); stopped = true; limited++; }
            }
            for (int i = 1; i < n; i++) {
                const bool flow = c.is_flow[i] || (c.internal[i] && floor == "flow");
                const double d = std::fabs(next[i] - x[i]);
                if (!flow && !c.is_flow[i] && !is_hot(i)) move = std::max(move, d);
                if (d > 1e-3 * std::max(std::fabs(next[i]), std::fabs(x[i])) + (flow ? 1e-12 : 1e-6)) settled = false;
            }
            largest_move = std::max(largest_move, move);
            over_10 += move > 10; over_1000 += move > 1000;
            if (rule != "none" && move > bound && (where == "all" || ladder)) {
                stopped = true; limited++;
                const double share = bound / move;
                for (int i = 1; i < n; i++) {
                    if (rule == "scale") next[i] = x[i] + share * (next[i] - x[i]);
                    else if (!c.is_flow[i] && !is_hot(i)) next[i] = x[i] + std::min(std::max(next[i] - x[i], -bound), bound);
                }
                for (auto& [node, volts] : c.held) next[node] = volts * factor;     // a source is where it is
            }
            if (settled && !stopped && k > 1) {
                if (!setting) return true;
                setting = false;
            }
            x = next;
            taken++;
            if (give_up == 10 && taken >= 10) return false;
            if (give_up == 3 && taken >= 3 && move > .5 * move2 && move > 1e-3) return false;
            move2 = move;
        }
    }

    // cktop.c: plain, then dynamic gmin, then the sources.
    std::string solve() {
        if (newton(100, true)) return "plain";
        ladder = true;
        const std::string rung = word("ladder", "diagonal");
        if (rung == "transient") {
            if (word("from", "zero") == "last" && !last_point.empty()) x = last_point;
            else { std::fill(x.begin(), x.end(), 0); for (auto& j : junctions) j.last = 0; }
            anchor = x;
            diagonal_gmin = 1;                                  // C / h: a second Newton step is a longer time step
            double grow = 10;
            Vec stood = x;
            for (int k = 0; k < 2000 && iterations < 100000; k++) {
                const long before = iterations;
                if (newton(50, k == 0)) {
                    anchor = stood = x;
                    if (diagonal_gmin < 1e-13) { anchor.clear(); diagonal_gmin = 0; ladder = false; return newton(100, false) ? "transient" : "failed"; }
                    if (iterations - before > 12) grow = std::max(std::sqrt(grow), 1.2); else grow = std::min(grow * std::sqrt(grow), 10.);
                    diagonal_gmin /= grow;
                } else { x = stood; diagonal_gmin *= grow; grow = std::max(std::sqrt(grow), 1.1); diagonal_gmin /= grow; if (grow <= 1.1) break; }
            }
            return "failed";
        }
        double& diagonal_gmin = rung == "device" ? gmin : this->diagonal_gmin;
        double target = 1e-12, step = 10, reached = 1e-2;
        std::fill(x.begin(), x.end(), 0);
        for (auto& j : junctions) j.last = 0;
        diagonal_gmin = reached / step;
        Vec good = x;
        bool first = true, arrived = false;
        for (;;) {
            const long before = iterations;
            if (newton(50, first)) {
                const long used = iterations - before;
                first = false;
                if (diagonal_gmin <= target) { arrived = true; break; }
                good = x;
                if (used <= 50 / 4) step = std::min(step * std::sqrt(step), 10.);
                if (used > 3 * 50 / 4) step = std::max(std::sqrt(step), 1.00005);
                reached = diagonal_gmin;
                if (diagonal_gmin < step * target) { step = diagonal_gmin / target; diagonal_gmin = target; } else diagonal_gmin /= step;
            } else {
                if (step < 1.00005) break;
                step = std::sqrt(std::sqrt(step));
                diagonal_gmin = reached / step;
                x = good;
            }
            if (iterations > 100000) return "endless";
        }
        diagonal_gmin = rung == "device" ? 1e-12 : 0;
        ladder = false;
        if (arrived && newton(100, false)) return "gmin";
        ladder = true;
        std::fill(x.begin(), x.end(), 0);
        factor = 0;
        double done = 0, raise = 1e-3;
        if (!newton(50, true)) return "failed";
        good = x;
        while (done < 1 && raise > 1e-7 && iterations < 100000) {
            factor = std::min(done + raise, 1.);
            const long before = iterations;
            if (newton(50, false)) {
                const long used = iterations - before;
                done = factor; good = x;
                if (used <= 50 / 4) raise *= 1.5;
                if (used > 3 * 50 / 4) raise *= .5;
            } else {
                if (factor - done < 1e-8) break;
                raise = std::min(raise / 10, .01);
                x = good;
            }
        }
        factor = 1;
        return done >= 1 ? "source" : "failed";
    }
};

int main(int argc, char** argv) {
    for (int i = 2; i < argc; i++) { const char* e = strchr(argv[i], '='); if (e) options[std::string(argv[i], e - argv[i])] = e + 1; }
    if (argc < 2) return 2;
    const std::string folder = word("models", "/home/claude/work/osdi-pinned"), other = word("diodes", "/home/claude/work/osdi");
    psp.open(folder + "/psp103.osdi");
    diode_library.open(other + "/diode.osdi");
    nch = {&psp, "nch", {{"type", 1}}};
    pch = {&psp, "pch", {{"type", -1}}};
    bsim.open(folder + "/bsim4va.osdi");
    for (Card* card : {&nres, &pres}) *card = {&bsim, card == &nres ? "nres" : "pres", {{"type", card == &nres ? 1. : -1.}, {"rgatemod", 1}, {"rbodymod", 1}, {"rdsmod", 1}, {"rgeomod", 1}, {"rshg", 5}, {"rsh", 5}}};
    if (std::string(argv[1]).rfind("hot", 0) == 0) { heated.open(word("heated", "/home/claude/work/cc-c-iterations-data/thermal/psp103t.osdi")); hot = {&heated, "hot", {{"type", 1}, {"rtho", number("rth", 1e3)}}}; }
    junction = {&diode_library, "junction", {}};
    Simulation s;
    s.c = build(argv[1]);
    if (options.count("mismatch")) {
        const double off = number("mismatch", .05);
        s.prepare();
        if (s.solve() == "failed") return 1;
        const Vec nominal = s.x;
        long plain = 0, moved = 0, failed = 0;
        double shift = 0;                                       // the farthest a sample's solution lies from the nominal one
        const int samples = number("samples", 20);
        srand48(1);
        for (int k = 0; k < samples; k++) {
            Circuit other = build(argv[1]);
            for (Device& d : other.devices) for (auto& [name, value] : d.parameters) if (name == "w") value *= 1 + off * (2 * drand48() - 1);
            for (int way = 0; way < 2; way++) {
                Simulation t;
                t.c = other;
                t.prepare();
                t.x = nominal;
                if (way == 1) {                                 // one solve on the nominal circuit's factor for the sample's residual
                    Vec next;
                    bool stopped;
                    s.x = nominal;
                    s.iterate(next, stopped);
                    klu_numeric* numeric = klu_factor(s.start.data(), s.row.data(), s.entry.data(), s.symbolic, &s.common);
                    t.iterate(next, stopped);
                    Vec left = t.right;
                    for (int col = 0; col < t.n; col++) for (int p = t.start[col]; p < t.start[col + 1]; p++) left[t.row[p]] -= t.entry[p] * nominal[col];
                    klu_solve(s.symbolic, numeric, s.n, 1, left.data(), &s.common);
                    klu_free_numeric(&numeric, &s.common);
                    for (int i = 0; i < t.n; i++) t.x[i] += left[i];
                    t.iterations = 1;
                }
                if (!t.newton(100, false)) failed++;
                (way ? moved : plain) += t.iterations;
                for (int i = 0; i < t.n; i++) shift = std::max(shift, std::fabs(t.x[i] - nominal[i]));
            }
        }
        printf("{\"circuit\": \"%s\", \"samples\": %d, \"from_nominal\": %.3f, \"predicted\": %.3f, \"failed\": %ld, \"shift\": %.3g}\n", argv[1], samples, double(plain) / samples, double(moved) / samples, failed, shift);
        return 0;
    }
    if (options.count("torn")) {
        s.prepare();
        const double guess = number("torn", 0);
        for (auto& [node, volts] : s.c.held) s.x[node] = volts;
        if (s.c.index.count("vdd")) s.x[s.c.index.at("vdd")] = guess;
        for (int k = 0; s.c.index.count("o" + std::to_string(k)); k++) s.x[s.c.index.at("o" + std::to_string(k))] = k % 2 ? 0 : guess;
        s.give_up = number("giveup", 0);
        const bool good = s.newton(100, false);
        const long spent = s.iterations;
        s.give_up = 0;
        std::string how = "torn";
        if (!good) { std::fill(s.x.begin(), s.x.end(), 0); how = s.solve(); }
        printf("{\"circuit\": \"%s\", \"how\": \"%s\", \"spent\": %ld, \"iterations\": %ld, \"rail\": %.5f}\n", argv[1], how.c_str(), good ? 0 : spent, s.iterations, s.x[s.c.index.at("vdd")]);
        return 0;
    }
    if (options.count("sweep")) {
        s.prepare();
        const int points = number("sweep", 60), in = s.c.index.at("in"), out = s.c.index.at("o0");
        const double top = number("top", 1.2);
        s.c.held[in] = 0;
        s.solve();
        long most = 0, total = 0, ladders = 0, arcs_lost = 0, lost = 0;
        Vec landed;                                             // the output at every point plain Newton failed at
        Vec older = s.x;
        double trips[2] = {-1, -1}, last = s.x[out];
        for (int way = 0; way < 2; way++) for (int k = 1; k <= points; k++) {
            const double v = top * (way ? points - k : k) / points;
            s.c.held[in] = v;
            const long before = s.iterations;
            const Vec from = s.x;
            if (!s.newton(100, false)) { ladders++;
                Vec step = from;
                for (int i = 0; i < s.n; i++) step[i] -= older[i];
                s.x = from;
                if (!number("arc", 0) || !s.arc(in, s.c.held[in] - (way ? -top : top) / points, v, step, number("reach", .02))) { s.c.held[in] = v; s.last_point = from; if (s.solve() == "failed") lost++; arcs_lost++; }
                landed.push_back(s.x[out]);
            }
            older = from;
            total += s.iterations - before;
            most = std::max(most, s.iterations - before);
            if (std::fabs(s.x[out] - last) > .5) trips[way] = v;
            last = s.x[out];
        }
        printf("{\"circuit\": \"%s\", \"points\": %d, \"up\": %.4f, \"down\": %.4f, \"iterations\": %ld, \"most\": %ld, \"ladders\": %ld, \"without_arc\": %ld, \"failed\": %ld, \"landed\": [", argv[1], points, trips[0], trips[1], total, most, ladders, arcs_lost, lost);
        for (size_t i = 0; i < landed.size(); i++) printf("%s%.6f", i ? ", " : "", landed[i]);
        printf("]}\n");
        return 0;
    }
    if (options.count("deck")) { write_deck(s.c, options["deck"]); return 0; }
    const int outer = s.c.node_names.size();
    s.prepare();
    const std::string how = s.solve();
    printf("{\"circuit\": \"%s\", \"how\": \"%s\", \"iterations\": %ld, \"limited\": %ld, \"over_10V\": %ld, \"over_1kV\": %ld, \"largest\": %.3g, \"unknowns\": %d, \"inner\": %.2f", argv[1], how.c_str(), s.iterations, s.limited, s.over_10, s.over_1000, s.largest_move, s.n - 1, double(s.local_iterations) / std::max<size_t>(1, s.c.devices.size()));
    if (number("again", 0)) {                                   // does plain Newton stay where this ended?
        const Vec end = s.x;
        s.rule = "none"; s.limiter = "none";
        const bool stays = s.newton(100, false);
        double away = 0;
        for (int i = 1; i < s.n; i++) away = std::max(away, std::fabs(end[i] - s.x[i]));
        printf(", \"stays\": %s, \"away\": %.3g", stays ? "true" : "false", away);
    }
    if (number("print", 0)) { printf(", \"volts\": {"); for (int i = 1; i < outer; i++) printf("%s\"%s\": %.15g", i > 1 ? ", " : "", s.c.node_names[i].c_str(), s.x[i]); printf("}"); }
    printf("}\n");
}
