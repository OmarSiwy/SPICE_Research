#!/usr/bin/env python3
"""Every kind of card in every spelling: each of the cards below is written with its words swapped, left out, doubled, in braces and
quotes, with commas for blanks, a number or a word behind it, and both programs are asked for one number of the circuit around it.

    python3 -I spellings.py <circuit-spice> [kept=spellings.tsv]           against ngspice's answers as they are kept
    python3 -I spellings.py <circuit-spice> ngspice=<ngspice> out=<file>   asks ngspice anew and writes them

Where both answer and the answers part and no warning was given, nobody was told: SILENT. A row of the kept file that is SILENT has its
reason behind it. Exit 1 where one is silent that is not so there, or where a card that was the same is no longer.
"""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

# What a silent difference is there for: by kind and spelling.
KNOWN = {
    ("Vsin", "swap 1e4 30)"): "nonsense: a number behind the bracket",
    ("Vexp", "swap 4u 1u)"): "nonsense: a number behind the bracket",
    ("func", "a pair behind"): "nonsense: an assignment behind a function's body",
    ("temp", "comma at the end"): "ngspice takes no temperature from it, 27 degrees",
    ("temp", "a number behind"): "two temperatures are two runs here; ngspice takes neither",
    ("temp", "77 twice"): "two temperatures are two runs here; ngspice takes neither",
    ("option", "temp twice"): "on one card ngspice keeps the first, here the last; on two cards both keep the last",
    ("option", "tnom twice"): "on one card ngspice keeps the first, here the last; on two cards both keep the last",
}
# Name, the circuit around the card, the card, what is asked for, the analysis.
CARDS = [
    ("R","v1 a 0 1\nCARD\nr9 b 0 1k\n","r1 a b 1k tc1=1m tc2=2u m=2 scale=3 dtemp=5","v(b)","op"),
    ("Rmod","v1 a 0 1\n.model rm r rsh=100 tc1=2m\nCARD\nr9 b 0 1k\n","r1 a b rm l=10u w=2u","v(b)","op"),
    ("C","v1 a 0 ac 1\nCARD\nr9 b 0 1k\n","c1 a b 100p tc1=1m m=2 scale=3 dtemp=5","vm(b)","ac lin 3 0.9meg 1.1meg"),
    ("L","v1 a 0 ac 1\nCARD\nr9 b 0 1k\n","l1 a b 100u m=2 scale=3","vm(b)","ac lin 3 0.9meg 1.1meg"),
    ("Vpulse","CARD\nr9 b 0 1k\n","v1 b 0 dc 1 pulse(0 2 1u 1u 1u 3u 10u)","v(b)","tran 0.1u 5u"),
    ("Vsin","CARD\nr9 b 0 1k\n","v1 b 0 sin(1 2 100k 1u 1e4 30)","v(b)","tran 0.1u 8.3u"),
    ("Vpwl","CARD\nr9 b 0 1k\n","v1 b 0 pwl(0 0 1u 1 2u 3 9u 5)","v(b)","tran 0.1u 5u"),
    ("Vexp","CARD\nr9 b 0 1k\n","v1 b 0 exp(0 2 1u 1u 4u 1u)","v(b)","tran 0.1u 5u"),
    ("Vac","CARD\nr9 a b 1k\nr8 b 0 1k\n","v1 a 0 dc 2 ac 3 45","vr(b)","ac lin 3 0.9k 1.1k"),
    ("I","CARD\nr9 b 0 1k\n","i1 0 b dc 1m ac 2 m=3","v(b)","op"),
    ("E","v1 a 0 2\nCARD\nr9 b 0 1k\n","e1 b 0 a 0 3","v(b)","op"),
    ("Evol","v1 a 0 2\nCARD\nr9 b 0 1k\n","e1 b 0 vol='2*v(a)+1'","v(b)","op"),
    ("G","v1 a 0 2\nCARD\nr9 b 0 1k\n","g1 0 b a 0 2m m=2","v(b)","op"),
    ("F","v1 a 0 2\nr1 a c 1k\nv2 c 0 0\nCARD\nr9 b 0 1k\n","f1 0 b v2 3 m=2","v(b)","op"),
    ("H","v1 a 0 2\nr1 a c 1k\nv2 c 0 0\nCARD\nr9 b 0 1k\n","h1 b 0 v2 500","v(b)","op"),
    ("B","v1 a 0 2\nCARD\nr9 b 0 1k\n","b1 b 0 v=2*v(a)+sin(0.5)","v(b)","op"),
    ("Bi","v1 a 0 2\nCARD\nr9 b 0 1k\n","b1 0 b i=1m*v(a) m=2","v(b)","op"),
    ("S","v1 a 0 2\nv2 c 0 3\n.model sw sw vt=1 vh=0.2 ron=100 roff=1meg\nCARD\nr9 b 0 1k\n","s1 a b c 0 sw","v(b)","op"),
    ("D","v1 a 0 2\nr1 a b 1k\n.model dm d is=1e-14 n=1.2 rs=2\nCARD\n","d1 b 0 dm area=2 m=3 temp=60","v(b)","op"),
    ("Q","v1 a 0 3\nr1 a b 1k\nv2 c 0 0.65\n.model qm npn is=1e-15 bf=80 rb=10\nCARD\n","q1 b c 0 qm area=1 m=2 temp=60","v(b)","op"),
    ("J","v1 a 0 3\nr1 a b 1k\n.model jm njf vto=-2 beta=1e-4\nCARD\n","j1 b 0 0 jm area=2 m=3","v(b)","op"),
    ("M","v1 a 0 3\nr1 a b 10k\nv2 c 0 1.5\n.model nm nmos level=1 vto=0.7 kp=1e-4 lambda=0.01\nCARD\n","m1 b c 0 0 nm w=10u l=2u m=2 ad=1p","v(b)","op"),
    ("M14","v1 a 0 1.8\nr1 a b 10k\nv2 c 0 1\n.model nm nmos level=14 version=4.8.2\nCARD\n","m1 b c 0 0 nm w=2u l=0.2u nf=2 m=2","v(b)","op"),
    ("Qsub","v1 a 0 3\nr1 a b 1k\nv2 c 0 0.65\n.model qm npn is=1e-15 bf=80\nCARD\n","q1 b c 0 0 qm 2 temp=60","v(b)","op"),
    ("Z","v1 a 0 3\nr1 a b 1k\n.model zm nmf level=1 vto=-2 beta=1e-4 alpha=2\nCARD\n","z1 b 0 0 zm area=2 m=3","v(b)","op"),
    ("W","v1 a 0 2\nr1 a c 1k\nv2 c 0 0\n.model cw csw it=1m ih=0.1m ron=100 roff=1meg\nCARD\nr9 b 0 1k\n","w1 a b v2 cw","v(b)","op"),
    ("O","v1 a 0 pulse(0 1 1n 1n 1n 20n 100n)\nr1 a p 50\n.model lm ltra r=10 l=250n c=100p len=0.6\nCARD\nr9 b 0 100\n","o1 p 0 b 0 lm","v(b)","tran 0.1n 13n"),
    ("U","v1 a 0 pulse(0 1 1n 1n 1n 20n 100n)\n.model um urc rperl=1k cperl=1p k=2 fmax=1g\nCARD\nr9 b 0 10k\n","u1 a b 0 um l=2 n=4","v(b)","tran 0.1n 13n"),
    ("global","v1 a 0 2\nCARD\nr1 a vd 1k\nx1 b s\n.subckt s q\nr1 vd q 1k\n.ends\nr9 b 0 1k\n",".global vd","v(b)","op"),
    ("nodeset","v1 a 0 5\nr1 a b 1k\nr2 a c 1k\n.model qm npn is=1e-15 bf=80\nq1 b c 0 qm\nq2 c b 0 qm\nCARD\n",".nodeset v(b)=0.1 v(c)=0.8","v(b)","op"),
    ("lmodel","v1 a 0 2\nCARD\nr1 a b rm\nr9 b 0 1k\n",".model rm r (r=2k tc1=1m)","v(b)","op"),
    ("X","v1 a 0 2\n.subckt div p q rt=1k rb=1k\nr1 p q {rt}\nr2 q 0 {rb}\n.ends\nCARD\nr9 b 0 1meg\n","x1 a b div rt=3k rb=2k m=2","v(b)","op"),
    ("param","CARD\nv1 b 0 {x+y}\nr9 b 0 1k\n",".param x=2 y='x*3'","v(b)","op"),
    ("func","CARD\nv1 b 0 {f(2,3)}\nr9 b 0 1k\n",".func f(a,b) {a*b+1}","v(b)","op"),
    ("model","v1 a 0 2\nr1 a b 1k\nCARD\nd1 b 0 dm\n",".model dm d(is=1e-14 n=1.2 rs=2)","v(b)","op"),
    ("temp","v1 a 0 2\nr1 a b 1k tc1=1m\nr2 b 0 1k\nCARD\n",".temp 77","v(b)","op"),
    ("option","v1 a 0 2\nr1 a b 1k tc1=1m\nr2 b 0 1k\nCARD\n",".option temp=77 tnom=20","v(b)","op"),
    ("subckt","v1 a 0 2\nCARD\nr1 p q {rt}\nr2 q 0 1k\n.ends\nx1 a b div\nr9 b 0 1meg\n",".subckt div p q params: rt=3k","v(b)","op"),
    ("ic","r1 b 0 1k\nc1 b 0 1n\nCARD\n",".ic v(b)=2","v(b)","tran 10n 0.5u uic"),
    ("K","v1 a 0 sin(0 1 1meg)\nr1 a p 50\nl1 p 0 10u\nl2 b 0 40u\nr9 b 0 1k\nCARD\n","k1 l1 l2 0.8","v(b)","tran 5n 1.3u"),
    ("T","v1 a 0 pulse(0 1 1n 1n 1n 20n 100n)\nr1 a p 50\nCARD\nr9 b 0 100\n","t1 p 0 b 0 z0=75 td=3n","v(b)","tran 0.1n 13n"),
]


def forms(c):
    """The spellings of card `c`, each with its name."""
    yield "as it is",c
    w=c.split(" "); eq=[i for i,x in enumerate(w) if "=" in x and not x.startswith(".")]
    yield "upper case",c.upper(); yield "blanks round =",re.sub(r"(?<![=<>!])=(?!=)"," = ",c); yield "= then blank",re.sub(r"(?<![=<>!])=(?!=)","= ",c)
    yield "carried on",(" ".join(w[:-1])+"\n+ "+w[-1]) if len(w)>1 else c; yield "comma at the end",c+","; yield "a number behind",c+" 7"; yield "a word behind",c+" zq"; yield "a pair behind",c+" zq=7"; yield "comment ;",c+" ; 7"; yield "comment $",c+" $ 7"; yield "comment //",c+" // 7"
    if "(" in c: yield "no brackets",re.sub(r"[()]"," ",c); yield "commas inside",re.sub(r"\(([^()]*)\)",lambda m:"("+",".join(m[1].split())+")",c); yield "blank before (",c.replace("("," ("); yield "blanks inside",re.sub(r"\(([^()]*)\)",r"( \1 )",c); yield "last left out",re.sub(r" [^ ()]+\)",")",c,count=1); yield "one more inside",c.replace(")"," 7)",1)
    for i in eq:
        k,v=w[i].split("=",1)
        yield f"{k} in braces"," ".join(w[:i]+[f"{k}={{{v.strip(chr(39))}}}"]+w[i+1:]); yield f"{k} in quotes"," ".join(w[:i]+[f"{k}='{v.strip(chr(39))}'"]+w[i+1:]); yield f"{k} twice",c+f" {k}=1"; yield f"{k} without a value"," ".join(w[:i]+[k]+w[i+1:]); yield f"{k} empty"," ".join(w[:i]+[k+"="]+w[i+1:]); yield f"{k} as {k}*1"," ".join(w[:i]+[f"{k}={v}*1"]+w[i+1:])
    for i in range(1,len(w)-1):
        if i in eq or i+1 in eq or i>=len(w)-3: yield f"swap {w[i]} {w[i+1]}"," ".join(w[:i]+[w[i+1],w[i]]+w[i+2:])
    for i in range(1,len(w)):
        yield f"without {w[i]}"," ".join(w[:i]+w[i+1:]); 
        if not "=" in w[i]: yield f"{w[i]} twice"," ".join(w[:i]+[w[i]]+w[i:])
    for i in range(1,len(w)-1): yield f"comma behind {w[i]}"," ".join(w[:i])+" "+w[i]+","+" ".join(w[i+1:])


def number(text, name):
    found = re.search(r"(?m)^\s*" + re.escape(name) + r"\s*=?\s+(\S+)", text)
    try:
        return float(found[1]) if found else None
    except ValueError:
        return None


def ask(program, arguments, text, name, folder, tag):
    path = os.path.join(folder, tag + ".sp")
    with open(path, "w") as file:
        file.write(text)
    try:
        run = subprocess.run([program, *arguments, path], capture_output=True, text=True, timeout=60, cwd=folder)
    except subprocess.TimeoutExpired:
        return None, ""
    said = run.stdout + run.stderr
    return number(said, name), said


def job(row, spice, ngspice, folder, tag):
    """One spelling: `kind, spelling, card, ours, theirs, whether a warning was given`; `theirs` is None without `ngspice`."""
    (kind, around, _, asked, analysis), (spelling, card) = row
    body = "t\n" + around.replace("CARD", card)
    where = analysis.split()
    if where[0] == "tran":
        end = float(re.sub("[a-z]+$", "", where[2])) * 0.98
        measure = f"meas tran zz find {asked} at={end:g}{re.sub('^[0-9.]+', '', where[2])}"
    else:
        measure = f"meas ac zz find {asked} at={'1meg' if 'meg' in analysis else '1k'}" if where[0] == "ac" else ""
    name = "zz" if measure else asked
    ours, said = ask(spice, ["threads=1"], body + f".{analysis}\n" + (f".{measure}\n" if measure else "") + ".end\n", name, folder, tag)
    if "refused" in said:
        ours = None
    theirs = None
    if ngspice:
        control = measure or f"print {asked}"
        theirs = ask(ngspice, ["-b"], body + f".control\n{analysis}\n{control}\n.endc\n.end\n", name, folder, tag + "n")[0]
    return kind, spelling, card, ours, theirs, "warning" in said


def state(ours, theirs, told):
    if ours is None or theirs is None:
        return "neither" if ours is None and theirs is None else "refused" if ours is None else "alone"
    if abs(ours - theirs) <= 1e-3 * max(abs(ours), abs(theirs), 1e-6):
        return "same"
    return "told" if told else "SILENT"


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    told = dict(word.split("=", 1) for word in sys.argv[2:])
    spice, ngspice = os.path.abspath(sys.argv[1]), told.get("ngspice")
    path = told.get("kept", os.path.join(os.path.dirname(os.path.abspath(__file__)), "spellings.tsv"))
    kept = {}
    if not ngspice:
        with open(path) as file:
            for line in file:
                if not line.startswith("#"):
                    kind, spelling, card, theirs, before = line.rstrip("\n").split("\t")[:5]
                    kept[kind, spelling, card] = (float(theirs) if theirs else None, before)
    rows = [(one, form) for one in CARDS for form in forms(one[2])]
    lines, bad, count = [], [], {}
    with tempfile.TemporaryDirectory() as folder, concurrent.futures.ThreadPoolExecutor(6) as pool:
        asked = [pool.submit(job, row, spice, ngspice, folder, f"d{tag}") for tag, row in enumerate(rows)]
        for kind, spelling, card, ours, theirs, warned in (one.result() for one in asked):
            card = card.replace("\n", "\\n")
            before = None
            if not ngspice:
                if (kind, spelling, card) not in kept:
                    raise SystemExit(f"{path} has no answer for {kind}, {spelling}: ask ngspice anew")
                theirs, before = kept[kind, spelling, card]
            now = state(ours, theirs, warned)
            count[now] = count.get(now, 0) + 1
            why = KNOWN.get((kind, spelling), "") if now == "SILENT" else ""
            lines.append("\t".join([kind, spelling, card, "" if theirs is None else repr(theirs), now, why]))
            if now == "SILENT" and not why or before == "same" and now != "same":
                bad.append(f"{kind}, {spelling}: {card!r}: {ours} here, {theirs} in ngspice, {before or 'new'} -> {now}")
    if "out" in told:
        with open(told["out"], "w") as file:
            file.write("# kind, spelling, card, ngspice 47's answer, what ours is beside it, why: spellings.py writes this file\n" + "\n".join(lines) + "\n")
    print("\n".join(bad + [f"{len(rows)} spellings of {len(CARDS)} cards: " + ", ".join(f"{count[one]} {one}" for one in sorted(count)) + f"; {len(bad)} bad"]))
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
