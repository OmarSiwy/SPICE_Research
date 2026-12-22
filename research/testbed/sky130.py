#!/usr/bin/env python3
"""The matrix bench's layouts from their public sources: sign-off files of open chips in, element lists out.

    python3 -I sky130.py <folder> [name ...]     writes <folder>/ckt_<name>.pkl, which layouts.py reads

Sources, all Apache-2.0, fetched at a fixed commit and never stored in this repository: efabless/caravel and
efabless/caravel_mgmt_soc_litex (SPEF parasitics, DEF placement and supply nets), google's sky130_fd_sc_hd (the
transistors of each cell). Real: signal-net resistance, ground and coupling capacitance, connectivity, cell topology,
placement and supply geometry. Synthetic: sheet and via resistances, pads, decap and rail capacitance (the constants
below); device values are layouts.py's. This is round 4's builder (research rounds 3 and 4, lane `bigdesigns`), whose
element lists it reproduces array for array.
"""
import glob
import gzip
import os
import pickle
import re
import subprocess
import sys

import numpy as np

CHIP = ("https://github.com/efabless/caravel", "27cbe49c90ba5362ad52c9968dd98e035c30c74f")
MANAGEMENT = ("https://github.com/efabless/caravel_mgmt_soc_litex", "503eda0790085712ffef7f4ad8934c7daed3237f")
CELLS = ("https://github.com/google/skywater-pdk-libs-sky130_fd_sc_hd", "ac7fb61f06e6470b94e8afdf7c25268f62fbd7b1")
DESIGNS = {"spare_logic_block": CHIP, "gpio_control_block": CHIP, "digital_pll": CHIP, "caravel_clocking": CHIP, "mgmt_protect": CHIP,
           "housekeeping": CHIP, "caravel_core": CHIP, "RAM128": MANAGEMENT, "RAM256": MANAGEMENT, "mgmt_core_wrapper": MANAGEMENT}
GROUND, SUPPLY, SIGNAL = -1, -2, -3          # ground, an ideal supply, an ideal signal source
WIRE, MESH, CELL = 0, 1, 2                   # what a node is
SHEET = {"met1": 0.125, "met2": 0.125, "met3": 0.047, "met4": 0.047, "met5": 0.029}   # ohm a square
VIA, PAD, DRIVER, CELL_RESISTOR = 3.0, 0.5, 100.0, 500.0                             # ohm
RAIL_NODE, DECAP_SITE = 0.1e-15, 1.5e-15                                             # farad


class Elements:
    def __init__(self):
        self.types, self.r, self.c, self.m = [], ([], [], []), ([], [], [], []), ([], [], [], [], [], [])

    def node(self, kind=WIRE):
        self.types.append(kind)
        return len(self.types) - 1

    def resistor(self, i, j, ohms):
        for column, value in zip(self.r, (i, j, max(ohms, 1e-3))):
            column.append(value)

    def capacitor(self, i, j, farads, coupling=False):
        for column, value in zip(self.c, (i, j, farads, coupling)):
            column.append(value)

    def transistor(self, *values):
        for column, value in zip(self.m, values):
            column.append(value)


def read_spef(path):
    """Wires and pins; pins a net lists without a resistor to them are joined to its first connected one."""
    token, parent = {}, []

    def number(text):
        if text not in token:
            token[text] = len(parent)
            parent.append(token[text])
        return token[text]

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    names, resistors, grounded, coupling, pins, cell_of, inputs = {}, [], [], {}, {}, {}, []
    section, unit, listed, net = "header", 1e-12, [], []
    with open(path) as file:
        for line in file:
            words = line.split()
            if line[:1] == "*":
                if line.startswith("*D_NET"):
                    section, listed, net = "net", [], []
                elif line.startswith("*CONN"):
                    section = "conn"
                elif line.startswith("*CAP"):
                    section = "cap"
                elif line.startswith("*RES"):
                    section = "res"
                elif line.startswith("*END"):
                    touched = {n for a, b, _ in net for n in (a, b)}
                    resistors += net
                    if listed:
                        anchor = next((x for x in listed if x in touched), listed[0])
                        for x in listed:
                            if x not in touched and x != anchor and find(x) != find(anchor):
                                parent[find(x)] = find(anchor)
                    section = "idle"
                elif section == "conn" and words[0] == "*I":
                    instance, pin = words[1].rsplit(":", 1)
                    i = number(words[1])
                    listed.append(i)
                    pins.setdefault(instance, {})[pin] = i
                    if "*D" in words:
                        cell_of[instance] = words[words.index("*D") + 1]
                elif section == "conn" and words[0] == "*P":
                    i = number(words[1])
                    listed.append(i)
                    if len(words) > 2 and words[2] == "I":
                        inputs.append(i)
                elif section == "conn":
                    pass
                elif line.startswith("*NAME_MAP"):
                    section = "map"
                elif line.startswith("*PORTS"):
                    section = "ports"
                elif line.startswith("*C_UNIT"):
                    unit = float(words[1]) * {"PF": 1e-12, "FF": 1e-15}[words[2]]
                elif section == "map" and len(words) >= 2:
                    names[words[0]] = words[1].replace("\\", "")
            elif section == "cap" and len(words) == 3:
                grounded.append((number(words[1]), float(words[2]) * unit))
            elif section == "cap" and len(words) == 4:
                a, b = number(words[1]), number(words[2])
                entry = coupling.setdefault((a, b) if a < b else (b, a), [0.0, 0])   # most are listed from both nets
                entry[0] = entry[0] + float(words[3]) * unit if entry[1] else float(words[3]) * unit
                entry[1] += 1
            elif section == "res" and len(words) >= 4:
                net.append((number(words[1]), number(words[2]), float(words[3])))
    roots = np.array([find(i) for i in range(len(parent))], np.int64)
    unique, node = np.unique(roots, return_inverse=True)
    return dict(node=node, nodes=len(unique), resistors=resistors, grounded=grounded, coupling=coupling, pins=pins, cell_of=cell_of, names=names, inputs=inputs)


def cell_reader(folder):
    paths = {os.path.basename(p)[:-6]: p for p in sorted(glob.glob(f"{folder}/cells/*/sky130_fd_sc_hd__*.spice"))}
    known = {}

    def read(cell):
        if cell in known:
            return known[cell]
        known[cell] = None
        if cell in paths:
            lines = []
            with open(paths[cell]) as file:
                for line in file:
                    if line.startswith("+") and lines:
                        lines[-1] += " " + line[1:].strip()
                    else:
                        lines.append(line.strip())
            transistors, resistors = [], []
            for line in lines:
                t = line.split()
                if not t or t[0].lower() == ".subckt":
                    continue
                if t[0][0] in "XxMm" and len(t) >= 6 and "fet" in t[5]:
                    width = next((float(re.sub(r"[^0-9.e+\-]", "", q.split("=")[1])) for q in t if q.lower().startswith("w=")), 650000.0)
                    transistors.append((t[1], t[2], t[3], t[4], "pfet" in t[5], max(width / 650000.0, 0.2)))
                elif t[0][0] in "RrXx" and len(t) >= 4 and "res" in line:
                    resistors.append((t[1], t[2]))
            known[cell] = (transistors, resistors)
        return known[cell]
    return read


def read_def(path):
    """Placement, and the straight pieces and vias of the supply nets."""
    placed, wires, vias, section, net = {}, {}, {}, None, None
    shape = re.compile(r"(?:ROUTED|NEW)\s+(\w+)\s+(\d+)\s+\+\s+SHAPE\s+(\w+)\s+\(\s*(\S+)\s+(\S+)\s*\)\s*(?:\(\s*(\S+)\s+(\S+)\s*\))?\s*(\w+)?")
    component = re.compile(r"^\s*-\s+(\S+)\s+(\S+).*?\+\s+(?:PLACED|FIXED)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)")
    with (gzip.open(path, "rt") if path.endswith(".gz") else open(path)) as file:
        for line in file:
            if line.startswith(("COMPONENTS", "SPECIALNETS", "END ")):
                section = {"C": "components", "S": "nets", "E": None}[line[0]]
            elif section == "components":
                m = component.match(line)
                if m:
                    placed[m.group(1).replace("\\", "")] = (m.group(2), int(m.group(3)), int(m.group(4)))
            elif section == "nets":
                if line.strip().startswith("- "):
                    net = line.split()[1]
                    wires[net], vias[net] = [], set()
                m = shape.search(line)
                if not (m and net):
                    continue
                layer, width, _, x1, y1, x2, y2, via = m.groups()
                x1, y1 = int(x1), int(y1)
                if x2 is None:
                    if via:
                        vias[net].add((x1, y1))
                    continue
                x2, y2 = x1 if x2 == "*" else int(x2), y1 if y2 == "*" else int(y2)
                if abs(x2 - x1) + abs(y2 - y1) < 5000:
                    continue
                if y1 == y2:
                    wires[net].append((layer, "h", y1, min(x1, x2), max(x1, x2), int(width)))
                elif x1 == x2:
                    wires[net].append((layer, "v", x1, min(y1, y2), max(y1, y2), int(width)))
    return placed, wires


def build(spef, definition, cells):
    wire, (placed, wires), cell = read_spef(spef), read_def(definition), cell_reader(cells)
    node, e = [int(n) for n in wire["node"]], Elements()
    for _ in range(wire["nodes"]):
        e.node()
    for a, b, ohms in wire["resistors"]:
        if node[a] != node[b]:
            e.resistor(node[a], node[b], ohms)
    for a, farads in wire["grounded"]:
        e.capacitor(node[a], GROUND, farads)
    for (a, b), (farads, times) in wire["coupling"].items():
        if node[a] != node[b]:
            e.capacitor(node[a], node[b], farads / times, True)
    for a in wire["inputs"]:
        e.resistor(node[a], SIGNAL, DRIVER)

    supply = next(k for k in wires if k.upper() in ("VPWR", "VCCD1", "VDD", "VCCD"))
    ground = next(k for k in wires if k.upper() in ("VGND", "VSSD1", "VSS", "VSSD"))
    mesh, on_wire, rails, top = {}, {}, {}, {}

    def mesh_node(net, piece, at):
        key = (net, piece, at)
        if key not in mesh:
            mesh[key] = e.node(MESH)
            on_wire.setdefault((net, piece), []).append((at, mesh[key]))
        return mesh[key]

    for net in (supply, ground):
        across = [(i, w) for i, w in enumerate(wires[net]) if w[1] == "h"]
        along = [(i, w) for i, w in enumerate(wires[net]) if w[1] == "v"]
        rails[net] = {w[2]: (i, w) for i, w in across if w[0] == "met1"}
        top[net] = max((w[0] for w in wires[net]), key=lambda layer: int(layer[3:]))
        for i, h in across:
            for j, v in along:
                if h[0] != v[0] and h[3] <= v[2] <= h[4] and v[3] <= h[2] <= v[4]:
                    e.resistor(mesh_node(net, i, v[2]), mesh_node(net, j, h[2]), VIA)

    def taps(x, y):
        """The rail of either supply that runs past a cell at this corner."""
        out = []
        for net in (supply, ground):
            row = next((at for at in (y, y + 2720) if at in rails[net]), None)
            if row is None:
                row = min(rails[net], key=lambda at: abs(at - y))
            i, w = rails[net][row]
            out.append(mesh_node(net, i, min(max(x, w[3]), w[4])))
        return out

    for name, (kind, x, y) in placed.items():
        if "decap" in kind:
            plus, minus = taps(x, y)
            e.capacitor(plus, minus, DECAP_SITE * int(kind.rsplit("_", 1)[1]))
    for instance, pins in wire["pins"].items():
        content = cell(wire["cell_of"].get(instance))
        where = placed.get(wire["names"].get(instance, instance))
        if content is None or where is None:
            continue                                       # a macro: its pins load the wires, nothing drives them
        plus, minus = taps(where[1], where[2])
        inside = {}

        def at(port):
            if port in pins:
                return node[pins[port]]
            if port in ("VPWR", "VPB"):
                return plus
            if port in ("VGND", "VNB"):
                return minus
            if port not in inside:
                inside[port] = e.node(CELL)
            return inside[port]
        for drain, gate, source, bulk, p_channel, width in content[0]:
            e.transistor(at(drain), at(gate), at(source), at(bulk), width, p_channel)
        for a, b in content[1]:
            e.resistor(at(a), at(b), CELL_RESISTOR)
    for (net, piece), nodes in on_wire.items():
        w = wires[net][piece]
        nodes.sort()
        for (p, a), (q, b) in zip(nodes[:-1], nodes[1:]):
            e.resistor(a, b, SHEET.get(w[0], 0.1) * (q - p) / w[5])
        for _, a in nodes:
            e.capacitor(a, GROUND, RAIL_NODE)
        if w[0] == top[net]:
            for a in (nodes[0][1], nodes[-1][1]):
                e.resistor(a, SUPPLY if net == supply else GROUND, PAD)
    return dict(types=np.asarray(e.types, np.int8), r=tuple(np.asarray(a) for a in e.r), c=tuple(np.asarray(a) for a in e.c), m=tuple(np.asarray(a) for a in e.m))


def fetch(source, folder, patterns):
    """The files that match, of one repository at its commit; nothing in it is run."""
    url, commit = source
    git = lambda *a: subprocess.run(["git", "-C", folder, *a], check=True)
    if not os.path.isdir(folder):
        subprocess.run(["git", "clone", "-q", "--filter=blob:none", "--no-checkout", url, folder], check=True)
    git("sparse-checkout", "set", "--no-cone", *patterns)
    git("checkout", "-q", commit)
    return folder


def main():
    folder, names = os.path.abspath(sys.argv[1]), sys.argv[2:] or ["gpio_control_block", "digital_pll", "caravel_clocking", "mgmt_protect", "RAM128"]
    os.makedirs(folder, exist_ok=True)
    names = [n for n in names if not os.path.exists(f"{folder}/ckt_{n}.pkl")]
    if not names:
        return
    cells = fetch(CELLS, f"{folder}/cells", ["cells/*/*.spice"])
    for source, name in ((CHIP, "caravel"), (MANAGEMENT, "management")):
        wanted = [n for n in names if DESIGNS[n] is source]
        if not wanted:
            continue
        chip = fetch(source, f"{folder}/{name}", [p for n in wanted for p in (f"/def/{n}.def*", f"/signoff/{n}/openlane-signoff/spef/{n}.nom.spef")])
        for n in wanted:
            definition = next(p for p in (f"{chip}/def/{n}.def", f"{chip}/def/{n}.def.gz") if os.path.exists(p))
            elements = build(f"{chip}/signoff/{n}/openlane-signoff/spef/{n}.nom.spef", definition, cells)
            with open(f"{folder}/ckt_{n}.pkl", "wb") as out:
                pickle.dump(elements, out, protocol=4)
            print(n, len(elements["types"]), "nodes", len(elements["m"][0]), "transistors", flush=True)


if __name__ == "__main__":
    main()
