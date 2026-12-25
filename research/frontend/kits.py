#!/usr/bin/env python3
"""A process kit's own test benches, run by the engine and by ngspice. SkyWater's 130 nm kit brings a bench a kind of
device, a list of devices and the number ngspice gave for each (`libs.tech/combined/test`); GlobalFoundries' 180 nm kit a
drawing a device (`libs.tech/xschem/tests`), which schematic.py reads.

Usage: python3 -I kits.py <circuit-spice with every model> <ngspice> <kit: .../sky130A or .../gf180mcuD> [out=<tsv>] [kept=<folder>]
       [known=<tsv>] [<part of a device's name>...]
`kept` holds ngspice's answers from run to run, each beside the deck it answers; with `-` for ngspice only those are
used, and the script stops at a device whose answer, to the bench as it now is, is not among them. `known` is an earlier run's `out`: every
verdict that changed is printed, and the script ends with 1 only where one is worse than it was.
Every bench is the kit's file with its names filled in, as its own script fills them. ngspice runs its control block;
the engine, which runs none, is given the block's `dc`, `op` and `tran` lines as cards. Both are asked for the same accuracy.
A transistor's bench is run a second time with its drain and source exchanged, for the kits drive the drain above the
source alone; its verdict is the lower of the two, and what the second gave stands behind `reversed`.
Per device one line: the verdict; the furthest any sampled current is from ngspice's, over the curve's largest current
and over itself where it is above a millionth of that; the number the kit's script takes from the curves, of both; and
the number the kit has on record, `-` where the kit has none. A transient's voltages count too, at ngspice's times. Verdicts: `same`, every current within `NEAR` of the curve's largest and the number
within `NEAR`; `kit`, the number is the kit's record to its last digit, which today's ngspice is not (it writes the
stress on a transistor's mobility over with `mulu0`, `b4temp.c`, since a release after the kit); `off`; `refused` and why; `failed` (the engine stopped); `ngspice` (it gave no answer in its time); `neither`.
The kit's files are data: its lists and sizes are read out of its script's text, which is never run.
"""
import ast
import bisect
import collections
import concurrent.futures
import math
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schematic  # noqa: E402
from corpus import plots_of  # noqa: E402

NEAR = 1e-3
# The kit has no number for a transistor reversed. Where ngspice's own fault keeps it from the kit's number (`kit`), it has to
# be as far from ours the other way too, by no more than this; without the fault both ways are ours (docs/DECISIONS.md NL21).
SAME_FAULT = 5e-3
# Seconds ngspice has for a bench: it needs 3 to 7, and never ends on most diodes at this accuracy.
LIMIT = 30
# From the best verdict to the worst.
WORTH = {"same": 3, "kit": 3, "4.8": 3, "ngspice": 2, "neither": 2, "refused": 1, "failed": 1, "off": 0}
# Devices where ngspice is the one that is off, and why: their verdict stays `off` and says so.
ROUNDED = ("ngspice's drain current is not its supply's: the kit's parasitic diodes have under 1e-10 ohm in series, whose conductance "
           "rounds the current away; without that resistance every point is ours within 2e-6 (docs/DECISIONS.md NL16)")
OURS = {"sky130_fd_pr__pfet_20v0": ROUNDED, "sky130_fd_pr__pfet_g5v0d16v0": f"{ROUNDED}; and its card says version 4.5",
        "sky130_fd_pr__nfet_20v0_nvt": "the kit writes `swx_vth0_mm = a * b*...` without quotes; ngspice ends the value at the blank, a threshold 6 mV higher, and ours reads on (docs/REQUESTS.md 76)",
        "sky130_fd_pr__nfet_20v0_iso": "the bench drives the deep well's junction 3.3 V forward, to 4e10 A in ngspice; no answer to compare"}
TIGHT = ".option reltol=1e-6 abstol=1e-15 vntol=1e-9"
# What ngspice is asked where it finds no way at the accuracy above: its own.
LOOSE = ".option"
# What the name of a device begins with, and its bench: `do_for_device`'s order.
KINDS = [
    ("ind", "inductor_test"), ("cap_mim", "mimcap_test"), ("cap", "capval_test"), ("model__parasitic__cap", "cap2termval_test"),
    ("esd_rf_diode", "diode_vth"), ("diode", "diode_vth"), ("photodiode", "diode_vth"), ("model__parasitic__diode", "diode_vth"),
    ("esd_nfet", "nfet_vth"), ("nfet", "nfet_vth"), ("rf_nfet", "nfet_vth"), ("special_nfet", "nfet_vth"),
    ("esd_pfet", "pfet_vth"), ("pfet", "pfet_vth"), ("rf_pfet", "pfet_vth"), ("special_pfet", "pfet_vth"),
    ("pnp", "pnp"), ("rf_pnp", "pnp"), ("rf_npn", "npn"), ("npn", "npn"), ("res", "resval_test"),
]


class SkyWater:
    """The benches of SkyWater's kit, filled in as its script does it."""

    # What the kit's `spinit` has ngspice do by `ngbehavior=hsa`, said to both.
    options = " wnflag=1"
    mode = ["-D", "ngbehavior=hsa"]

    def __init__(self, folder):
        self.tests = folder / "libs.tech/combined/test"
        self.library = folder / "libs.tech/combined/sky130.lib.spice"
        script = (self.tests / "run_spice_tests.py").read_text()
        self.lists = {name: ast.literal_eval(re.search(rf"^{name} = (\[.*?\])", script, re.S | re.M)[1]) for name in ("four_pin_caps", "five_pin_fets", "two_pin_resistors")}
        rules = re.findall(r"^    (?:el)?if (.*?):\s*\n\s+params = '(.*?)'", script, re.M)
        self.sizes = [(re.findall(r"'([^']*)' in devicename", condition), size) for condition, size in rules]
        self.default = re.search(r"^    params = '(.*?)'", script, re.M)[1]
        self.devices = [line.split()[0] for line in (self.tests / "essential.txt").read_text().splitlines() if line.strip() and line[0] != "#"]
        self.recorded = dict(line.split()[:2] for line in (self.tests / "baseline_results.txt").read_text().splitlines() if line.strip())

    def bench(self, device):
        name = device.removeprefix("sky130_fd_pr__")
        kind = next(bench for start, bench in KINDS if name.startswith(start))
        kind = {"four_pin_caps": "cap4termval_test", "five_pin_fets": "nfet5term_vth", "two_pin_resistors": "res2pin_test"}.get(
            next((which for which, names in self.lists.items() if device in names), None), kind)
        size = next((size for parts, size in self.sizes if any(part in device for part in parts)), self.default)
        text = (self.tests / f"{kind}.spice.in").read_text()
        for mark, value in (("INCLUDELINES", f".lib {self.library} tt"), ("DEVICENAME", device), ("PARAMS", size)):
            text = text.replace(mark, value)
        return kind, text


class GlobalFoundries:
    """The drawings of GlobalFoundries' kit, one device each. It says nothing of how ngspice is to be started."""

    options = ""
    mode = []
    recorded = {}

    def __init__(self, folder):
        self.drawings = folder / "libs.tech/xschem"
        self.library = folder / "libs.tech/ngspice/sm141064.ngspice"
        # `0_top` is a page of links to the others.
        self.devices = sorted(path.stem.removeprefix("test_") for path in (self.drawings / "tests").glob("test_*.sch"))

    def bench(self, device):
        lines, code = schematic.netlist(self.drawings / f"tests/test_{device}.sch", self.drawings)
        text = "\n".join([f"* {device}", *lines, *code]).replace("$::180MCU_MODELS", str(self.library.parent))
        if "$" in text or "tcleval" in text:
            raise ValueError(f"{device}: a script in the drawing")
        return re.sub(r"_.*", "", device), "\n".join(line.strip() for line in text.splitlines()) + "\n.end\n"


def decks(text, options):
    """The bench for the engine, its control block as cards; and for ngspice, which writes what each run gives."""
    title, rest = text.split("\n", 1)
    before, block, after = re.fullmatch(r"(.*)^\.control\n(.*)^\.endc\n(.*)", rest, re.S | re.M).groups()
    cards, commands, runs = [], ["set filetype=binary"], 0
    for line in block.splitlines():
        word = (line.split() or [""])[0].lower()
        if word in ("wrdata", "write"):
            continue
        if word in ("dc", "op", "tran"):
            cards.append(".op" if word == "op" else f".{line}")
        # `run` after an `op` of its own runs nothing: the deck has no card.
        if word == "run" and cards:
            continue
        commands.append(line)
        if word in ("dc", "op", "tran", "run"):
            commands.append(f"write run{runs}.raw")
            runs += 1
    head = f"{title}\n{TIGHT}{options}\n{before}{after.removesuffix('.end' + chr(10))}"
    return head + "\n".join(cards) + "\n.end\n", head + ".control\n" + "\n".join(commands) + "\n.endc\n.end\n", runs


def curve(plot, name):
    name = next(n for n in (name, f"v({name})", f"i({name})") if n in plot[1])
    k = plot[1].index(name)
    return [plot[2].at(row, k) for row in range(len(plot[2]))]


def at_times(plot, name, times):
    """The curve `name` at `times`, on the line between its neighbours."""
    own, values = [t.real for t in curve(plot, "time")], curve(plot, name)
    found = []
    for time in times:
        k = min(max(bisect.bisect_left(own, time), 1), len(own) - 1)
        share = (time - own[k - 1]) / (own[k] - own[k - 1])
        found.append(values[k - 1] + (values[k] - values[k - 1]) * min(max(share, 0), 1))
    return found


def number(kind, plots):
    """The number the kit's control block prints, of the curves it takes it from."""
    real = lambda plot, name: [v.real for v in curve(plot, name)]
    if kind.endswith("_vth"):
        plot = plots[-1]
        high, low = (38, 28) if kind == "diode_vth" else (98, 85)
        current = [-i for i in real(plot, "vid")] if kind == "diode_vth" else real(plot, "vid")
        gate = real(plot, "v(3)" if kind == "diode_vth" else "v(2)")
        if kind == "pfet_vth":
            gate = [real(plot, "v(5)")[high] - v for v in gate]
        rise = current[high] - current[low]
        return (gate[low] - gate[high]) / rise * current[high] + gate[high] if rise else math.nan
    if kind in ("npn", "pnp"):
        base = real(plots[1], "vbb")
        return max(c / b for c, b in zip(real(plots[1], "vic"), base) if b)
    if kind.startswith("res"):
        return real(plots[0], "v(a)")[0] / real(plots[0], "v1")[0]
    volts = curve(plots[0], "v(n4)")[0] - curve(plots[0], "v(n3)")[0]
    return (1 / volts).imag / 2 / math.pi / 1e6


def distance(mine, theirs):
    """How far `mine` is from `theirs`: over the largest of these, and over each that is above a millionth of it."""
    top = max((abs(v) for v in theirs), default=0) or 1
    off = [abs(a - b) for a, b in zip(mine, theirs)]
    return max(off, default=0) / top, max((o / abs(b) for o, b in zip(off, theirs) if abs(b) > 1e-6 * top), default=0)


def theirs_of(ngspice, folder, deck, runs, mode):
    """ngspice's plot of each run of `deck`, None for one it did not end, and its seconds; `folder` keeps them."""
    folder.mkdir(parents=True, exist_ok=True)
    asked, took = folder / "theirs.sp", folder / "seconds"
    # Where the kit lies is no part of the question.
    known, wanted = (re.sub(r"/\S*?/(?=libs\.(?:tech|ref)/)", "", text) for text in (asked.read_text() if asked.exists() else "", deck))
    if not took.exists() or known != wanted:
        if ngspice is None:
            raise SystemExit(f"{folder}: no answer of ngspice to this bench is kept: run once with ngspice")
        for old in folder.iterdir():
            old.unlink()
        began = time.monotonic()
        for text in (deck, deck.replace(TIGHT, LOOSE)):
            (folder / "run.sp").write_text(text)
            try:
                subprocess.run([ngspice, *mode, "-b", "run.sp"], capture_output=True, cwd=folder, timeout=LIMIT)
                break
            except subprocess.TimeoutExpired:
                for part in folder.glob("run*.raw"):
                    part.unlink()
        asked.write_text(deck)
        took.write_text(f"{time.monotonic() - began:.2f}")
    files = [folder / f"run{k}.raw" for k in range(runs)]
    return [plots_of(file.read_bytes())[0] if file.exists() else None for file in files], took.read_text()


def reversed_deck(text):
    """The bench with the transistor's drain and source exchanged on its card: the channel runs the other way."""
    turned, count = re.subn(r"^(X\S*\s+)(\S+)(\s+\S+\s+)(\S+)(\s+\S+\s.*fet_)", r"\1\4\3\2\5", text, flags=re.M | re.I)
    if count != 1:
        raise ValueError(f"{count} transistors in a bench of one")
    return turned


def judge(spice, ngspice, kit, kept, device):
    """The verdict on `device`; on a transistor the lower of two, for its bench drives the drain above the source alone."""
    kind, text = kit.bench(device)
    forth = judge_deck(spice, ngspice, kit, kept, device, kind, text)
    if not kind.startswith(("nfet", "pfet")):
        return forth
    back = judge_deck(spice, ngspice, kit, kept, f"{device}.reversed", kind, reversed_deck(text))
    if forth[0] == "kit" and back[0] == "off" and abs(float(back[2].split("\t")[0]) - float(forth[2].split("\t")[0])) <= SAME_FAULT:
        back = ("kit", *back[1:])
    verdict = min(forth[0], back[0], key=WORTH.get)
    times = "\t".join(f"{float(a) + float(b):.2f}" for a, b in zip(forth[3].split("\t"), back[3].split("\t")))
    return verdict, kind, forth[2] if back[0] == forth[0] == "refused" else f"{forth[2]}\treversed: {back[0]}, {back[2]}", times


def judge_deck(spice, ngspice, kit, kept, device, kind, text):
    mine, theirs, runs = decks(text, kit.options)
    with tempfile.TemporaryDirectory() as made:
        folder = pathlib.Path(made)
        (folder / "mine.sp").write_text(mine)
        began = time.monotonic()
        told = subprocess.run([spice, "mine.sp", "out=mine.raw", "format=raw", "threads=1"], capture_output=True, text=True, cwd=folder)
        times = f"{time.monotonic() - began:.2f}"
        known, seconds = theirs_of(ngspice, (kept or folder) / device, theirs, runs, kit.mode)
        times += f"\t{seconds}"
        answered = None not in known
        if told.returncode or not (folder / "mine.raw").exists():
            why = next((line for line in told.stderr.splitlines() if "refused" in line), told.stderr.strip()[-200:])
            return "refused" if answered else "neither", kind, re.sub(r"/\S*/", "", why.replace(f"{kit.library.parent}/", "")), times
        if not answered:
            return "ngspice", kind, f"no answer in {LIMIT} s, twice", times
        ours = plots_of((folder / "mine.raw").read_bytes())
        moving = "time" in known[0][1]
        if not moving and [len(p[2]) for p in ours] != [len(p[2]) for p in known]:
            return "failed", kind, f"{[len(p[2]) for p in ours]} points, ngspice {[len(p[2]) for p in known]}", times
        far = own = 0
        for a, b in zip(ours, known):
            for name in b[1]:
                # Its voltages move with time alone; in a sweep they are the sources', but for one behind a resistor.
                if not re.fullmatch(r"i\((v\w+)\)|v\(\w+\)" if moving else r"i\((v\w+)\)", name) or name not in a[1]:
                    continue
                one, two = distance(at_times(a, name, [t.real for t in curve(b, "time")]) if moving else curve(a, name), curve(b, name))
                # The current of a source nobody loads is zero and its rounding.
                if max(map(abs, curve(b, name))) > 1e-15:
                    far, own = max(far, one), max(own, two)
        got, want = (number(kind, ours), number(kind, known)) if kit.recorded else (0, 0)
        same = far <= NEAR and abs(got - want) <= NEAR * abs(want)
        recorded = f"{got:.6e}" == kit.recorded.get(device)
        verdict = "same" if same else "kit" if recorded else "off"
        why = f"; kept: {OURS[device]}" if verdict == "off" and device in OURS else ""
        return verdict, kind, f"{far:.1e}\t{own:.1e}\t{got:.6e}\t{want:.6e}\t{kit.recorded.get(device, '-')}{why}", times


def main(judge=judge, listed=lambda kit: kit.devices, told=__doc__):
    """Judges by `judge` everything that is `listed` of the kit, and compares with what is known. Other benches run through it too."""
    if len(sys.argv) < 4:
        raise SystemExit(told)
    spice, ngspice = os.path.abspath(sys.argv[1]), None if sys.argv[2] == "-" else os.path.abspath(sys.argv[2])
    folder = pathlib.Path(sys.argv[3]).expanduser().resolve()
    kit = (SkyWater if (folder / "libs.tech/combined").exists() else GlobalFoundries)(folder)
    told = dict(a.split("=", 1) for a in sys.argv[4:] if "=" in a)
    parts = [a for a in sys.argv[4:] if "=" not in a]
    devices = [d for d in listed(kit) if not parts or any(p in d for p in parts)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        kept = pathlib.Path(told["kept"]).resolve() if "kept" in told else None
        verdicts = list(pool.map(lambda device: judge(spice, ngspice, kit, kept, device), devices))
    lines = ["\t".join([verdict, device, kind, why, times]) for device, (verdict, kind, why, times) in zip(devices, verdicts)]
    if "out" in told:
        pathlib.Path(told["out"]).write_text("\n".join(lines) + "\n")
    if "known" in told:
        before = {device: verdict for verdict, device, *_ in (line.split("\t") for line in open(told["known"]))}
        changed = [(line, before.get(device)) for line, device, (verdict, *_) in zip(lines, devices, verdicts) if verdict != before.get(device)]
        worse = [line for line, was in changed if was is None or WORTH[line.split("\t")[0]] < WORTH[was]]
        print("\n".join([f"{was} -> {line}" for line, was in changed] + [f"{len(worse)} worse"]))
    elif "out" not in told:
        print("\n".join(lines))
    for (kind, verdict), count in sorted(collections.Counter((v[1], v[0]) for v in verdicts).items()):
        print(f"{kind}: {count} {verdict}", file=sys.stderr)
    return 1 if "known" in told and worse else 0


if __name__ == "__main__":
    sys.exit(main())
