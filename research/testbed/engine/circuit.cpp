// Reads the description `cases.py` writes (the format of research/vs-ngspice/compare.py, `core_text`).
#include "circuit.hpp"
#include "device.hpp"
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>

double Source::at(double t) const {
    if (is_dc) return value;
    double x = t - delay;
    if (x > period) x -= period * std::floor(x / period);
    if (x <= 0 || x >= rise + width + fall) return low;
    if (x >= rise && x <= rise + width) return high;
    if (x < rise) return low + (high - low) * x / rise;
    return high + (low - high) * (x - rise - width) / fall;
}

int Pattern::find(int row, int col) const {
    for (int p = row_start[row]; p < row_start[row + 1]; p++)
        if (column[p] == col) return p;
    std::fprintf(stderr, "no matrix entry at %d, %d\n", row, col);
    std::abort();
}

static void finish(Circuit& c) {
    c.nodes = c.node_names.size();
    c.source_of.assign(c.nodes, -1);
    c.unknown_of.assign(c.nodes, -1);
    for (size_t s = 0; s < c.sources.size(); s++) c.source_of[c.sources[s].node] = s;
    for (int n = 1; n < c.nodes; n++)
        if (c.source_of[n] < 0) { c.unknown_of[n] = c.unknowns++; c.node_of.push_back(n); }

    std::vector<Ints> rows(c.nodes);
    for (int n = 0; n < c.nodes; n++) rows[n].push_back(n);
    c.devices_at.resize(c.nodes);
    for (size_t i = 0; i < c.devices.size(); i++)
        for (int a : c.devices[i].node) {
            for (int b : c.devices[i].node) rows[a].push_back(b);
            if (c.devices_at[a].empty() || c.devices_at[a].back() != (int)i) c.devices_at[a].push_back(i);
        }
    for (auto* list : {&c.resistors, &c.capacitors})
        for (auto& e : *list) { rows[e.a].push_back(e.b); rows[e.b].push_back(e.a); }
    c.pattern.row_start.push_back(0);
    for (auto& r : rows) {
        std::sort(r.begin(), r.end());
        r.erase(std::unique(r.begin(), r.end()), r.end());
        c.pattern.column.insert(c.pattern.column.end(), r.begin(), r.end());
        c.pattern.row_start.push_back(c.pattern.column.size());
    }
    for (auto& d : c.devices) {
        std::array<int, 16> slots;
        for (int a = 0; a < 4; a++) for (int b = 0; b < 4; b++) slots[4 * a + b] = c.pattern.find(d.node[a], d.node[b]);
        c.device_slots.push_back(slots);
    }
    auto four = [&](const TwoTerminal& e) {
        return std::array<int, 4>{c.pattern.find(e.a, e.a), c.pattern.find(e.a, e.b), c.pattern.find(e.b, e.a), c.pattern.find(e.b, e.b)};
    };
    for (auto& e : c.resistors) c.resistor_slots.push_back(four(e));
    for (auto& e : c.capacitors) c.capacitor_slots.push_back(four(e));
}

// inpeval.c: ngspice reads a number as digits times a power of ten, which is one unit in the last place from the nearest
// double now and then. Times are read as it reads them, since a unit decides whether a corner is known (baseline.cpp).
static double ngspice_number(std::istream& in) {
    std::string text;
    in >> text;
    size_t at = 0;
    double digits = 0;
    int power = 0, exponent = 0;
    const int sign = text[at] == '-' ? -1 : 1;
    if (text[at] == '-' || text[at] == '+') at++;
    for (; at < text.size() && std::isdigit((unsigned char)text[at]); at++) digits = 10 * digits + (text[at] - '0');
    if (at < text.size() && text[at] == '.') for (at++; at < text.size() && std::isdigit((unsigned char)text[at]); at++) { digits = 10 * digits + (text[at] - '0'); power--; }
    if (at < text.size() && text[at] == 'e') {
        const int way = text[++at] == '-' ? -1 : 1;
        if (text[at] == '-' || text[at] == '+') at++;
        for (; at < text.size() && std::isdigit((unsigned char)text[at]); at++) exponent = 10 * exponent + (text[at] - '0');
        exponent *= way;
    }
    return sign * digits * std::pow(10., (double)(power + exponent));
}

Circuit Circuit::read(const std::string& path) {
    Circuit c;
    std::ifstream file(path);
    if (!file) { std::fprintf(stderr, "cannot read %s\n", path.c_str()); std::exit(2); }
    c.name = path;
    std::map<std::string, int> index, card_index;
    auto node = [&](const std::string& name) {
        auto found = index.find(name);
        if (found != index.end()) return found->second;
        int id = c.node_names.size();
        c.node_names.push_back(name);
        return index[name] = id;
    };
    node("0");
    std::string line;
    while (std::getline(file, line)) {
        std::istringstream in(line);
        std::string kind, a, b;
        in >> kind;
        if (kind == "node") { in >> a; node(a); }
        else if (kind == "card") { std::string name, rest; in >> name; std::getline(in, rest); card_index[name] = c.cards.size(); c.cards.push_back(make_card(rest)); }
        else if (kind == "vdc" || kind == "vpulse") {
            Source s;
            in >> a >> b;
            if (b != "0") { std::fprintf(stderr, "a source must have its minus at ground\n"); std::exit(2); }
            s.node = node(a);
            s.is_dc = kind == "vdc";
            if (s.is_dc) in >> s.value;
            else { for (double* v : {&s.low, &s.high, &s.delay, &s.rise, &s.fall, &s.width, &s.period}) *v = ngspice_number(in); s.value = s.low; }
            c.sources.push_back(s);
        }
        else if (kind == "r" || kind == "c") { double v; in >> a >> b >> v; int na = node(a), nb = node(b); (kind == "r" ? c.resistors : c.capacitors).push_back({na, nb, v}); }
        else if (kind == "m") {
            std::string name, t[4];
            in >> name >> t[0] >> t[1] >> t[2] >> t[3];
            Device d;
            d.card = card_index.at(name);
            d.sign = c.cards[d.card].sign;
            for (int k = 0; k < 4; k++) d.node[k] = node(t[k]);
            c.devices.push_back(d);
        }
        else if (kind == "nodeset") { double v; in >> a >> v; c.nodesets.push_back({node(a), v}); }
        else if (kind == "tran") { c.analysis.kind = Analysis::Tran; c.analysis.print_step = ngspice_number(in); c.analysis.end = ngspice_number(in); }
        else if (kind == "dc") { c.analysis.kind = Analysis::Dc; in >> c.analysis.source >> c.analysis.start >> c.analysis.stop >> c.analysis.step; }
        else if (kind == "op") c.analysis.kind = Analysis::Op;
    }
    finish(c);
    return c;
}
