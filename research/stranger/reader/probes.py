"""What a plot holds where a deck has a .save, a .probe, a .print and a .plot beside each other, and what is said of the names it does not hold.
OURS=<circuit-spice> NG=<ngspice 47> [BEFORE=<circuit-spice>] probes.py     half a minute, through busy.sh
Oracles: what a `.probe` adds to the columns of the .save alone is what it adds in ngspice, or a warning says why not; a `.print` or `.plot` adds and takes nothing, and what it names and no .save keeps is told; each column has the bits of
the run that saves everything. Exit 1: a fault."""
import collections, itertools, os, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

OURS, NG, BEFORE = os.environ["OURS"], os.environ["NG"], os.environ.get("BEFORE")
CIRCUIT = "probes\nv1 a 0 dc 0.7 ac 1 sin(0.7 0.2 1meg)\nr1 a b 1k\nr2 b 0 2k\nc1 b 0 1p\nd1 b k d\nvk k 0 0\nx1 b s\n.model d d is=1e-14\n.subckt s p\nr1 p m 1k\nvm m q 0\nr2 q 0 1k\n.ends\n"
SAVES = ("", ".save v(a)", ".save all", ".save i(v1)", ".save v(a) v(b) i(v1)", ".save V( A )", ".save v(a)\n.save v(k)", ".save v(nosuch) v(a)", ".save none", ".save a", ".save @d1[id] v(a)", ".save v(x1.m)")
NAMES = ("v(b)", "V(B)", "v( b )", "v(a)", "v(a,b)", "v(b) v(k)", "i(v1)", "I(V1)", "i(vk)", "v(x1.m)", "V(X1.Q)", "i(x1.vm)", "i(v.x1.vm)", "v(nosuch)", "v(nosuch) v(b)", "i(r1)", "i(d1)", "i(x1)", "alli", "all", "", "tran v(b)", "op v(b)", "ac v(b)", "dc v(b)", "b", "p(r1)", "vd(r1)", "vd(d1)",
    "v(b)*2", "par('v(b)*2')", "vdb(b)", "vm(b)", "v(0)", "v(b,0)", "v(b,)", "v()", "v(b", "@d1[id]", "i(nosuch)", "v(b)=1", "'v(b)'", "$ v(b)", "v(b) ; v(k)", "v(b),v(k)", "\n+ v(b)")
CARDS = (".probe", ".PROBE", ".print tran", ".print op", ".print", ".plot tran", ".plot op")
ANALYSES = (".op", ".tran 10n 300n", ".ac dec 1 1k 1meg", ".dc v1 0 1 0.25")


def ours(program, deck):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/d.sp", "w").write(deck)
        done = subprocess.run([program, "d.sp", "out=o.csv", "threads=1"], cwd=folder, capture_output=True, text=True, timeout=30)
        text = open(folder + "/o.csv").read() if os.path.exists(folder + "/o.csv") else ""
        rows = [line.split(",") for line in text.split("\n") if line]
        return done.returncode, {name.removesuffix("_re"): tuple(row[k] for row in rows[1:]) for k, name in enumerate(rows[0]) if not name.endswith("_im")} if rows else {}, [line for line in (done.stdout + done.stderr).split("\n") if re.search("warning|refused|COMPLETE", line)]


def theirs(deck):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        open(folder + "/d.sp", "w").write(deck)
        done = subprocess.run([NG, "-b", "-r", "o.raw", "d.sp"], cwd=folder, capture_output=True, text=True, timeout=30, errors="replace")
        head = re.split(rb"\n(?:Binary|Values):", open(folder + "/o.raw", "rb").read())[0].decode(errors="replace") if os.path.exists(folder + "/o.raw") else ""
        return done.returncode, {line.split("\t")[2].lower() for line in head.split("Variables:\n")[-1].split("\n") if line.count("\t") >= 3} if head else set()


def plain(name):
    """One spelling for both: a source inside a subcircuit is `v.x1.vm` there, and a diode's current `@d1[id]`."""
    return re.sub(r"^i\((.*)\)$", lambda m: f"i({re.sub(r'^v[.]', '', m[1])})", name.lower().replace("#branch", ""))


def main():
    decks = {(analysis, save, card, name): f"{CIRCUIT}{analysis}\n{save}\n{card} {name}\n.end\n" for analysis in ANALYSES for save in SAVES for card in CARDS for name in NAMES}
    alone = {(analysis, save): f"{CIRCUIT}{analysis}\n{save}\n.end\n" for analysis in ANALYSES for save in SAVES}
    saved, there_saved = {key: ours(OURS, deck) for key, deck in alone.items()}, {key: {plain(one) for one in theirs(deck)[1]} for key, deck in alone.items()}
    count, faults, shown = collections.Counter(), 0, collections.Counter()

    def ask(key):
        probe = "probe" in key[2].lower()
        return key, ours(OURS, decks[key]), theirs(decks[key]) if probe else None, ours(BEFORE, decks[key]) if BEFORE else None

    with ThreadPoolExecutor(8) as pool:
        for (analysis, save, card, name), (code, mine, said), there, before in pool.map(ask, decks):
            bad, words, base = [], " ".join(said).lower(), saved[analysis, save][1]
            everything = {plain(one): one for one in saved[analysis, ""][1]}
            new_words = [line for line in said if line not in saved[analysis, save][2]]
            if code == 2:
                count["refused"] += 1
                bad += [] if said else ["refused without a word"]
            else:
                here = {plain(one) for one in mine}
                bad += ["a column has other numbers than the run that saves everything"] if any(mine[one] != saved[analysis, ""][1].get(one, mine[one]) for one in mine) else []
                bad += [f"the card took {one} away" for one in sorted({plain(one) for one in base} - here)]
                added = here - {plain(one) for one in base}
                if there is not None:
                    due = {plain(one) for one in there[1]} - there_saved[analysis, save]
                    if there[1]:
                        for one in sorted(due - here):
                            count["ngspice adds it, here told" if new_words else "ngspice adds it, SILENT"] += 1
                            bad += [] if new_words else [f"ngspice adds {one}, nothing said"]
                        for one in sorted(added - due - there_saved[analysis, save]):
                            count["added here alone"] += 1
                            bad.append(f"adds {one}, ngspice does not")
                        count["the same added"] += len(added & due)
                else:
                    bad += [f"{card} adds {one}" for one in sorted(added)]
                    left = [one for one in everything if one in re.sub(r"\s", "", name.lower()) and one not in here]
                    if left:
                        count["left out, told" if new_words else "left out, SILENT"] += 1
                        bad += [] if new_words else [f"{left} is left out, nothing said"]
                    elif new_words:
                        count["all there or nobody's, and yet told"] += 1
            if before and before[0] != code:
                bad.append(f"exit {before[0]} to {code}")
            if before and before[1] != mine and there is None:
                bad.append("not the columns of BEFORE")
            for one in bad:
                faults += 1
                kind = (card.lower().split()[0], re.sub(r"\d", "", one)[:40], name)
                shown[kind] += 1
                if shown[kind] == 1:
                    print(f"FAULT {analysis} / {save!r} / {card} {name!r}: {one}; here {sorted(mine)}; ngspice {sorted(there[1]) if there else '-'}; {new_words[:2]}"[:420], flush=True)
    print(f"{len(decks)} decks, {faults} faults of {len(shown)} kinds; {dict(count)}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
