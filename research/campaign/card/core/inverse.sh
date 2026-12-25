#!/bin/bash
# Judges inverse.zig by the README's line: timed.sh spice-env bash inverse.sh <testbed> <card-inverse> <folder> <circuit:width>...
# <testbed>: research/testbed built with this commit's cg-couple; <card-inverse>: zig build card-inverse -Doptimize=ReleaseFast. The
# times hold only if timed.sh says ALONE; the counts always, so under busy.sh when only they are asked (12 minutes, most of it the exact windows).
set -eu
testbed=$1 program=$2 out=$3; shift 3; data=${TESTBED_DATA:-/home/claude/work/testbed-data}; mkdir -p "$out"
form="by=pencil single=1 segment=2 patch=0.3 own=1 near=0.5 thin=1e-2 cut_feeds=1 strict=1 stop=1e-3 data=$data"
for x in "$@"; do
  c=${x%:*} w=${x#*:} f=$out/${x%:*}
  grep -v '^watch' "$data/cases/$c.txt" > "$f.txt"
  "$testbed" tran "$c" $form ideas=r5w-W,cg-couple,ce-publish width="$w" ask="$f.ask" > "$f.old"
  taskset -c "${CPUS:-0-3}" "$program" "$f.txt" "$f.ask" "$f.inverse" workers=4 runs=9 thin=1e-2 cut=1e-5 2> "$f.log"
  "$testbed" tran "$c" $form ideas=r5w-W,cg-couple,ce-publish width="$w" inverse="$f.inverse" waveform="$f.new.wave" > "$f.new"
  "$testbed" tran "$c" ideas=r5w-W,ce-publish strict=1 width="$w" data="$data" waveform="$f.exact.wave" > /dev/null
  python3 - "$f" <<'P'
import json, re, statistics, sys
import numpy as np
f = sys.argv[1]
def wave(path): raw = open(path, "rb").read(); steps, nodes = np.frombuffer(raw[:16], np.int64); return np.frombuffer(raw[16:]).reshape(steps, nodes + 1)
old, new = (json.load(open(f + e)) for e in (".old", ".new")); a, b = (int(d["notes"]["applications"]) for d in (old, new))
ms = [float(x) for x in re.findall(r"IN ALL ([\d.]+) ms", open(f + ".log").read())]; got, want = wave(f + ".new.wave"), wave(f + ".exact.wave")
far = np.abs(got[:, 1:] - want[:, 1:]).max() if got.shape == want.shape else np.inf; middle = statistics.median(ms)
print(f"{f.split('/')[-1]}: {middle:.1f} ms an inverse ({min(ms):.1f} to {max(ms):.1f}, {len(ms)} lengths); {b} applications for {a} ({100 * (b / a - 1):+.1f}%); {len(got)} steps, {far:.1e} V from the exact window:", "HOLDS" if middle <= 10 and b <= 1.05 * a and far <= 1e-5 else "FAILS")
P
done
