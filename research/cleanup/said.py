#!/usr/bin/env python3
"""What a user can say about output, measures, options and analyses, each word in a deck of its own, in every format, on two programs byte for byte: the decks that would reach what a cleanup takes out.
OURS=<circuit-spice> BEFORE=<circuit-spice of main> said.py     under a minute
A word that BEFORE refuses is asked too, for OURS must refuse it in the same words. The words are HSPICE's, PSpice's, LTspice's and ngspice's, written down by one who had not read what goes. The oracle is BEFORE.
26 December 2026: 3,753 runs, 1,557 of them taken by main; 9d88913e and the first cleanup's head say the same, and against 7b4ec915 165 words are other.
Exit 1: other bytes on stdout, on stderr or in a file, or another exit code. The last lines say how many of the words BEFORE takes, or the run would say nothing."""
import collections, os, resource, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

PROGRAMS = [os.path.abspath(os.environ[who]) for who in ("OURS", "BEFORE")]
FORMATS = ("csv", "raw", "ascii", "psf", "citi", "touchstone", "sst2", "fsdb", "print", "json", "nutmeg")
MOS = ".model n nmos level=1 vto=0.5 kp=200u lambda=0.05 kf=1e-26 af=1 cgso=0.2n cgdo=0.2n tox=8n\n"
WAVE = "v1 a 0 dc 0.8 ac 1 pulse(0 1.8 1n 0.5n 0.5n 4n 10n)\nvd d 0 1.8\nr1 a b 1k\nc1 b 0 0.5p\nm1 o b 0 0 n w=5u l=1u\nr2 d o 10k\nc2 o 0 20f\n" + MOS
PORTS = "v1 a 0 dc 0 ac 1 portnum 1 z0=50\nr1 a b 20\nl1 b c 2n\nc1 c 0 1p\nv2 c 0 dc 0 ac 0 portnum 2 z0=50\n"
RING = "vd d 0 1.8\n" + MOS + ".model p pmos level=1 vto=-0.5 kp=80u lambda=0.05 cgso=0.2n cgdo=0.2n tox=8n\n" + "".join(
    f"mp{k} n{k} n{(k - 1) % 3} d d p w=4u l=0.5u\nmn{k} n{k} n{(k - 1) % 3} 0 0 n w=2u l=0.5u\nc{k} n{k} 0 20f\n" for k in range(3)) + ".ic v(n0)=0 v(n1)=1.8\n"
TRAN, AC, DC, OP = ".tran 0.1n 40n", ".ac dec 5 1k 1g", ".dc v1 0 1.8 0.1", ".op"

MEASURES = """x trig v(b) val=0.9 rise=1 targ v(o) val=0.9 fall=1 | x trig at=2n targ v(b) val=0.9 cross=3 | x trig v(b) val=0.9 td=5n rise=last targ v(o) val=0.9 fall=last | x when v(b)=0.9 | x when v(b)=v(o) cross=2
x when v(b)=0.9 td=trig | x find v(o) when v(b)=0.9 fall=2 | x find v(o) at=5n | x find v(o) at=y | x deriv v(b) at=2n | x deriv v(b) when v(b)=0.9 rise=1 | x derivative v(b) at=2n | x avg v(o) | x avg v(o) from=1n to=20n
x rms v(o) from=1n to=20n | x max v(o) | x min v(o) | x pp v(o) | x integ i(vd) from=0 to=20n | x integral i(vd) | x param='1+2' | x param='y*2' | x err v(b) v(o) | x err1 v(b) v(o) | x err2 v(b) v(o) | x err3 v(b) v(o)
x jitter v(b) val=0.9 rise=1 | x thd v(o) | x em_avg i(vd) | x emavg i(vd) | x max_at v(o) | x min_at v(o) | x find par('v(o)*2') at=5n | x max par('abs(v(o)-v(b))') | x max v(o) goal=1.8 | x max v(o) goal=1.8 weight=2 minval=1e-9
x avg v(o) print=0 | x avg v(o) from=30n to=20n | x when v(b)=9 | x when v(b)=0.9 rise=99 | x find v(nosuch) at=1n | x max v(o) from=1n | x max v(o) to=9n | x find time when v(b)=0.9 | x find v(b,o) at=3n | x max i(r1) | x max @m1[id]
x stddev v(o) | x median v(o) | x slewrate v(o) | x duty v(b) | x freq v(b) | x period v(b) val=0.9 | x settle v(o) | x overshoot v(o) | x crossings v(b) val=0.9 | x delay v(b) v(o) | x q | x bw v(o)""".replace("\n", " | ").split(" | ")
SMALL = """x max vdb(o) | x max vm(o) | x find vp(o) at=1meg | x when vdb(o)=0 | x find vdb(o) when vp(o)=-90 | x trig at=1k targ vdb(o) val=-3 fall=1 | x max vr(o) | x max vi(o) | x find vgd(o) at=1meg | x integ v(o) from=1k to=1meg""".replace("\n", " | ").split(" | ")
SPECTRUM = """x thd v(o) | x thd v(o) nbharm=5 | x snr v(o) | x sndr v(o) | x enob v(o) | x sfdr v(o) | x sinad v(o) | x find vm(o) at=100meg | x find vdb(o) at=100meg | x max vm(o) | x max vdb(o) from=50meg to=500meg | x when vdb(o)=-20
x thd v(o) maxfreq=1g | x snr v(o) binsiz=3 | x sfdr v(o) minfreq=10meg | x find v(o) at=100meg | x thd v(b) nbharm=3 maxfreq=1g""".replace("\n", " | ").split(" | ")
NOISE = "x find inoise at=1k | x find onoise at=1k | x integ onoise from=1k to=1meg | x max inoise | x find onoise_total at=1k | x param='inoise_total*1'".split(" | ")
PRINTS = """.print {k} v(b) v(o) | .print {k} v(b,o) i(vd) | .print {k} par('v(o)*i(vd)') | .print {k} @m1[id] @m1[gm] | .plot {k} v(o) | .plot {k} v(o) (0,2) | .probe {k} v(o) | .probe | .probe v(o) i(m1) | .save all | .save v(o) | .save @m1[vth] | .save none
.graph {k} v(o) | .print {k} vdb(o) vp(o) | .print {k} vm(o) vr(o) vi(o) | .print {k} v(nosuch) | .print | .print {k} all | .width out=80 | .print {k} i(r1) i(c1) | .print {k} id(m1) ig(m1) | .print {k} lx4(m1) lv9(m1) | .print {k} w(m1) p(r1) | .print {k} deriv('v(o)')
.print {k} x='v(o)' y='v(b)+1' | .stim {k} v(o) | .stim tran pwl filename=x v1=v(o) from=0 to=10n npoints=5 | .wrdata x v(o) | .four 100meg v(o) | .four 100meg v(o) v(b) | .four 100meg 5 v(o) | .fft v(o) | .fft v(o) np=256 window=hann format=unorm
.fft v(o) start=10n stop=30n np=64 freq=100meg fmin=1meg fmax=1g window=blackman | .measure fft x thd v(o) | .meas fft x snr v(o) | .meas fft x enob v(o) | .meas fft x sfdr v(o) | .meas fft x sinad v(o) | .meas fft x find vm(o) at=100meg
.jitter v(b) | .check | .assert v(o)<3 | .check rise(0.5n 0.1n) v(b) | .check edge(ref=b rise) v(o) | .check slew v(b) | .check irdrop v(d)=0.1 | .biaschk nmos terminal1=ng terminal2=ns limit=1 | .soa | .optimize | .meas tran_cont x when v(b)=0.9 rise=1
.meas tran_cont x find v(o) at=y | .meas cont x max v(o) | .mc 5 tran v(o) max | .mc 5 | .wcase tran v(o) max | .step param q 1 3 1 | .step temp 0 100 50 | .temp 0 100 | .alter | .alter second | .data t q 1 2 .enddata | .title other | .end extra
.option post=1 | .option post | .option probe | .option ingold=2 | .option ingold=1 numdgt=4 | .option numdgt=12 | .option measdgt=8 | .option measout=1 | .option measform=3 | .option measfile=1 | .option autostop | .option autostop='x' | .option accurate | .option runlvl=5
.option delmax=0.1n | .option method=gear | .option method=trap | .option maxord=1 | .option reltol=1e-5 | .option list node opts | .option acct | .option nomod nopage | .option captab | .option brief | .option interp | .option savecurrents | .option probe post=2
.option estimate | .option monte=5 | .option seed=7 | .option statistical | .option sampling_method=lhs | .option scale=1 | .option mcbrief=1 | .option parhier=local | .option csdf | .option unwrap | .option dcstep=1 | .option bypass=1 | .option bypass=0 | .option threads=1 | .option noise_total
.sss v(o) scales=3 | .variation | .dcmatch v(o) | .acmatch v(o) | .lstb mode=single vsource=v1 | .loopstab v1 | .trannoise v(o) | .options trannoise=1 | .noise v(o) v1 dec 2 1k 1meg | .noise v(o) v1 dec 2 1k 1meg 1 | .tf v(o) v1 | .sens v(o) | .sens v(o) ac dec 1 1k 1meg | .pz b 0 o 0 vol pz
.disto dec 2 1k 1meg | .lin | .lin format=touchstone | .lin noisecalc=1 | .net v(o) v1 | .snosc v(o) | .phasenoise v(o) dec 2 1k 1meg | .ptdnoise v(o) time | .op all | .op 5n | .dc v1 0 1.8 0.6 vd 1 2 0.5 | .ac lin 3 1k 3k | .ac oct 2 1k 8k | .ac list 1k 2k | .tran 0.1n 10n 2n 0.05n
.tran 0.1n 10n uic | .tran 0.1n 5n 0.2n 10n | .tran 0.1n 10n sweep q 1 3 1 | .tran 0.1n 10n sweep monte=3 | .tran 0.1n 10n sweep optimize=o results=x model=m | .dc v1 0 1.8 0.6 monte=3 | .save v(o) type=nodeset file=x time=5n | .savebias x op | .load file=x | .wrs2p x | .write x v(o)""".replace("\n", " | ").split(" | ")


def decks():
    """name -> text; what is measured goes with a second measure `y`, that one may name the other."""
    def of(circuit, *cards):
        return "said\n.param q=1\n" + circuit + "\n".join(cards) + "\n.end\n"
    for kind, analysis, words in (("tran", TRAN, MEASURES), ("ac", AC, SMALL + MEASURES), ("dc", DC, MEASURES)):
        for form in ((".meas", ".measure") if kind == "tran" else (".meas",)):
            for word in words:
                yield f"{form} {kind} {word}", of(WAVE, analysis, f".meas {kind} y when v(b)=0.5", f"{form} {kind} {word}")
    for word in NOISE:
        yield f".meas noise {word}", of(WAVE, ".noise v(o) v1 dec 5 1k 1meg", ".meas noise " + word)
    for word in SPECTRUM:
        yield f".meas fft {word}", of(WAVE, TRAN, ".fft v(o) np=256 freq=100meg", ".fft v(b) np=256 window=hann", ".meas fft " + word)
    for word in PRINTS:
        for kind, analysis in (("tran", TRAN), ("ac", AC), ("dc", DC), ("op", OP)) if "{k}" in word else (("tran", TRAN),):
            yield f"{word.format(k=kind)} beside {analysis}", of(WAVE, analysis, word.format(k=kind).replace(".data t q 1 2 .enddata", ".data t q\n1\n2\n.enddata"))
    for word in (".sp lin 5 1meg 1g", ".sp lin 5 1meg 1g 1", ".sp dec 3 1meg 1g\n.print sp s(1,1) s(2,1)", ".sp dec 3 1meg 1g\n.meas sp x max s_2_1", ".ac dec 3 1meg 1g\n.lin sparcalc=1", ".ac dec 3 1meg 1g\n.net v(c) v1", ".ac dec 3 1meg 1g\n.print s21(db) s11(m)"):
        yield "ports " + word, of(PORTS, word)
    for word in (".pss 100meg 10n n1 128 5 50 1m uic", ".pss oscnode=n1", ".hb 500meg", ".hboscvprobe", ".pss 500meg 5n n1 128 5\n.pnoise v(n1) dec 2 1k 1meg", ".snosc tone=1g oscnode=n1", ".tran 10p 20n uic\n.meas tran f trig v(n1) val=0.9 rise=5 targ v(n1) val=0.9 rise=6\n.meas tran g param='1/f'"):
        yield "ring " + word, of(RING, word)
    for word in ("r9 o 0 r=agauss(100k,1k,3)", "r9 o 0 100k dev=5%", "r9 o 0 100k lot=5%", "r9 o 0 {gauss(100k,0.1,3)}", "r9 o 0 {mc(100k,0.1)}"):
        for run in (".mc 5 tran v(o) max", ".tran 0.1n 20n sweep monte=5\n.meas tran x max v(o)", ".step param q 1 5 1\n.tran 0.1n 20n\n.meas tran x max v(o)", ".op\n.mc 7", ".tran 0.1n 20n\n.mc 6\n.meas tran x max v(o)\n.meas tran y min v(o)"):
            yield f"{word} with {run}", of(WAVE, word, run)


def run(program, text, form):
    def bound():
        resource.setrlimit(resource.RLIMIT_AS, (3 << 30, 3 << 30))
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(os.path.join(folder, "deck.cir"), "w").write(text)
        words = [] if form == "print" else ["out=out.data", f"format={form}"]
        try:
            done = subprocess.run([program, "deck.cir", *words, "threads=1"], cwd=folder, capture_output=True, timeout=60, preexec_fn=bound)
        except subprocess.TimeoutExpired:
            return "no end"
        return done.returncode, done.stdout, done.stderr, {name: open(os.path.join(folder, name), "rb").read() for name in sorted(os.listdir(folder)) if name != "deck.cir"}


def main():
    jobs = [(name, text, form) for name, text in decks() for form in (FORMATS if not name.startswith((".meas ac", ".meas dc", ".measure")) else ("csv", "print"))]
    count, moved = collections.Counter(), collections.Counter()
    with ThreadPoolExecutor(5) as pool:
        for (name, text, form), (ours, before) in zip(jobs, pool.map(lambda job: [run(program, *job[1:]) for program in PROGRAMS], jobs)):
            ends = before[0] if before != "no end" else before
            count[{0: "taken", 1: "not complete", 2: "refused"}.get(ends, str(ends))] += 1
            if ours != before:
                moved[name] += 1
                if moved[name] == 1:
                    print(f"FAULT {name!r}, format {form}: BEFORE ends with {ends}, OURS with {ours[0]}\n   was {(before[1] + before[2])[-160:]!r}\n   is  {(ours[1] + ours[2])[-160:]!r}")
    print(f"{len(jobs)} runs of {len(set(name for name, *_ in jobs))} words: " + ", ".join(f"{number} {what}" for what, number in count.most_common()) + f" by BEFORE; {len(moved)} words other")
    return bool(moved)


if __name__ == "__main__":
    sys.exit(main())
