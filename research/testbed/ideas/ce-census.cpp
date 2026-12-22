// idea: ce-census
// name: What each way of skipping an evaluation could save at most (a measurement, not an idea)
// changes: nothing: every device is evaluated as ngspice does, and beside it each candidate is asked whether the point
//          just evaluated could have come from what the candidate had kept. The answer is judged by the true error,
//          which no real test knows: these are upper bounds
// class: bitwise
// bench: tran
// hooks: evaluate (wraps)
// term: evaluations
// options: theta=0.01: the error allowed in a terminal's current and charge, as a share of the larger of ngspice's
//          current tolerance and of reltol x chgtol a step, which is what its truncation test allows (before trtol)
// kill: none, it measures
#include "../engine/run.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <unordered_map>
#include <unordered_set>

namespace {

struct Allowed { double current, charge; };

// The worst terminal of the first-order model `m` at `v` against the truth, over what is allowed. Both see the point
// relative to the source, since nothing depends on the common level.
double over(const Linear& m, const Linear& truth, const Allowed& allowed, const Linear* before = nullptr) {
    double d[4], worst = 0;
    const double level = truth.at[2] - m.at[2];
    for (int k = 0; k < 4; k++) d[k] = truth.at[k] - m.at[k] - level;
    double along = 0;       // the share of the last move, for the second-order term
    double last[4];
    if (before) {
        double dot = 0, square = 0;
        for (int k = 0; k < 4; k++) { last[k] = (m.at[k] - m.at[2]) - (before->at[k] - before->at[2]); dot += last[k] * d[k]; square += last[k] * last[k]; }
        along = square > 1e-18 ? dot / square : 0;
    }
    for (int r = 0; r < 4; r++) {
        double f = m.f[r], q = m.q[r];
        for (int k = 0; k < 4; k++) { f += m.g[4 * r + k] * d[k]; q += m.c[4 * r + k] * d[k]; }
        if (before) for (int k = 0; k < 4; k++) {
            f += .5 * along * (m.g[4 * r + k] - before->g[4 * r + k]) * d[k];
            q += .5 * along * (m.c[4 * r + k] - before->c[4 * r + k]) * d[k];
        }
        worst = std::max({worst, std::fabs(f - truth.f[r]) / allowed.current, std::fabs(q - truth.q[r]) / allowed.charge});
    }
    return worst;
}

const int kept_most = 16;
struct Kept { std::vector<Linear> last; };       // newest first

struct Census {
    std::vector<Kept> own;                       // per device: its own references, first order, only the newest used
    std::vector<Kept> second, two, four, sixteen;
    std::vector<Linear> exact;                   // reference of the vntol rule
    std::vector<char> known;
    struct Hash { size_t operator()(const std::array<int, 4>& k) const { size_t h = 0; for (int v : k) h = h * 1000003u + (unsigned)v; return h; } };
    std::unordered_map<std::array<int, 4>, std::vector<Linear>, Hash> table;
};

} // namespace

IDEA(census, "ce-census") {
    auto c = std::make_shared<Census>();
    const double theta = run.option("theta", .01), cell = run.option("cell", .02);
    run.hooks.evaluate.wrap([=](auto inner) {
        return [=](Run& run, Lane& lane) {
            inner(run, lane);
            const size_t count = lane.device.size();
            if (c->known.empty()) { for (auto* v : {&c->own, &c->second, &c->two, &c->four, &c->sixteen}) v->resize(count); c->exact.resize(count); c->known.assign(count, 0); }
            auto& note = run.count.notes;
            std::unordered_set<std::string> states;
            long awake = 0;
            for (size_t i = 0; i < count; i++) {
                const Linear& now = lane.device[i].model;
                const Tolerances& t = run.tolerance;
                double current = 0, charge = 0;
                for (int r = 0; r < 4; r++) { current = std::max(current, std::fabs(now.f[r])); charge = std::max(charge, std::fabs(now.q[r])); }
                const Allowed allowed{theta * std::max(t.rel * current + t.current, t.rel * t.charge / lane.h), theta * t.rel * std::max(charge, t.charge)};
                auto keep = [&](Kept& k, size_t most) { k.last.insert(k.last.begin(), now); if (k.last.size() > most) k.last.pop_back(); };

                double move = 0;
                for (int k = 0; k < 4; k++) move = std::max(move, std::fabs(now.at[k] - c->exact[i].at[k]));
                const bool crossed = (now.at[0] >= now.at[2]) != (c->exact[i].at[0] >= c->exact[i].at[2]);
                const bool moved = !c->known[i] || crossed || move > t.volt;
                if (moved) {
                    c->exact[i] = now;
                    awake++;
                    // One evaluation a distinct state: card and voltages from the source, to vntol.
                    long key[4] = {run.circuit.devices[i].card, 0, 0, 0};
                    for (int k = 0, j = 1; k < 4; k++) if (k != 2) key[j++] = std::lround((now.at[k] - now.at[2]) / t.volt);
                    states.insert(std::string((const char*)key, sizeof key));
                }
                c->known[i] = 1;

                if (c->own[i].last.empty() || over(c->own[i].last[0], now, allowed) > 1) { note["first_order"]++; keep(c->own[i], 1); }
                if (c->second[i].last.size() < 2 || over(c->second[i].last[0], now, allowed, &c->second[i].last[1]) > 1) { note["second_order"]++; keep(c->second[i], 2); }
                for (auto [who, most, name] : {std::tuple{&c->two, 2, "own_2"}, {&c->four, 4, "own_4"}, {&c->sixteen, kept_most, "own_16"}}) {
                    Kept& k = (*who)[i];
                    if (std::none_of(k.last.begin(), k.last.end(), [&](const Linear& m) { return over(m, now, allowed) <= 1; })) { note[name]++; keep(k, most); }
                }
                // One table for all devices of a card: any reference in the cells around.
                int at[4] = {run.circuit.devices[i].card, 0, 0, 0};
                for (int k = 0, j = 1; k < 4; k++) if (k != 2) at[j++] = std::floor((now.at[k] - now.at[2]) / cell);
                bool found = false;
                for (int n = 0; n < 27 && !found; n++) {
                    auto entry = c->table.find({at[0], at[1] + n % 3 - 1, at[2] + n / 3 % 3 - 1, at[3] + n / 9 - 1});
                    if (entry == c->table.end()) continue;
                    for (const Linear& m : entry->second) if (over(m, now, allowed) <= 1) { found = true; break; }
                }
                if (!found) { note["table"]++; c->table[{at[0], at[1], at[2], at[3]}].push_back(now); }
            }
            note["vntol"] += awake;
            note["vntol_distinct"] += states.size();
            note["all"] += count;
        };
    });
}
