"""The attack and gain decks of the `evaluations` batch (own.py at branch c-evaluations, 9b7303d), copied unchanged."""
import cases  # noqa: F401
import compare

def inverters(d, count, first="in", load=0.0, vdd="vdd"):
    previous = first
    for k in range(count):
        d.inverter(previous, f"o{k}", vdd=vdd)
        if load:
            d.c(f"o{k}", "0", load)
        previous = f"o{k}"


def sleeper():
    """Eight inverters that sleep for 4 ns while their supply creeps by 40 mV, then meet an edge of 2 ps."""
    d = compare.Description()
    d.vpulse("vdd", "vdd", "0", compare.SUPPLY, compare.SUPPLY - .04, .1e-9, 3.8e-9, 1e-12, 1e-9, 20e-9)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, 4e-9, 2e-12, 2e-12, .5e-9, 20e-9)
    inverters(d, 8)
    return compare.with_analysis(d, ("tran", 10e-12, 5e-9))


def latch():
    """Two latches let go 2 mV and 0.2 mV from their balance: the answer grows out of what the first iterates leave."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vsh", "sh", "0", compare.SUPPLY, 0.0, .3e-9, 20e-12, 20e-12, 20e-9, 40e-9)
    for k, offset in enumerate((2e-3, .2e-3)):
        a, b, m = f"a{k}", f"b{k}", f"m{k}"
        d.inverter(a, b)
        d.inverter(b, a)
        d.vdc(f"vo{k}", f"s{k}", "0", .55 + offset)
        d.vdc(f"vp{k}", m, "0", .55)
        d.m("nch", 3.2, a, "sh", f"s{k}", "0")
        d.m("nch", 3.2, b, "sh", m, "0")
        d.c(a, "0", 2e-15)
        d.c(b, "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def crossing():
    """Pass transistors between two capacitors driven against each other: Vds changes its sign eight times, and a held node
    waits 3 ns on its leakage."""
    d = compare.Description()
    d.vdc("von", "on", "0", compare.SUPPLY)
    d.vpulse("va", "a", "0", .2, .7, .05e-9, .3e-9, .3e-9, .2e-9, 1e-9)
    d.vpulse("vb", "b", "0", .7, .2, .15e-9, .3e-9, .3e-9, .2e-9, 1e-9)
    d.vpulse("vg", "g", "0", compare.SUPPLY, 0.0, 1e-9, 5e-12, 5e-12, 20e-9, 40e-9)
    for k, (gate, w) in enumerate((("on", .4), ("on", 1.6), ("g", .8))):
        d.r("a", f"x{k}", 2e3)
        d.r("b", f"y{k}", 2e3)
        d.m("nch", w, f"x{k}", gate, f"y{k}", "0")
        d.c(f"y{k}", "0", 5e-15)
        d.m("nch", .8, f"y{k}", "g", f"h{k}", "0")
        d.c(f"h{k}", "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def snap():
    """Gates that go from cut-off to strong inversion in 0.2 ps, into loads that hardly move meanwhile; pulses of 3 ps,
    so that the step falls to femtoseconds again and again."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, .1e-9, .2e-12, .2e-12, 3e-12, .1e-9)
    for k, load in enumerate((1e-15, 10e-15, 50e-15)):
        d.inverter("in", f"o{k}")
        d.c(f"o{k}", "0", load)
        d.inverter(f"o{k}", f"p{k}")
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def crowd():
    """400 inverters asleep on one supply of 20 ohm and 0.2 pF, which 20 more shake: every sleeper's error lands in one node."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, .2e-9, 50e-12, 50e-12, .4e-9, 1e-9)
    d.vdc("vlow", "low", "0", .1)
    d.r("vdd", "rail", 20.0)
    d.c("rail", "0", .2e-12)
    for k in range(400):
        d.inverter("low", f"q{k}", vdd="rail")
    inverters(d, 20, vdd="rail", load=2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 3e-9))


# Built to break a replay whose region of trust comes from what the device showed so far.
def opamp(closed):
    """The `iterations` batch's amplifier (its own.py): five transistors and a common-source stage, a follower or open."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vdc("vbias", "bias", "0", 0.55)
    minus = "out"
    if closed:
        d.vpulse("vin", "plus", "0", 0.55, 0.75, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    else:
        d.vpulse("vin", "plus", "0", 0.57, 0.63, 2e-9, 0.2e-9, 0.2e-9, 18e-9, 40e-9)
        d.vdc("vref", "minus", "0", 0.6)
        minus = "minus"
    d.m("nch", 3.2, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "mirror", minus, "tail", "0")
    d.m("nch", 3.2, "first", "plus", "tail", "0")
    d.m("pch", 1.6, "mirror", "mirror", "vdd", "vdd")
    d.m("pch", 1.6, "first", "mirror", "vdd", "vdd")
    d.m("pch", 6.4, "out", "first", "vdd", "vdd")
    d.m("nch", 6.4 if closed else 4, "out", "bias", "0", "0")
    if closed:
        d.c("out", "zero", 10e-15)
        d.r("zero", "first", 1e3)
    d.c("out", "0", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9) if closed else ("tran", 0.1e-9, 40e-9))


def analog_chain():
    """The `iterations` batch's eight inverters at their threshold: a gain of 23 a stage."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.56, 0.572, 1e-9, 0.2e-9, 0.2e-9, 19e-9, 40e-9)
    inverters(d, 8)
    return compare.with_analysis(d, ("tran", 0.1e-9, 40e-9))


GAIN = {"opamp_loop": lambda: opamp(True), "opamp_open": lambda: opamp(False), "chain_analog": analog_chain}
ATTACKS = {"sleeper": sleeper, "latch": latch, "crossing": crossing, "snap": snap, "crowd": crowd}
