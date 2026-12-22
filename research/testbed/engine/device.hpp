// The transistor behind one function, and the limiting of ngspice 45.2 (devsup.c, b4ld.c).
#pragma once
#include "circuit.hpp"
#include <string>

// A device's linear model at the point it was last evaluated at: currents and charges into each terminal
// (drain, gate, source, bulk) with their partials, row major.
struct Linear { double at[4]; double f[4], g[16], q[4], c[16]; };

// What a device carries from iterate to iterate: the point it stands at (ngspice's state vector: the iterate after
// limiting) and its linear model. The two points differ only where an idea did not evaluate.
struct DeviceState { double point[4]; Linear model; };

Card make_card(const std::string& description);         // "bsim4va <uses> geometry a=1 ... parameters b=2 ..."

// Evaluates `count` points of one card; `out` is f, g, q, c. Use Run::evaluate_devices, which counts.
void evaluate_points(const Card& card, size_t count, const double (*points)[4], double (*out)[40]);
double threshold_at(const Card& card, const double point[4]);   // b4ld.c's `von`
double cold_gate(const Card& card);                             // b4ld.c's MODEINITJCT gate voltage

struct Limited { bool moved, junction; };               // moved: `point` differs from the iterate; junction: pnjlim's flag
// ngspice's limiting of the iterate `x` (4 terminal voltages) against the device's previous point.
Limited limit_point(double sign, double threshold, const double x[4], const double previous[4], double point[4]);
