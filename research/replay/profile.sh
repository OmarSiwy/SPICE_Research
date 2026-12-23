#!/bin/bash
# Where a run spends its samples, by inlined source function: the loop and replay on each case, on a runner.
#   profile.sh <window-memory> <case>...        (the program unstripped; $DECKS: a folder of descriptions, the campaign's decks otherwise)
# The shares are of one machine that others use too: they say where to look, not how fast it is.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); program=$1; shift; work=$(mktemp -d)
gcc -O2 -shared -fPIC "$here/sample.c" -o "$work/sample.so"
if [ -n "${DECKS:-}" ]; then ln -s "$DECKS" "$work/decks"; else python3 -B "$here/../window/kill_line.py" decks "$work/decks"; fi
for case in "$@"; do for bypass in none budget; do
  SAMPLES=$work/samples LD_PRELOAD=$work/sample.so "$program" "$work/decks/$case.txt" repeats="${REPEATS:-20}" window=1 bypass=$bypass | tail -1 | cut -d' ' -f5-
  python3 - "$program" "$work/samples" "$case $bypass" <<'P'
import collections, subprocess, sys
program, path, title = sys.argv[1:]
first, *samples = open(path).read().splitlines()
base = int(first.split("-")[0], 16) if program.split("/")[-1] in first else 0
addresses = [int(line, 16) - (base if base > 0x500000000000 else 0) for line in samples]
found = subprocess.run(["addr2line", "-f", "-i", "-a", "-e", program], input="\n".join(hex(a) for a in set(addresses)), capture_output=True, text=True).stdout.split("\n")
stacks, now = {}, None
for line in found:
    if line.startswith("0x"):
        now = stacks.setdefault(int(line, 16), [])
    elif now is not None and line:
        now.append(line)
inner, outer, lines = (collections.Counter() for _ in range(3))
for a in addresses:
    frames = list(zip(stacks.get(a, [])[::2], stacks.get(a, [])[1::2])) or [("?", "?")]
    inner[frames[0][0]] += 1
    outer[frames[-1][0]] += 1
    ours = next((f for f in frames if "/replay.zig" in f[1] or "/budget.zig" in f[1]), None)
    if ours:
        lines[ours[1].split("/")[-1].split(" ")[0]] += 1
print(f"== {title}: {len(addresses)} samples")
for name, table, most in (("outermost", outer, int(__import__("os").environ.get("MOST", "16"))), ("innermost", inner, int(__import__("os").environ.get("MOST", "16"))), ("line of replay.zig or budget.zig", lines, 30)):
    print(f"-- {name}: " + "; ".join(f"{100 * n / len(addresses):.1f}% {what}" for what, n in table.most_common(most)))
# The hottest instructions of the function that packs and learns, each with the three before it.
symbols = [line.split() for line in subprocess.run(["nm", "-C", "-n", program], capture_output=True, text=True).stdout.splitlines()]
starts = [(int(row[0], 16), " ".join(row[2:])) for row in symbols if len(row) > 2 and row[1] in "tT"]
for k, (start, name) in enumerate(starts[:-1]):
    if "replay.Task.evaluate" not in name:
        continue
    inside = collections.Counter(a for a in addresses if start <= a < starts[k + 1][0])
    if not inside:
        continue
    code = subprocess.run(["objdump", "-d", "--no-show-raw-insn", f"--start-address={start}", f"--stop-address={starts[k + 1][0]}", program], capture_output=True, text=True).stdout.splitlines()
    place = {int(line.split(":")[0], 16): n for n, line in enumerate(code) if line.startswith(" ") and ":" in line}
    print(f"-- {name}: {sum(inside.values())} samples, {len(place)} instructions, " + ", ".join(f"{word} {sum(word in line for line in code)}" for word in ("vgather", "vinsert", "vmovhp", "vextract", "vdivpd", "vpermt", "call")))
    for a, n in inside.most_common(14):
        print(f"   {n}: " + " | ".join(" ".join(line.split()[1:]) for line in code[max(0, place.get(a, 3) - 3):place.get(a, 3) + 1]))
P
done; done
