"""The noise of gf180mcuD's resistors, whose models have `kf`, against ngspice 47: 1 Hz to 1 MHz, several side by side and at
three temperatures.

Usage: python3 -I poly_noise.py <circuit-spice> <ngspice 47> <sm141064.ngspice>

The kit's body resistor names `temper` and a voltage whose coefficient is zero, and ngspice makes a source without noise of
such a one. So the kit's own subcircuits are typed into the deck with the temperature as a number and the voltage as 0, where
both programs read a plain resistor; and the kit as it is must give here what that gives. Ends with 1 where any point lies
further than 1e-6 from ngspice, or the kit from its copy.
"""
import os
import re
import struct
import subprocess
import sys
import tempfile

RESISTORS = ("npolyf_u", "ppolyf_u", "npolyf_s", "ppolyf_s", "nplus_u", "ppolyf_u_1k")
CASES = (("r_width=1u r_length=10u", 27), ("r_width=2u r_length=5u m=4", 27), ("r_width=1u r_length=10u", 125), ("r_width=0.8u r_length=20u par=2", -40))


def spectrum(command, text):
    """The output's noise by frequency of the deck `text`, from the raw file `command` writes."""
    with tempfile.TemporaryDirectory() as folder:
        deck, raw = f"{folder}/d.cir", f"{folder}/o.raw"
        open(deck, "w").write(f"poly\n{text}.end\n")
        done = subprocess.run([word.format(deck=deck, raw=raw) for word in command], capture_output=True, text=True)
        if not os.path.exists(raw):
            sys.exit((done.stdout + done.stderr)[-600:])
        data = open(raw, "rb").read()
    at = 0
    while (start := data.find(b"Plotname:", at)) >= 0:
        cut = data.index(b"Binary:\n", start) + 8
        head = data[start:cut].decode()
        names = [line.split()[1].lower() for line in head.split("Variables:\n")[1].splitlines() if len(line.split()) >= 3]
        rows, each = int(re.search(r"No\. Points:\s*(\d+)", head)[1]), 2 if "complex" in head else 1
        values = struct.unpack(f"<{rows * len(names) * each}d", data[cut:cut + 8 * rows * len(names) * each])
        column = next((k for k, name in enumerate(names) if "onoise_spectrum" in name), None)
        if column is not None:
            return [abs(values[(row * len(names) + column) * each]) for row in range(rows)]
        at = cut + 8 * len(values)
    sys.exit("no spectrum")


def main():
    ours, ngspice, kit = sys.argv[1:]
    here = [ours, "{deck}", "out={raw}", "format=raw", "threads=1"]
    there = [ngspice, "-b", "-r", "{raw}", "{deck}"]
    text = open(kit, errors="replace").read()
    worst = 0
    for name in RESISTORS:
        start = text.index(f"\n.subckt {name} ", text.index("\n.LIB res\n"))
        body = text[start:text.index(f".ends {name}", start)] + f".ends {name}_c\n"
        body = re.sub(r"abs\(v\(\d+,\d+\)\)", "0", body.replace(f".subckt {name} ", f".subckt {name}_c "))
        for size, celsius in CASES:
            head = f".lib {kit} res_typical\n.param sw_stat_global=0 sw_stat_mismatch=0 mc_skew=3 res_mc_skew=3 fnoicor=0\n"
            rest = f"v1 a 0 dc 1 ac 1\nr2 b 0 100\n.temp {celsius}\n.noise v(b) v1 dec 5 1 1meg\n"
            copy = f"{head}{body.replace('temper', f'({celsius})')}xr a b 0 {name}_c {size}\n{rest}"
            one, two, kits = spectrum(here, copy), spectrum(there, copy), spectrum(here, f"{head}xr a b 0 {name} {size}\n{rest}")
            off = max(abs(a / b - 1) for a, b in zip(one, two, strict=True))
            own = max(abs(a / b - 1) for a, b in zip(kits, one, strict=True))
            worst = max(worst, off, own)
            print(f"{name:12} {size:32} {celsius:4} C: {len(one)} points within {off:.1e} of ngspice, the kit as it is within {own:.1e} of its copy")
    print("furthest", f"{worst:.1e}")
    return worst > 1e-6


if __name__ == "__main__":
    sys.exit(main())
