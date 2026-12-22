// A circuit as the testbed reads it: nodes, grounded sources, BSIM4 transistors, resistors, capacitors, one analysis.
// Ground is node 0. A node a source holds is not an unknown (every source of the cases has its minus at ground).
#pragma once
#include <array>
#include <map>
#include <string>
#include <vector>

using Vec = std::vector<double>;
using Ints = std::vector<int>;

struct Source {
    int node = 0;
    bool is_dc = true;
    double value = 0;                                   // dc
    double low = 0, high = 0, delay = 0, rise = 0, fall = 0, width = 0, period = 1;  // pulse
    double at(double t) const;
};

struct Device { int card; int node[4]; double sign; };  // drain, gate, source, bulk; sign -1 for a p-channel device
struct TwoTerminal { int a, b; double value; };         // ohms or farads
struct Nodeset { int node; double volts; };

struct Analysis {
    enum Kind { Op, Dc, Tran } kind = Op;
    double print_step = 0, end = 0;                     // tran
    int source = 0; double start = 0, stop = 0, step = 0;  // dc
};

// Compressed rows over every node (sources and ground too: their rows give the source currents).
struct Pattern {
    Ints row_start, column;
    int find(int row, int col) const;                   // the slot, which must exist
    size_t entries() const { return column.size(); }
};

struct Card { double* words; double sign; int kernel; };

struct Circuit {
    std::string name;
    std::vector<std::string> node_names;
    std::vector<Source> sources;
    std::vector<Card> cards;
    std::vector<Device> devices;
    std::vector<TwoTerminal> resistors, capacitors;
    std::vector<Nodeset> nodesets;
    Analysis analysis;

    int nodes = 0, unknowns = 0;
    Ints source_of, unknown_of, node_of;                // node -> source or -1; node -> unknown or -1; unknown -> node
    Pattern pattern;
    std::vector<std::array<int, 16>> device_slots;      // row major over (d, g, s, b)
    std::vector<std::array<int, 4>> resistor_slots, capacitor_slots;  // aa ab ba bb
    std::vector<Ints> devices_at;                       // node -> devices with a terminal there

    // Charge sites, what ngspice bounds the step by: gate, drain and bulk of each device, then the capacitors.
    size_t sites() const { return 3 * devices.size() + capacitors.size(); }

    static Circuit read(const std::string& path);
};
