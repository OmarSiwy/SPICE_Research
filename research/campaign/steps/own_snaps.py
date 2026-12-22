"""Pulses from 3 to 80 ps through three loaded inverters: where the testbed's grid leaves ngspice's (README, "What it cannot say")."""
import compare

PS = 1e-12


def pulses(width, edge=.2, period=400):
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, 100 * PS, edge * PS, edge * PS, width * PS, period * PS)
    for k, load in enumerate((1e-15, 10e-15, 50e-15)):
        d.inverter("in", f"o{k}")
        d.c(f"o{k}", "0", load)
        d.inverter(f"o{k}", f"p{k}")
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


CASES = {f"pulse_{w}ps": (lambda w=w: pulses(w)) for w in (3, 10, 25, 50, 80)}
CASES["pulse_3ps_e2"] = lambda: pulses(3, 2)
for w, period in ((3, 100), (10, 100), (30, 100), (3, 50)):
    CASES[f"train_{w}ps_{period}"] = lambda w=w, period=period: pulses(w, period=period)
