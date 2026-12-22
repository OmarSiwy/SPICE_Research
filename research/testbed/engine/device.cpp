#include "device.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <sstream>

// model/lib.zig
extern "C" {
size_t card_words();
void card_init(double*);
int card_set(double*, const char*, double);
int card_finish(double*);
int card_kernel(double*);
void evaluate(const double*, int, size_t, const double (*)[4], double (*)[40]);
double threshold(const double*, const double*);
double cold_gate(const double*);
}

Card make_card(const std::string& description) {
    Card card{(double*)std::aligned_alloc(64, (card_words() * 8 + 63) / 64 * 64), 1, 0};
    card_init(card.words);
    std::istringstream in(description);
    std::string word;
    std::vector<std::pair<std::string, double>> parameters, geometry, *into = &parameters;
    while (in >> word) {
        size_t equals = word.find('=');
        if (word == "geometry") into = &geometry;
        else if (word == "parameters") into = &parameters;
        else if (equals != std::string::npos) into->push_back({word.substr(0, equals), std::atof(word.c_str() + equals + 1)});
    }
    for (auto* list : {&parameters, &geometry})
        for (auto& [name, value] : *list) {
            if (card_set(card.words, name.c_str(), value)) { std::fprintf(stderr, "the model refuses %s\n", name.c_str()); std::exit(2); }
            if (name == "type") card.sign = value < 0 ? -1 : 1;
        }
    if (card_finish(card.words)) { std::fprintf(stderr, "the model refuses a card\n"); std::exit(2); }
    const char* pinned = std::getenv("TESTBED_KERNEL");  // 0: VerA's own evaluation, for checking the kernels
    card.kernel = pinned ? std::atoi(pinned) : card_kernel(card.words);
    return card;
}

void evaluate_points(const Card& card, size_t count, const double (*points)[4], double (*out)[40]) { evaluate(card.words, card.kernel, count, points, out); }
double threshold_at(const Card& card, const double point[4]) { return threshold(card.words, point); }
double cold_gate(const Card& card) { return cold_gate(card.words); }

static double limit_gate(double now, double old, double vto) {           // DEVfetlim
    const double high = std::fabs(2 * (old - vto)) + 2, low = std::fabs(old - vto) + 1, far = vto + 3.5, move = now - old;
    if (old >= vto) {
        if (old >= far) {
            if (move <= 0) { if (now >= far) { if (-move > low) now = old - low; } else now = std::max(now, vto + 2); }
            else if (move >= high) now = old + high;
        } else now = move <= 0 ? std::max(now, vto - .5) : std::min(now, vto + 4);
    } else if (move <= 0) { if (-move > high) now = old - high; }
    else if (now <= vto + .5) { if (move > low) now = old + low; }
    else now = vto + .5;
    return now;
}

static double limit_drain(double now, double old) {                      // DEVlimvds
    if (old >= 3.5) { if (now > old) now = std::min(now, 3 * old + 2); else if (now < 3.5) now = std::max(now, 2.); }
    else now = now > old ? std::min(now, 4.) : std::max(now, -.5);
    return now;
}

static double limit_junction(double now, double old, bool& limited) {    // DEVpnjlim at 27 C and BSIM4's default saturation current
    static const double vt = 0.025852, critical = vt * std::log(vt / (1.41421356 * 1e-14));
    if (now > critical && std::fabs(now - old) > 2 * vt) {
        if (old > 0) { double a = (now - old) / vt; now = a > 0 ? old + vt * (2 + std::log(a - 2)) : old - vt * (2 + std::log(2 - a)); }
        else now = vt * std::log(now / vt);
        limited = true;
    } else if (now < 0) {
        double least = old > 0 ? -old - 1 : 2 * old - 1;
        if (now < least) { now = least; limited = true; }
    }
    return now;
}

Limited limit_point(double sign, double von, const double x[4], const double previous[4], double point[4]) {
    double vds = sign * (x[0] - x[2]), vgs = sign * (x[1] - x[2]), vbs = sign * (x[3] - x[2]);
    const double vds0 = vds, vgs0 = vgs, vbs0 = vbs;
    const double old_ds = sign * (previous[0] - previous[2]), old_gs = sign * (previous[1] - previous[2]), old_bs = sign * (previous[3] - previous[2]);
    bool junction = false;
    double vgd = vgs - vds;
    if (old_ds >= 0) { vgs = limit_gate(vgs, old_gs, von); vds = limit_drain(vgs - vgd, old_ds); }
    else { vgd = limit_gate(vgd, old_gs - old_ds, von); vds = -limit_drain(-(vgs - vgd), -old_ds); vgs = vgd + vds; }
    if (vds >= 0) vbs = limit_junction(vbs, old_bs, junction);
    else vbs = limit_junction(vbs0 - vds0, old_bs - old_ds, junction) + vds;   // b4ld.c takes vbd before vds is limited
    const bool moved = std::fabs(vds - vds0) > 1e-12 || std::fabs(vgs - vgs0) > 1e-12 || std::fabs(vbs - vbs0) > 1e-12;
    for (int k = 0; k < 4; k++) point[k] = x[k];
    if (moved) { point[0] = x[2] + sign * vds; point[1] = x[2] + sign * vgs; point[3] = x[2] + sign * vbs; }
    return {moved, junction};
}
