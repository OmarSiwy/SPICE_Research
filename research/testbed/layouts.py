#!/usr/bin/env python3
"""The sequences of the matrix bench: real patterns with the values of a run.

    python3 -I layouts.py [name ...]     writes $TESTBED_DATA/matrices/<name>.matrices

Layouts are round 4's extracted sky130 blocks (/home/claude/work/r4/bigdesigns: real wires, coupling, cells and
placement; synthetic device values, REPORT.md 1.1). Their files are untrusted: they are read here, from outside their
folder, by an unpickler that builds arrays and nothing else. A run is `COUNT` matrices in which the gates that switch
move on: each matrix lets a share of the gates change state, at h = 10 ps. The matrices of the busy and shuffled cases
are the testbed's own, written during a transient or an operating point (`matrices=`).
"""
import json
import os
import pickle
import subprocess
import sys

import numpy as np
import scipy.sparse as sp

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
DESIGNS = "/home/claude/work/r4/bigdesigns"
LAYOUTS = ("gpio_control_block", "digital_pll", "caravel_clocking", "mgmt_protect", "RAM128")
# name -> (bench, case) of the testbed
OWN = {"logic_1k": ("tran", "logic_1k"), "sram_1k": ("tran", "sram_1k"), "ring_1k": ("tran", "ring_1k"), "sampler_1k": ("tran", "sampler_1k"),
       "post_200_shuffled": ("tran", "tran_post_200_shuffled"), "mesh_1k_shuffled": ("op", "op_mesh_1k_shuffled")}
COUNT, SEED, ALPHA = 12, 0, 2 / 10e-12
SWITCHING = 0.15   # share of gates in mid-transition in any one matrix


class Arrays(pickle.Unpickler):
    """Numpy arrays and Python's own containers; anything else is refused."""

    def find_class(self, module, name):
        if module.split(".")[0] == "numpy" and name in ("_reconstruct", "ndarray", "dtype", "scalar", "_frombuffer"):
            return getattr(__import__(module, fromlist=[name]), name)
        raise pickle.UnpicklingError(f"refused: {module}.{name}")


def stamps(i, j, value, n):
    i, j, value = np.asarray(i, np.int64), np.asarray(j, np.int64), np.asarray(value, float)
    rows, columns, values = np.concatenate([i, j, i, j]), np.concatenate([i, j, j, i]), np.concatenate([value, value, -value, -value])
    inside = (rows >= 0) & (columns >= 0)
    return sp.coo_matrix((values[inside], (rows[inside], columns[inside])), shape=(n, n)).tocsr()


def layout(name):
    """The matrices of one block: wires and capacitors once, device values by the state of their gate nets."""
    with open(os.path.join(DESIGNS, f"ckt_{name}.pkl"), "rb") as file:
        d = Arrays(file).load()
    n = d["types"].size
    ri, rj, ohms = d["r"]
    ci, cj, farads, _ = d["c"]
    drain, gate, source, bulk = (np.asarray(a, np.int64) for a in d["m"][:4])
    width, p_channel = np.asarray(d["m"][4], float), np.asarray(d["m"][5], bool)
    fixed = stamps(ri, rj, 1 / np.asarray(ohms, float), n) + ALPHA * stamps(ci, cj, farads, n)
    for a, b, c in ((gate, source, 0.4e-15), (gate, drain, 0.4e-15), (gate, bulk, 0.1e-15), (drain, bulk, 0.3e-15), (source, bulk, 0.3e-15)):
        fixed = fixed + ALPHA * stamps(a, b, c * width, n)
    rows, columns = np.concatenate([drain, drain, drain, source, source, source]), np.concatenate([gate, drain, source, gate, drain, source])
    inside = (rows >= 0) & (columns >= 0)
    everywhere = sp.coo_matrix((np.ones(inside.sum()), (rows[inside], columns[inside])), shape=(n, n)).tocsr()
    pattern = (abs(fixed) + everywhere).tocsr()
    pattern.sort_indices()

    random = np.random.default_rng(SEED)
    phase = random.random(n + 3)          # where each net is in its own cycle; round 3's u, moving
    b = random.standard_normal(n) * 1e-6
    values = []
    for k in range(COUNT):
        u = ((phase + 0.02 * k) % 1.0)[gate]
        switching, high = u < SWITCHING, u > (1 + SWITCHING) / 2
        on = np.where(p_channel, ~high, high) & ~switching
        # Halfway through a transition the conductances are at their largest; round 3 gave every switching gate that value.
        swing = np.sin(np.pi * np.clip(u / SWITCHING, 0, 1))
        gm = np.where(switching, 1e-4 + 9e-4 * swing, np.where(on, 1e-4, 0.0)) * width
        gds = np.where(switching, 5e-5 + 9.5e-4 * (1 - swing), np.where(on, 1e-3, 1e-9)) * width
        v = np.concatenate([gm, gds, -(gm + gds), -gm, -gds, gm + gds])
        devices = sp.coo_matrix((v[inside], (rows[inside], columns[inside])), shape=(n, n)).tocsr()
        values.append((fixed + devices, b))
    return pattern, values


def write(name, pattern, values):
    """Every matrix on the union pattern, zeros kept: a solver sees one pattern through the run."""
    n = pattern.shape[0]
    with open(os.path.join(DATA, "matrices", name + ".matrices"), "wb") as out:
        np.array([n, pattern.nnz, len(values)], np.int64).tofile(out)
        pattern.indptr.astype(np.int32).tofile(out)
        pattern.indices.astype(np.int32).tofile(out)
        row = np.repeat(np.arange(n), np.diff(pattern.indptr))
        key = row * n + pattern.indices
        for a, b in values:
            a = a.tocsr()
            a.sort_indices()
            entries = np.zeros(pattern.nnz)
            entries[np.searchsorted(key, np.repeat(np.arange(n), np.diff(a.indptr)) * n + a.indices)] = a.data
            entries.tofile(out)
            np.asarray(b, float).tofile(out)


def main():
    os.makedirs(os.path.join(DATA, "matrices"), exist_ok=True)
    for name in sys.argv[1:] or (*LAYOUTS, *OWN):
        path = os.path.join(DATA, "matrices", name + ".matrices")
        if os.path.exists(path):
            continue
        if name in OWN:
            bench, case = OWN[name]
            record = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases.json")))
            every = max(1, record[case][bench]["iterations"] // COUNT)
            subprocess.run([os.path.join(DATA, "build", "testbed"), bench, case, f"data={DATA}", f"matrices={path}", f"matrix_every={every}"], check=True, stdout=subprocess.DEVNULL)
        else:
            write(name, *layout(name))
        print(name, os.path.getsize(path) // 1024, "kB", flush=True)


if __name__ == "__main__":
    main()
