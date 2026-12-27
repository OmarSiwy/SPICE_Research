"""The README's tables out of results.tsv (run.py's) and causes.tsv (by hand: deck, program, cause, one line): table.py [results.tsv]
By kind of analysis and program, the causes of what is not right, and each deck where circuit-spice is off or without an answer. Stops where a cause is of a deck that is right."""
import collections, os, sys

HERE, OURS = os.path.dirname(os.path.abspath(__file__)), "espice"
SEEN = {"right": "right", "right by ngspice": "right", "close": "close", "off": "off", "off ngspice": "off", "stops": "no answer", "timeout": "no answer", "no": "not written"}  # the rest cannot be compared
CLASSES = ["right", "close", "off", "no answer", "not comparable"]
KINDS = {**dict.fromkeys("hb hbac hbnoise hbxf hblin pss pac pnoise pxf qpss phasenoise envelope op+hb".split(), "periodic"), **dict.fromkeys("four fft disto".split(), "Fourier, distortion"),
         **dict.fromkeys("tf dcxf xf sens tf+sens stb lstb pz op+pz ac+pz".split(), "transfer, poles, loop, sensitivity"), **dict.fromkeys("mc dcmatch acmatch tran_noise matex analysis".split(), "statistics, noise in time"),
         **{k: k for k in "op dc ac tran noise sp".split()}}  # the rest: several in one deck

rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1] if len(sys.argv) > 1 else HERE + "/results.tsv", encoding="utf-8")][1:]
causes = {(d, p): (cause, why) for d, p, cause, why in (l.rstrip("\n").split("\t") for l in open(HERE + "/causes.tsv", encoding="utf-8") if not l.startswith("deck\t"))}
programs = list(dict.fromkeys(r[2] for r in rows))
by, why, decks = collections.Counter(), collections.Counter(), collections.defaultdict(dict)
for deck, kind, program, verdict, said, _ in rows:
    seen = SEEN.get(verdict, "not comparable")
    for k in (KINDS.get(kind, "several"), "all"): by[k, program, seen] += 1
    decks[deck][program] = seen, said
    if seen in ("close", "off", "no answer"): why[causes.get((deck, program), ("not looked at",))[0], program, seen] += 1
wrong = [k for k in causes if decks.get(k[0], {}).get(k[1], ("right",))[0] not in ("close", "off", "no answer")]
if wrong: sys.exit(f"causes.tsv: right, or not there: {wrong}")

print("Each cell: " + " / ".join(CLASSES) + "\n\n| | " + " | ".join(programs) + " |\n|---|" + "---|" * len(programs))
for k in [*dict.fromkeys(KINDS.values()), "several", "all"]:
    print(f"| {k} | " + " | ".join(" / ".join(str(by[k, p, c]) for c in CLASSES) for p in programs) + " |")
print("\nEach cell: close / off / no answer\n\n| | " + " | ".join(programs) + " |\n|---|" + "---|" * len(programs))
for c in dict.fromkeys(c for c, _, _ in sorted(why)):
    print(f"| {c} | " + " | ".join(" / ".join(str(why[c, p, s]) for s in ("close", "off", "no answer")) for p in programs) + " |")
listed = []
for deck, seen in decks.items():
    if seen[OURS][0] in ("off", "close", "no answer"):
        others = [f"{p} {seen[p][0]}" for p in programs if p != OURS and seen[p][0] != "not written"]
        cause = ": ".join(causes.get((deck, OURS), ("not looked at", seen[OURS][1])))
        listed.append((any(o.split(" ", 1)[1] in ("off", "close", "no answer") for o in others), "Silent" not in cause, ["off", "close", "no answer"].index(seen[OURS][0]), deck, f"| `{deck}` | {seen[OURS][0]} | {', '.join(others) or 'none has it'} | {cause} |"))
for shared, title in ((False, "Ours alone, the silent ones first"), (True, "Not ours alone")):
    print(f"\n{title}\n\n| deck | {OURS} | the others | cause |\n|---|---|---|---|")
    print("\n".join(l[-1] for l in sorted(listed) if l[0] == shared))
all_four = sum(all(s[0] == "right" for s in d.values()) for d in decks.values())
print(f"\n{len(decks)} decks; right in all four {all_four}, in at least two {sum(sum(s[0] == 'right' for s in d.values()) > 1 for d in decks.values())}")
