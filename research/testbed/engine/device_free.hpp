// A held factor that no device's state enters: wires, capacitances and a mean conductance of each kind of transistor.
#pragma once
#include "stale.hpp"
#include <algorithm>
#include <cmath>

struct DeviceFree : StaleSolver {
    int mean;               // 1: a mean conductance between each drain and source; 0: none
    DeviceFree(Run& r, StaleOptions o) : StaleSolver(r, std::move(o)), mean(r.option("mean", 1)) {}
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
