#!/usr/bin/env python3
"""The hot-path gate behind `zig build hotpath`: the hot-path program and the
list of today's known fails in; every check that fails and is not listed, and
every listed one that passes, out. Exit 1 when there is either.

Usage: gate.py <program> <known fails> [report]

The checks, one name each (`kind/what`):

- `runs/<circuit>/<analysis>`: the analysis completes, in a process of its
  own, so a crash is a fail like another.
- `workers/<circuit>/<analysis>`: one worker and two give the same bytes.
- `allocations/<circuit>/<analysis>`: twice the steps, points or frequencies
  take at most `EXTRA_ALLOCATIONS` more allocator calls (a list that doubles
  takes one).
- `faults/<circuit>/<analysis>`: of `REPEATS` runs in one process on one
  `run.Memory`, none after the first faults a page.
- `system/<circuit>/<analysis>`: nor does any of them ask the system's
  allocator for memory.
- `width/<kernel>`: some innermost loop with at least `LOOP_ARITHMETIC`
  floating-point instructions of the kernel's source function works on whole
  vectors of this host. It sees that such a loop exists, not that it runs.
- `driver/circuit-spice`: a deck on the host asks the loader for no card's
  driver, whose start takes 0.3 s; the loader tells, card or none.
- `start/circuit-spice`: nor for the mathematics of the C library, which the
  deck does not use, it touches at most `START_FAULTS` pages, all of its
  0.5 ms (a signal stack a thread is 63 of them), and asks the kernel at most
  `START_CALLS` times (an allocator that maps a slab a length asks 17 times more).

The list holds one name a line, then `#` and why it fails or what removes it.
It may only shrink: an entry that passes must go, and a name that the list on
branch `main` does not hold cannot be added. `report` prints every check.
"""
import ctypes
import os
import subprocess
import sys
import tempfile

import loops

EXTRA_ALLOCATIONS = 2
REPEATS = 6
LOOP_ARITHMETIC = 4
SECONDS_MAX = 120
START_FAULTS = 223  # in the middle between 186, as it is, and 261, as it was (28 December 2026)
START_CALLS = 58
PR_SET_THP_DISABLE = 41
# An analysis whose length `scale` moves; the others go through one unit.
SCALED = {"tran", "dc", "ac", "sp", "noise", "sens_ac", "pss", "pac", "pnoise"}
# The per-entry and per-lane bodies the audits named: the source function of each, as `loops.py` prints it.
WIDE = {
    "tile_replay": "linear.sparse_lu.front.tileRectangle",
    "supernode_update": "linear.sparse_lu.front.subtract",
    "lane_replay": "linear.sparse_lu.replay.refactorLanes",
    "lane_solve": "linear.sparse_lu.replay.solveLanes",
    "matrix_apply": "linear.apply.multiply",
    "charge_history": "integrate.companion.history",
    "step_bounds": "integrate.policy.bounds.group",
    "Newton_acceptance": "nonlinear.newton.accept.group",
    "krylov_dot": "linear.gmres.dot",
    "dense_solve": "linear.dense_lu.solveDense",
    "dense_eigenvalues": "linear.dense_eigen.qr",
    "noise_output": "noise.Heard.sum",
    "spectral_transform": "steady.spectral.transform.stretch",
    "shooting_carry": "flow.Flow(charge_flux_mna).carry",
}


def run(program, circuit, analysis, *knobs):
    """The lines of one process as dictionaries, or why there are none."""
    try:
        done = subprocess.run([program, circuit, analysis, *knobs], capture_output=True, text=True, timeout=SECONDS_MAX)
    except subprocess.TimeoutExpired:
        return [], f"over {SECONDS_MAX} s"
    if done.returncode != 0:
        return [], f"exit {done.returncode}: {done.stderr.strip().splitlines()[0] if done.stderr.strip() else 'no message'}"
    return [dict(field.split("=", 1) for field in line.split()) for line in done.stdout.splitlines()], ""


def pair_checks(program, circuit, analysis):
    """The checks of one circuit and analysis: name, whether it passes, what was seen."""
    pair = f"{circuit}/{analysis}"
    one, why = run(program, circuit, analysis, f"repeats={REPEATS}")
    if not one or one[0]["status"] != "complete":
        yield f"runs/{pair}", False, why or " ".join(f"{k}={v}" for k, v in one[0].items() if k in ("status", "refused"))
        return
    yield f"runs/{pair}", True, "complete"
    for kind, what in (("faults", "page faults"), ("system", "calls to the system's allocator")):
        worst = max(int(line[kind]) for line in one[1:])
        yield f"{kind}/{pair}", worst == 0, f"{worst} {what} in some run after the first"
    two, why = run(program, circuit, analysis, "workers=2")
    yield f"workers/{pair}", bool(two) and two[0]["hash"] == one[0]["hash"], why or "the bytes of 1 and 2 workers differ"
    if analysis in SCALED:
        long, why = run(program, circuit, analysis, "scale=2")
        if not long or long[0]["status"] != "complete":
            yield f"allocations/{pair}", False, why or "twice the length did not complete"
            return
        calls = [int(line["allocations"]) for line in (one[0], long[0])]
        units = [line["units"] for line in (one[0], long[0])]
        yield (f"allocations/{pair}", calls[1] - calls[0] <= EXTRA_ALLOCATIONS,
               f"{calls[0]} allocations at {units[0]} units, {calls[1]} at {units[1]}")


def width_checks(program):
    """The checks of the named kernels, against this host's vector width."""
    with open("/proc/cpuinfo", encoding="ascii", errors="replace") as handle:
        widest = 8 if "avx512f" in handle.read() else 4
    found = loops.functions(program)
    for kernel, function in WIDE.items():
        best = max((max(counted) for counted in found.get(function, []) if sum(counted.values()) >= LOOP_ARITHMETIC), default=0)
        yield f"width/{kernel}", best >= widest, f"widest loop {best} lanes of {widest}" if function in found else f"no loop of {function}"


def kernel_calls(program, words):
    """How often a program asks the kernel for anything: it is stopped before and after each call (ptrace(2))."""
    ptrace = ctypes.CDLL(None).ptrace
    child = os.fork()
    if child == 0:
        os.dup2(os.open(os.devnull, os.O_WRONLY), 1)
        ptrace(0, 0, None, None)  # PTRACE_TRACEME
        os.execv(program, words)
    stops = 0
    while os.WIFSTOPPED(os.waitpid(child, 0)[1]):
        stops += 1
        ptrace(24, child, None, None)  # PTRACE_SYSCALL
    return stops // 2


def command_checks(program):
    """What `circuit-spice`, which the program is by another name, asks of the loader and of the kernel for a small deck."""
    with tempfile.TemporaryDirectory() as folder:
        deck = os.path.join(folder, "divider.cir")
        with open(deck, "w", encoding="ascii") as handle:
            handle.write("a divider\nv1 a 0 2\nr1 a b 1k\nr2 b 0 1k\n.op\n.end\n")
        done = subprocess.run(["circuit-spice", deck], executable=program, env={**os.environ, "LD_DEBUG": "libs"}, capture_output=True, text=True, timeout=SECONDS_MAX)
        # Without huge pages, which children keep: how many the kernel has at that moment moves the count by 46 pages.
        libc = ctypes.CDLL(None)
        libc.prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0)
        with open(os.devnull, "w", encoding="ascii") as nowhere:
            _, status, used = os.wait4(os.posix_spawn(program, ["circuit-spice", deck], os.environ, file_actions=[(os.POSIX_SPAWN_DUP2, nowhere.fileno(), 1)]), 0)
        libc.prctl(PR_SET_THP_DISABLE, 0, 0, 0, 0)
        calls = kernel_calls(program, ["circuit-spice", deck])
    # Without the loader's own lines the checks would pass on anything.
    heard = f"exit {done.returncode}, the loader {'heard' if 'libc.so' in done.stderr else 'silent'}"
    asked = sorted({name for name in ("libcuda", "libamdhip", "libze_loader", "libvulkan", "libOpenCL") if name in done.stderr})
    yield "driver/circuit-spice", heard == "exit 0, the loader heard" and not asked, f"{heard}, asked for {asked or 'no driver'}"
    passes = heard == "exit 0, the loader heard" and "libm.so" not in done.stderr and status == 0 and used.ru_minflt <= START_FAULTS and 0 < calls <= START_CALLS
    yield "start/circuit-spice", passes, f"{heard}, {'libm.so asked for' if 'libm.so' in done.stderr else 'no libm.so'}, {used.ru_minflt} pages of at most {START_FAULTS}, {calls} calls of at most {START_CALLS}"


def listed(text):
    """The names of a list of known fails."""
    names = [line.split("#")[0].strip() for line in text.splitlines()]
    return [name for name in names if name]


def known_on_main(path):
    """The list as branch `main` holds it, or None where there is no such branch or file."""
    folder, name = os.path.split(os.path.abspath(path))
    done = subprocess.run(["git", "-C", folder, "show", f"main:./{name}"], capture_output=True, text=True)
    return set(listed(done.stdout)) if done.returncode == 0 else None


def main():
    if len(sys.argv) not in (3, 4):
        sys.stderr.write(__doc__)
        return 2
    program, path = os.path.abspath(sys.argv[1]), sys.argv[2]
    with open(path, encoding="utf-8") as handle:
        known = listed(handle.read())
    if len(known) != len(set(known)):
        sys.exit(f"{path} names a check twice")
    pairs = [line.split() for line in subprocess.run([program, "list"], capture_output=True, text=True, check=True).stdout.splitlines()]
    checks = [check for pair in pairs for check in pair_checks(program, *pair)]
    checks += width_checks(program)
    checks += command_checks(program)
    if len(sys.argv) == 4:
        for name, passes, seen in checks:
            print("pass" if passes else "FAIL", name, "#", seen)
    fails = {name: seen for name, passes, seen in checks if not passes}
    wrong = [f"FAIL {name}: {seen}" for name, seen in fails.items() if name not in known]
    wrong += [f"FIXED {name}: take it out of {path}" for name in known if name not in fails]
    before = known_on_main(path)
    if before is not None:
        wrong += [f"ADDED {name}: the list may only shrink" for name in known if name not in before]
    for line in wrong:
        print(line)
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
