#!/usr/bin/env python3
"""The model library is not rebuilt for a core edit or another build mode.

Runs `zig build check` three times from the repository root, with
`--summary all`: once to warm the cache, once after appending a comment to
a core source every artifact reads (`src/core/root.zig`, restored at the
end whatever happens), and once with `-Doptimize=ReleaseSafe`. In the last
two, every `compile obj vera_<model>` step must report `cached`, and in the
second some core step must not (the edit was seen). Prints each run's wall
time. Exits 1 on any failure, 0 otherwise.

Oracle: Zig's own build summary, which says per step whether it ran.

Usage: python3 -I tools/model_cache.py [ZIG [extra zig build args...]]
(ZIG defaults to this Python's `-m ziglang`.)
"""

import re
import subprocess
import sys
import time

CORE = "src/core/root.zig"
MODEL_STEP = re.compile(r"compile obj (vera_\w+) fast \S+ (\w+)")
CORE_STEP = re.compile(r"compile test (\w+) \w+ \S+ (\w+)")


def build(zig, args):
    start = time.monotonic()
    done = subprocess.run([*zig, "build", "check", "--summary", "all", *args], capture_output=True, text=True)
    wall = time.monotonic() - start
    if done.returncode != 0:
        sys.stderr.write(done.stderr)
        sys.exit(f"model_cache: zig build check {' '.join(args)} failed")
    return wall, done.stderr


def steps(summary, pattern):
    return {name: state for name, state in pattern.findall(summary)}


def main():
    zig = [sys.argv[1]] if len(sys.argv) > 1 else [sys.executable, "-m", "ziglang"]
    extra = sys.argv[2:]
    failures = []
    wall, summary = build(zig, extra)
    models = steps(summary, MODEL_STEP)
    if not models:
        sys.exit("model_cache: the summary names no model object; the capture broke")
    print(f"warm-up: {wall:.1f} s, {len(models)} model objects")

    with open(CORE, encoding="utf-8") as f:
        original = f.read()
    try:
        with open(CORE, "w", encoding="utf-8") as f:
            f.write(original + "// model_cache.py: a core edit\n")
        wall, summary = build(zig, extra)
    finally:
        with open(CORE, "w", encoding="utf-8") as f:
            f.write(original)
    rebuilt = [name for name, state in steps(summary, MODEL_STEP).items() if state != "cached"]
    cores = steps(summary, CORE_STEP)
    print(f"after a core edit: {wall:.1f} s, model objects rebuilt: {rebuilt or 'none'}, core roots rebuilt: {sum(s != 'cached' for s in cores.values())}")
    if rebuilt:
        failures.append(f"a core edit rebuilt {rebuilt}")
    if all(state == "cached" for state in cores.values()):
        failures.append("no core root was rebuilt: the edit was not seen")

    wall, summary = build(zig, [*extra, "-Doptimize=ReleaseSafe"])
    rebuilt = [name for name, state in steps(summary, MODEL_STEP).items() if state != "cached"]
    print(f"another mode (ReleaseSafe): {wall:.1f} s, model objects rebuilt: {rebuilt or 'none'}")
    if rebuilt:
        failures.append(f"another mode rebuilt {rebuilt}")

    for failure in failures:
        print(f"model_cache: {failure}", file=sys.stderr)
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
