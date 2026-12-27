#!/usr/bin/env python3
"""The circuits of the coverage set on two programs or more: which answers move a byte against the first.
bytes.py <folder of decks> <circuit-spice> <circuit-spice>... [limit=150] [jobs=6] [part of a name]...     170 circuits in some twenty minutes

Their analysis stands in a control block, which circuit-spice does not run: as they are it refuses them, and a comparison that sums over all decks then calls 170 refusals
"the same". Here `tran`, `op`, `ac`, `dc`, `noise`, `tf` and `pz` of the block become cards. An answer is compared, with whether it is complete; a deck without one on either
side is named with its reason, and never counted among the same.
26 December 2026: clean-solver-1 against 9d88913e: none different. d446a498 against 4a8c04c9: 60 different, all in time, by two merges that mean to move them.
Exit 1: a compared answer is different, or one side alone has one."""
import collections, concurrent.futures, glob, hashlib, os, re, subprocess, sys, tempfile


def cards(text):
    """the deck with its control block's analyses as cards"""
    block = re.search(r"(?ims)^\s*\.control\s*$(.*?)^\s*\.endc\s*$", text)
    if not block: return text
    asked = ["." + line.strip() for line in block[1].split("\n") if re.match(r"(?i)\s*(tran|op|ac|dc|noise|tf|pz)\b", line)]
    return text[:block.start()] + "\n".join(asked) + "\n" + text[block.end():]


def run(program, deck, text, limit):
    """how it ended, and the sum of what it wrote, or why there is none"""
    folder = os.path.dirname(deck)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as room:
        text = re.sub(r"(?im)^(\s*\.(?:inc|include|lib)\s+)([\"']?)([^/\"'\s][^\"'\s]*)", lambda m: m[1] + m[2] + folder + "/" + m[3], text)
        open(room + "/deck.cir", "w").write(text)
        try: ran = subprocess.run([program, room + "/deck.cir", f"out={room}/o", "format=raw", "threads=1"], cwd=folder, capture_output=True, text=True, errors="replace", timeout=limit)
        except subprocess.TimeoutExpired: return None, f"over {limit:g} s"
        said = ran.stdout + ran.stderr
        wrote = b"".join(re.sub(rb"(?m)^Date:.*\n", b"", open(file, "rb").read()) for file in sorted(glob.glob(room + "/o*")))
        if "refused:" in said: return None, re.search(r"refused:[^\n]*", said)[0][:90]
        if not wrote: return None, "wrote nothing: " + said.strip()[-80:]
        return ("not complete" if "NOT COMPLETE" in said else "whole"), hashlib.md5(wrote).hexdigest()


def main():
    options = dict(word.split("=", 1) for word in sys.argv[1:] if re.match(r"(limit|jobs)=", word)); words = [word for word in sys.argv[1:] if not re.match(r"(limit|jobs)=", word)]
    folder = os.path.abspath(words[0]); programs = [os.path.abspath(word) for word in words[1:] if os.access(word, os.X_OK) and os.path.isfile(word)]; parts = [word for word in words[1:] if os.path.abspath(word) not in programs]
    if len(programs) < 2: sys.exit("two programs at least, each a file that runs: " + " ".join(words[1:]))
    decks = [deck for deck in sorted(glob.glob(folder + "/*.cir")) if not parts or any(part in os.path.basename(deck) for part in parts)]
    def one(deck):
        text = cards(open(deck, errors="replace").read()); return os.path.basename(deck), [run(program, deck, text, float(options.get("limit", 150))) for program in programs]
    with concurrent.futures.ThreadPoolExecutor(int(options.get("jobs", 6))) as pool: rows = list(pool.map(one, decks))
    bad = False
    for at in range(1, len(programs)):
        count = collections.Counter(); told = []
        for name, answers in rows:
            first, other = answers[0], answers[at]
            if first[0] and other[0]: verdict = "the same" if first == other else "different"
            else: verdict = "one side alone answers" if first[0] or other[0] else "no answer on either"
            count[verdict] += 1
            if verdict != "the same": told.append(f"  {verdict}: {name}: {' '.join(filter(None, first)) if not first[0] else first[0]} | {other[1] if not other[0] else other[0]}")
        print(f"{programs[at]}: compared {count['the same'] + count['different']}, different {count['different']}, one side alone {count['one side alone answers']}, without an answer {count['no answer on either']}")
        print("\n".join(sorted(told)))
        bad = bad or count["different"] + count["one side alone answers"] > 0
    sys.exit(bad)


if __name__ == "__main__": main()
