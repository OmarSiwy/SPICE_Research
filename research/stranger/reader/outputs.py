"""What an output may look like, in every card that reads one: blanks, capitals, commas without a second node, brackets that are missing, names inside calls, functions around it, formulas, values inside devices. Two programs byte by byte; where they say otherwise the pairs of sentences are listed once each, with how often, for the eye.
OURS=<circuit-spice> BEFORE=<circuit-spice> outputs.py [all]     a minute. The oracle is BEFORE; `all` lists every deck that differs. Exit 1 where an answer (exit code, stdout, a file) differs, 3 where sentences alone do."""
import collections, os, re, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import edges

CIRCUIT = "v1 a 0 dc .7 ac 1 sin(.7 .2 1meg)\nr1 a b 1k\nd1 b 0 d\nc1 b 0 1p\nx1 b 0 s\nvdd vdd 0 1.8\nrd vdd o 5k\nm1 o a 0 0 n w=5u l=1u\nr7 1 a 1k\nr8 1 0 1k\nr9 net.x a 1k\nr10 net.x 0 1k\n.model d d is=1e-14\n.model n nmos level=1 vto=.4 kp=200u\n.subckt s p q\nr1 p m 1k\nv1 m k 0\nr2 k q 1k\n.ends\n"
OUTPUTS = """v(b)|V(B)|v( b )|v (b)|v(b )|v(b,0)|v(b,a)|V(B,A)|v( b , a )|v(b a)|v(b,)|v(b, )|v(,b)|v(,)|v()|v( )|v|v(|v)|v(b|v b)|(b)|b|B|v(b))|v((b))|v(b,a,o)|v(0)|v(gnd)|v(0,b)|v(nosuch)|v(b,nosuch)|v(1)|v(net.x)|v(NET.X)|v(x1.m)|V(X1.M)|v(x1.nosuch)|v(x1.m,b)|v(m.x1)|v(s.m)|i(v1)|I(V1)|i( v1 )|i(v1,b)|i(v1,)|i(v1,vdd)|i()|i(|i(r1)|i(d1)|i(m1)|i(x1.v1)|i(v.x1.v1)|I(X1.V1)|i(x1)|i(nosuch)|i(b)|v(v1)|id(m1)|ib(m1)|isub(x1.p)
vdb(b)|VDB(B)|vdb(b,a)|vm(b)|vp(b)|vr(b)|vi(b)|vph(b)|vgd(b)|vt(b)|vx(b)|idb(v1)|im(v1)|db(v(b))|mag(v(b))|abs(v(b))|sqrt(v(b))|par('v(b)')|par("v(b)")|par(v(b))|par('v(b)*2')|PAR('V(B)')|par('v(b')|par()|par('')|'v(b)'|"v(b)"|{v(b)}|{v(b)*2}|-v(b)|+v(b)|2*v(b)|v(b)*2|v(b)+v(a)|v(b)-v(a)|v(b)v(a)|v(b),v(a)|v(b) v(a)|x=v(b)|x=par('v(b)')|v(b)=1|v=b|v[b]|v{b}|v<b>|v("b")|v('b')|v(b;a)|v(b:a)|v(b/a)|v(b.a)|v(*)|v(b*)|all|ALL|none|time|TIME|temper|hertz|onoise|inoise|onoise_spectrum|s(1,1)|s11|s_1_1|@d1[vd]|@D1[VD]|@m1[gm]|@m1|@m1[|@m1[]|@m1[gm|@m1[nosuch]|@nosuch[gm]|@m.x1.m1[gm]|@x1.r1[i]|w(m1)|p(r1)|lx4(m1)|y|0|1|1k|$|*|=|,|é(b)|v(é)|v(b)é""".replace("\n", "|").split("|")
CARDS = {
    "save": ".tran 10n 200n\n.save {}", "save, two": ".tran 10n 200n\n.save {} v(a)", "save behind": ".tran 10n 200n\n.save v(a) {}", "probe": ".tran 10n 200n\n.probe {}", "probe beside save": ".tran 10n 200n\n.save v(a)\n.probe tran {}", "print": ".tran 10n 200n\n.print tran {}", "print ac": ".ac dec 1 1k 1meg\n.print ac {}", "save under ac": ".ac dec 1 1k 1meg\n.save {}", "save under op": ".op\n.save {}",
    "meas max": ".tran 10n 200n\n.meas tran q max {}", "meas find": ".tran 10n 200n\n.meas tran q find {} at=50n", "meas when": ".tran 10n 200n\n.meas tran q when {}=.6 rise=1", "meas find when": ".tran 10n 200n\n.meas tran q find v(a) when {}=.6", "meas trig": ".tran 10n 2u\n.meas tran q trig {} val=.6 rise=1 targ v(a) val=.7 fall=1", "meas ac": ".ac dec 1 1k 1meg\n.meas ac q max {}", "meas dc": ".dc v1 0 1 .25\n.meas dc q find {} at=.5", "meas noise": ".noise v(b) v1 dec 1 1k 1meg\n.meas noise q max {}",
    "four": ".tran 10n 2u\n.four 1meg {}", "four, two": ".tran 10n 2u\n.four 1meg v(a) {}", "fft": ".tran 10n 2u\n.fft {} np=64", "tf": ".tf {} v1", "sens": ".sens {}", "noise": ".noise {} v1 dec 1 1k 1meg", "pz": ".pz {} v1", "pz nodes": ".pz a 0 {} 0 vol pol", "trannoise": ".tran 10n 200n\n.trannoise {}", "pnoise": ".pnoise {} v1 dec 1 1k 10k 1meg", "hbnoise": ".hb 1meg 4\n.hbnoise {} v1 dec 1 1k 10k",
    "sp print": "PORTS.sp dec 1 1k 1meg\n.print sp {}", "sp save": "PORTS.sp dec 1 1k 1meg\n.save {}",
    "ic": ".op\n.ic {}=.3", "nodeset": ".op\n.nodeset {}=.3", "step beside": ".op\n.step v1 0 1 .5\n.save {}",
}


def deck(cards):
    circuit = CIRCUIT if "PORTS" not in cards else CIRCUIT.replace("sin(.7 .2 1meg)", "portnum 1 z0 50").replace("vdd vdd 0 1.8", "vdd vdd 0 1.8 portnum 2 z0 50")
    return f"outputs\n{circuit}{cards.replace('PORTS', '')}\n.end\n"


def main():
    decks = {f"{card}: {output}": deck(form.replace("{}", output)) for card, form in CARDS.items() for output in OUTPUTS}
    for name, text in decks.items():
        edges.D[name] = (text, {})
    count, answers, pairs, places = collections.Counter(), [], collections.Counter(), {}
    with ThreadPoolExecutor(8) as pool:
        for name, (ours, before) in zip(decks, pool.map(lambda name: [edges.run(program, *edges.D[name], 0) for program in edges.P], decks)):
            count[{0: "taken", 1: "not complete", 2: "refused"}.get(before[0], str(before[0]))] += 1
            if ours == before:
                continue
            if (ours[0], ours[1], ours[3]) != (before[0], before[1], before[3]):
                answers.append(f"{name}: exit {before[0]} to {ours[0]}, was {(before[2] or before[1])[-120:]!r}, is {(ours[2] or ours[1])[-120:]!r}")
            old, new = ([line for line in side[2].decode(errors="replace").split("\n") if line] for side in (before, ours))
            pair = " / ".join(line for line in old if line not in new), " / ".join(line for line in new if line not in old)
            shape = tuple(re.sub(r"'[^']*'", "'..'", part) for part in pair)
            pairs[shape] += 1
            places.setdefault(shape, []).append((name, pair))
    for shape, number in pairs.most_common():
        name, pair = places[shape][0]
        print(f"{number} times, first at [{name}]\n   was {pair[0]}\n   is  {pair[1]}")
        if "all" in sys.argv:
            print("   " + "; ".join(name for name, _ in places[shape]))
    print("\n".join(f"ANSWER {line}" for line in answers))
    print(f"{len(decks)} decks, {len(OUTPUTS)} outputs in {len(CARDS)} cards: {len(answers)} other answers, {sum(pairs.values())} with other sentences; BEFORE: {dict(count)}")
    return 1 if answers else 3 if pairs else 0


if __name__ == "__main__":
    sys.exit(main())
