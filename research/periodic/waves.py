"""What the trials of periodic analyses share: a deck run by circuit-spice, a wave as its mean, its first harmonic and its swing, and two such sets held together.
A comparison that finds nothing to compare is an error and never a zero."""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend"))
from corpus import plots_of  # noqa: E402

MOS = ".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=300\n"


class Nothing(Exception):
    """Nothing was compared, or no truth was found."""


def run(deck, cards, program=None):
    """The plots of a deck as (name, columns, rows by columns), and what was said."""
    with tempfile.TemporaryDirectory() as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"trial\n{deck}{cards}\n.end\n")
        told = subprocess.run([program or sys.argv[1], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=1800)
        plots = plots_of(open(f"{folder}/o.raw", "rb").read()) if os.path.exists(f"{folder}/o.raw") else []
    found = [(name, columns, np.array([[rows.at(row, column) for column in range(len(columns))] for row in range(len(rows))])) for name, columns, rows in plots if len(rows)]
    return found, told.stdout + told.stderr


def says(text):
    """The warnings, refusals and failures among what was said."""
    return [re.sub(r".*warning: ", "", line)[:160] for line in text.split("\n") if "warning: " in line] + re.findall("NOT COMPLETE.{0,80}|refused.{0,140}", text)[:2]


def shape(plot, period):
    """Per column the mean, twice the first harmonic, the swing and the largest value of the plot's last `period`."""
    _, columns, rows = plot
    time = rows[:, 0].real
    keep = time >= time[-1] - period * (1 + 1e-9)
    time = time[keep]
    grid = np.linspace(time[-1] - period, time[-1], 40001)
    shapes = {}
    for index, name in enumerate(columns[1:], 1):
        wave = np.interp(grid, time, rows[keep, index].real)
        first = 2 * np.trapezoid(wave * np.exp(-2j * np.pi * (grid - grid[0]) / period), grid) / period
        shapes[name] = (np.trapezoid(wave, grid) / period, first, wave.max() - wave.min(), np.abs(wave).max())
    return shapes


def compare(found, truth):
    """The furthest mean or first harmonic over the true swing, its name, and how many columns that swing by over a microvolt or a picoampere were compared."""
    worst, held = (0, ""), 0
    for name, (mean, first, swing, _) in truth.items():
        floor = 1e-6 if name.startswith("v(") else 1e-12
        if swing <= floor:
            continue
        if name not in found:
            raise Nothing(f"{name} stands in the truth alone")
        held += 1
        for what, off in (("mean", abs(found[name][0] - mean)), ("first", abs(found[name][1] - first))):
            if off > floor:
                worst = max(worst, (off / swing, f"{name} {what}"))
    if not held:
        raise Nothing("no column that swings was compared")
    return worst[0], worst[1], held
