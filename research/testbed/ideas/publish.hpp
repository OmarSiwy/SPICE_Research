// For ideas that accept a step whose last update has not been evaluated again: the engine publishes the point it
// linearised at, so the update must be put into the lane first.
#pragma once
#include "../engine/run.hpp"
#include <algorithm>

// Moves the lane by its update along the lines it was solved with. Its charges are then those of the linear model, which
// is what the linear system balanced: the next step takes them as its past, so no charge is lost between steps.
inline void take_update(Run& run, Lane& lane) {
    const Circuit& c = run.circuit;
    Vec moved = lane.shift;
    run.multiply(lane.C, lane.dx, moved);
    for (int n = 0; n < c.nodes; n++) { lane.Q[n] += moved[n]; lane.I[n] += lane.formula.a * moved[n]; lane.x[n] += lane.dx[n]; }
    for (size_t i = 0; i < c.devices.size(); i++) {
        DeviceState& state = lane.device[i];
        double charge[4];
        for (int r = 0; r < 4; r++) {
            charge[r] = state.model.q[r];
            for (int k = 0; k < 4; k++) charge[r] += state.model.c[4 * r + k] * (lane.x[c.devices[i].node[k]] - state.model.at[k]);
        }
        for (int k = 0; k < 4; k++) state.point[k] = lane.x[c.devices[i].node[k]];
        lane.charge[3 * i] = charge[1]; lane.charge[3 * i + 1] = charge[0]; lane.charge[3 * i + 2] = charge[3];
    }
    for (size_t i = 0; i < c.capacitors.size(); i++)
        lane.charge[3 * c.devices.size() + i] = c.capacitors[i].value * (lane.x[c.capacitors[i].a] - lane.x[c.capacitors[i].b]);
    // In a window the bound on the next step was formed before the sweep: form it again at the point that is published.
    const size_t k = &lane - run.window.data();
    if (run.window.size() > 1) {
        const Past past{run, k};
        for (size_t s = 0; s < lane.charge.size(); s++) {
            lane.current[s] = lane.formula.a * lane.charge[s];
            for (int j = 1; j <= Formula::depth; j++) if (lane.formula.q[j] != 0 || lane.formula.i[j] != 0) lane.current[s] += lane.formula.q[j] * past(j).charge[s] + lane.formula.i[j] * past(j).current[s];
        }
        run.hooks.bound(run, lane, past);
    }
    std::fill(lane.dx.begin(), lane.dx.end(), 0);               // taken: ce-publish, named after this idea, must not take it again
    const long touched = 16 * c.devices.size() + c.capacitors.size();
    run.count.assembled += touched;
    lane.stamped += touched;
}

// After a breakpoint the history says nothing about the devices' next move.
inline bool after_corner(const Run& run, const Lane& lane) {
    return lane.before.first || lane.step.order == 1 || Past{run, size_t(&lane - run.window.data())}(1).h > 5 * lane.h;
}
