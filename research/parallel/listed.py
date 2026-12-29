"""Decks of a Monte Carlo made of any decks, for `run-listed`: numbers of theirs, picked at random, are drawn.

    python3 listed.py <run-listed> <seeds> <deck.cir ...>

Of each deck and seed: a share of the values of its elements, the sizes of its devices, the parameters of its models and of its calls become
a number drawn alone, one times a number drawn once for the deck, or one times two of those; every fourth deck strays whole (`.mc 6 0.02`).
Decks land in WORK. Prints `run-listed`'s lines that say anything but "every run by the list, all bits the same", and the sums.
"""
import collections, os, pathlib, random, re, subprocess, sys, tempfile

PROGRAM, SEEDS, DECKS = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
WORK = pathlib.Path(os.environ.get("WORK") or tempfile.mkdtemp(prefix="listed-"))
WORK.mkdir(parents=True, exist_ok=True)
NUMBER = r"[-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?[a-z]*"
WHOLE = re.compile(r"level|version|.*mod$|type|nf|m|geo.*|.*flag|sw.*|.*sel|temp|dtemp|tnom|n", re.I)


def drawn(r, text):
    return r.choice(("{gauss(%s,0.03,3)}", "{gauss(%s,0.03,3)}", "{%s*kg}", "{%s*kg*kh}")) % text


def scattered(text, seed):
    r, out, share = random.Random(seed), [], random.Random(seed + 1).choice((0.05, 0.3, 0.8))
    quiet = False
    for line in text.split("\n"):
        low = line.lower()
        if low.startswith(".control"): quiet = True
        if low.startswith(".endc"): quiet = False
        if low.strip() in (".end", ".mc") or low.startswith(".mc") or quiet or low.startswith(".endc"):
            continue
        if low[:1] in "rcvi" and low[:1] and "'" not in line and "{" not in line:
            words = line.split()
            if len(words) > 3 and re.fullmatch(NUMBER, words[3], re.I) and r.random() < share:
                words[3] = drawn(r, words[3])
                line = " ".join(words)
        elif low[:1] in "rcbeg" and low[:1] and re.search(r"[{']|^b", line):
            line = re.sub(r"([*(+] *)(%s)(?= *[-+*/)}'])" % NUMBER, lambda m: m[0] if r.random() > share else m[1] + "gauss(%s,0.03,3)" % m[2], line, flags=re.I)
        elif low[:1] in "efgh" and low[:1] and re.fullmatch(NUMBER, line.split()[-1], re.I) and r.random() < share:
            line = " ".join(line.split()[:-1] + [drawn(r, line.split()[-1])])
        elif low[:1] in "mqdxjz+" or low.startswith(".model"):
            line = re.sub(r"\b(\w+)\s*=\s*(%s)(?=[\s)]|$)" % NUMBER, lambda m: m[0] if WHOLE.fullmatch(m[1]) or r.random() > share else m[1] + "=" + drawn(r, m[2]), line, flags=re.I)
        out.append(line)
    return "\n".join([out[0], ".param kg=gauss(1,0.03,3) kh=gauss(1,0.02,3)"] + out[1:] + [".mc 6 0.02" if seed % 4 == 3 else ".mc 6", ".end", ""])


paths = []
for deck in DECKS:
    text = open(deck, errors="replace").read()
    for seed in range(SEEDS):
        path = WORK / f"{pathlib.Path(deck).stem[:24]}_{seed}.cir"
        folder = os.path.dirname(os.path.abspath(deck))
        path.write_text(re.sub(r"(?im)^(\.(?:inc\w*|lib)\s+)([\"']?)(?!/)([^\"'\s]+\.\w+)", lambda m: m[1] + m[2] + folder + "/" + m[3], scattered(text, seed)))
        paths.append(str(path))
sums, refused, reasons = [0] * 4, 0, collections.Counter()
for at in range(0, len(paths), 40):
    p = subprocess.run([PROGRAM, "6", *paths[at:at + 40]], capture_output=True, text=True, timeout=900)
    lines = (p.stdout + p.stderr).split("\n")
    if p.returncode not in (0, 1): print("ENDS", p.returncode, lines[-12:])
    for line in lines[1:]:
        if line.startswith("  "):
            reasons[line.split(":")[0].strip() + " " + line.split(":")[1].split("<<")[0].strip()[:6]] += 1
            continue
        words = line.split()
        if len(words) != 8:
            refused += len(words) == 2
            if len(words) > 1 and (len(words) > 2 or words[1] not in ("Refused",)): print(line)
            continue
        numbers = [int(w) for w in words[1:5]]
        sums = [a + b for a, b in zip(sums, numbers)]
        if numbers[2] != numbers[0] and float(words[5]) > 0 or numbers[3]: print(line)
print(f"{len(paths)} decks, {refused} refused; runs by the list {sums[0]}, read whole {sums[1]}; by the list with the same bits {sums[2]}, cut otherwise {sums[3]}")
print("read whole for:", dict(reasons.most_common(12)))
