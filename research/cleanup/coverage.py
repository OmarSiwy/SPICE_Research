#!/usr/bin/env python3
"""The 170 circuits of the coverage on two programs, byte for byte, each with its analysis as a card: as they stand it lies in a `.control` block, which the command does not run, and two programs that both refuse a deck "agree".
OURS=<circuit-spice> BEFORE=<circuit-spice of main> [SECONDS_MAX=100] coverage.py [part of a name]...     some minutes at six at once; a deck that BEFORE does not end in time is not compared, and is named
The ledger's lines hold 66 of them by the driver. The oracle is BEFORE. The last line says how many were compared, how many are other, and how many gave no answer.
Exit 1: other numbers, other words, another exit code, or nothing compared; which of them it is, is said."""
import collections, hashlib, importlib.util, os, re, resource, signal, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

OWN = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(OWN, "research/audit"))
spec = importlib.util.spec_from_file_location("ledger", os.path.join(OWN, "research/audit/ledger.py"))
ledger = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ledger)
SECONDS = int(os.environ.get("SECONDS_MAX", 100))


def run(program, deck, seconds):
    """The exit code and a sum of all that it wrote, or that it had no end in time."""
    def bound():
        resource.setrlimit(resource.RLIMIT_AS, (24 << 30, 24 << 30))
        # Seconds of the processor and not of the wall: a quiet window halts what is not its own, and a halted run is not late.
        resource.setrlimit(resource.RLIMIT_CPU, (seconds, seconds))
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        done = subprocess.run([program, deck, "out=out.data", "threads=1"], cwd=folder, capture_output=True, preexec_fn=bound)
        if done.returncode in (-signal.SIGKILL, -signal.SIGXCPU):
            return "late", "", b""
        # Not how long it will take and on how many at a time: that is the machine's, as it is just now.
        words = re.sub(rb"(?m)^(about|between|up to) .*$|/dev/shm/\S*", b"", done.stdout + done.stderr)
        numbers = hashlib.sha1()
        for name in sorted(os.listdir(folder)):
            numbers.update(open(os.path.join(folder, name), "rb").read())
        return done.returncode, numbers.hexdigest()[:10], words


def main():
    ours, before = (os.path.abspath(os.environ[who]) for who in ("OURS", "BEFORE"))
    folder = next(folder for folder in ledger.DECKS if os.path.exists(os.path.join(folder, "rc.tran.cir")))
    names = sorted(name for name in os.listdir(folder) if name.endswith(".cir") and (len(sys.argv) < 2 or any(part in name for part in sys.argv[1:])))
    count, other = collections.Counter(), 0

    def both(name):
        with tempfile.TemporaryDirectory(dir="/dev/shm") as made:
            deck = ledger.typed(os.path.join(folder, name), made, False)
            first = run(before, deck, SECONDS)
            # Three times as long: a deck that BEFORE ends just in time is no fault of OURS (logic_1k_psp, the same instructions, 26 December).
            return name, first, run(ours, deck, 3 * SECONDS) if first[0] != "late" else None
    with ThreadPoolExecutor(6) as pool:
        for name, first, second in pool.map(both, names):
            if second is None:
                count["not ended in time by BEFORE"] += 1
                print(f"   late: {name}", flush=True)
            elif first != second:
                other += 1
                what = "other numbers" if first[:2] != second[:2] else "the same numbers, other WORDS"
                print(f"FAULT {name}: {what}; BEFORE ends with {first[0]}, OURS with {second[0]}: {second[-1][-160:]!r}", flush=True)
            else:
                count[{0: "compared whole", 1: "compared, given up by both", 2: "refused by both"}.get(first[0], f"exit {first[0]}")] += 1
                if first[0]:
                    print(f"   exit {first[0]}: {name}: {first[-1][-120:]!r}", flush=True)
    print(f"{len(names)} circuits: {count['compared whole']} compared whole, {other} other; " + ", ".join(f"{number} {what}" for what, number in count.items() if what != "compared whole"))
    return bool(other) or not count["compared whole"]


if __name__ == "__main__":
    sys.exit(main())
