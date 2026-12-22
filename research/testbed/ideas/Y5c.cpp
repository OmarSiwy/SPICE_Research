// idea: Y5c
// name: Device-free symmetric factor as preconditioner
// changes: the held factor is of the wires and capacitors alone, with a mean conductance between each drain and source
//          (mean=1; 0 leaves the devices out): symmetric, in f32, one for each length of step, good for every state
// class: tolerance
// bench: tran
// hooks: the linear solver
// term: factor_pairs
// kill: at ngspice's own steps on real layouts (digital_pll, caravel_clocking, mgmt_protect): over 10 sweeps an
//       iteration, or on mgmt_protect dearer than es-stale in measured time of factor plus solve
// options: mean, shelf (factors held), same_a (how near a step's coefficient must be), and those of engine/stale.hpp
#include "../engine/stale.hpp"
#include <cmath>

namespace {

struct DeviceFree : StaleSolver {
    using StaleSolver::StaleSolver;
    int mean = 1;
    void held_values(const Lane* lane, const Vec& values, Vec& held) override {
        if (!lane) { held = values; return; }
        const Circuit& c = run.circuit;
        held.assign(values.size(), 0);
        auto put = [&](int slot, double v) { if (run.entry_of_slot[slot] >= 0) held[run.entry_of_slot[slot]] += v; };
        for (size_t i = 0; i < c.resistors.size(); i++) { const double g = 1 / c.resistors[i].value; const auto& s = c.resistor_slots[i]; put(s[0], g); put(s[1], -g); put(s[2], -g); put(s[3], g); }
        const double a = lane->formula.a;
        for (size_t i = 0; i < c.capacitors.size(); i++) { const double g = a * c.capacitors[i].value; const auto& s = c.capacitor_slots[i]; put(s[0], g); put(s[1], -g); put(s[2], -g); put(s[3], g); }
        Vec sum(c.cards.size(), 0), met(c.cards.size(), 0);
        for (size_t i = 0; i < c.devices.size(); i++) { sum[c.devices[i].card] += std::fabs(lane->device[i].model.g[0]); met[c.devices[i].card]++; }
        for (size_t i = 0; i < c.devices.size(); i++) {
            const auto& s = c.device_slots[i];
            const auto& m = lane->device[i].model;
            // The device's own capacitances, made symmetric, as six branches.
            for (int p = 0; p < 4; p++) for (int q = p + 1; q < 4; q++) {
                const double g = std::max(0.0, -a * (m.c[4 * p + q] + m.c[4 * q + p]) / 2);
                put(s[4 * p + p], g); put(s[4 * p + q], -g); put(s[4 * q + p], -g); put(s[4 * q + q], g);
            }
            const double g = (mean ? sum[c.devices[i].card] / met[c.devices[i].card] : 0) + 1e-9;
            put(s[0], g); put(s[2], -g); put(s[8], -g); put(s[10], g);
        }
    }
};

} // namespace

IDEA(Y5c, "Y5c") {
    StaleOptions o = StaleOptions::from(run);
    o.symmetric = true;
    auto solver = std::make_shared<DeviceFree>(run, o);
    solver->mean = run.option("mean", 1);
    run.install_solver(idea, solver);
}
