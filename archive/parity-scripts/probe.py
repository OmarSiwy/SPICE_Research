"""Run one case's core description through a driver with pins; print regions and counts."""
import sys, os, json, tempfile, subprocess
sys.path.insert(0, "/home/claude/work/cc-parity/research/vs-ngspice")
import compare

def main():
    case = sys.argv[1]
    driver = sys.argv[2]
    workers = sys.argv[3] if len(sys.argv) > 3 else "1"
    pins = sys.argv[4:]
    d = compare.CASES[case]()
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, "c.txt")
        open(path, "w").write(d.core_text())
        out = os.path.join(work, "o.txt")
        r = subprocess.run([driver, path, out, f"workers={workers}", "repeats=3", *pins], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stderr[-3000:]); return
        p = compare.parse_core(open(out).read())
    for k in ("status", "iterations", "steps", "continuation", "run_ns", "unknowns"):
        print(k, p.get(k))
    tot = 0
    for name, (calls, items, ns) in p["regions"].items():
        if calls: print(f"  {name:16s} calls={calls:8d} items={items:10d} ms={ns/1e6:9.3f}")
        tot += ns
    print("  regions total ms", tot/1e6)
    print("\n".join(p["plan"][:20]))

main()
