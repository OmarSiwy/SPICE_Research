"""Writes every case's core description (compare.py's own generator) into out/desc/."""
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("compare", "/home/claude/work/circuit-core/research/vs-ngspice/compare.py")
sys.dont_write_bytecode = True
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
out = "/home/claude/work/r5/runtime/out/desc"; os.makedirs(out, exist_ok=True)
if __name__ == "__main__":
    for n, f in m.CASES.items():
        d = f(); open(f"{out}/{n}.txt", "w").write(d.core_text()); print(n, d.size())
