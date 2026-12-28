"""Small signals and noise about a period: a name, a kind, a netlist, its cards; a sweep of 41 points over four decades about each."""
import decks
import judges

PUMPED = judges.PUMPED[2][1] + judges.CLOCK
TABLE = [
    ("Gilbert cell", "mixer", judges.cell(), "100meg", 32, "vrf", "op,on"),
    ("Gilbert cells, 50", "mixer", decks.cells(50).replace("vrf s 0 0.7", "vrf s 0 0.7 ac 1"), "100meg", 32, "vrf", "s"),
    ("clocked pair", "switched", decks.kept.B4 + judges.PAIR, "100meg", 32, "vs", "a,b"),
    ("ring mixer", "mixer", judges.RING, "100meg", 32, "vs", "a,b"),
    ("amplifier 1000", "amplifier", decks.sized(1000), "100meg", 32, "vin", "out"),
    ("switched capacitor", "switched", PUMPED, "1meg", 32, "vs", "y"),
    ("BSIM4 switch on 1p", "switched", decks.kept.switch("1p").replace("vdd in 0 0.4", "vdd in 0 0.4 ac 1"), "10meg", 64, "vdd", "x"),
]


def every(points=10):
    for name, kind, deck, tone, harmonics, source, output in TABLE:
        top = float(tone.replace("meg", "e6"))
        sweep = f"dec {points} {top / 1000:g} {top * 10:g}"
        yield f"{name}, .pac", kind, deck, f".pac {tone} {sweep}"
        yield f"{name}, .hbnoise", kind, deck, f".hb {tone} {harmonics}\n.hbnoise v({output}) {source} {sweep}"
