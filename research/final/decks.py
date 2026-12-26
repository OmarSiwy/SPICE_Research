"""Writes the decks of final.py that nobody keeps: the FinFET chains (research/finfet/chain.py) and digital_pll from its settled state (research/vs-ngspice/fastest.py). Starts no simulator.

    nix develop -c spice-env python3 -B research/final/decks.py   (numpy)"""
import os, re, subprocess, sys
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..") + "/"; W = "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work"
os.environ.setdefault("TESTBED_DATA", W + "/testbed-data")
F = os.environ.get("FINAL_OUT", W + "/final") + "/decks"; os.makedirs(F, exist_ok=True)
for n in ("2000", "500"):  # stages: two transistors each
    subprocess.run([sys.executable, R + "finfet/chain.py", n, F, "/home/omare/Documents/Projects/Ongoing/spice-work/rivals/try/finfet/osdi/bsimcmg.osdi", "cut=125"], check=True)
    # The same chains as a user of ours writes them (docs/frontend/5-models.md): the cards as published, and M lines.
    text = open(f"{F}/asap7_{n}.cir").read()
    text = re.sub(r"(?m)^\.model m0 .*$", ".include " + os.path.abspath(R + "../tests/fixtures/frontend/asap7_rvt.pm"), text)
    text = re.sub(r"(?m)^\.model m1 .*\n", "", text)
    text = re.sub(r"(?m)^n([np]\d+) (.*) m[01]$", lambda m: f"m{m[1]} {m[2]} {m[1][0]}mos_rvt l=20n nfin=3", text)
    assert text.count("mos_rvt l=20n") == 2 * int(n) and ".model" not in text, "chain.py writes otherwise now"
    open(f"{F}/asap7_{n}.ours.cir", "w").write(re.sub(r"(?m)^pre_osdi .*\n", "", text))
sys.path.insert(0, R + "vs-ngspice")
import fastest
circuit = fastest.Layout("digital_pll")
open(F + "/digital_pll.txt", "w").write(circuit.core)
open(F + "/digital_pll.cir", "w").write(fastest.deck_of(circuit, "digital_pll.data", "KLU", 0))
print(sorted((f, os.path.getsize(F + "/" + f) // 1000) for f in os.listdir(F)), "kB")
