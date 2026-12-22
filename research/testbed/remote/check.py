"""Data made on another machine against what the repository records (cases.json, matrices.json): the same bytes, or, where
another processor rounds otherwise, the same counts. Exits 1 when a count differs.

    python3 remote/check.py            compare
    python3 remote/check.py record     write matrices.json from the data here
"""
import hashlib
import json
import os
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import cases  # noqa: E402

MATRICES = os.path.join(HERE, "matrices.json")
# Written along a cold start on which ngspice disagrees with itself (`spread` in cases.json: 26 to 157 iterations), so a
# last digit of the transistor decides how many matrices there are. Its size must agree; its values are that machine's own.
OWN_PATH = {"mesh_1k_shuffled"}


def matrices():
    out = {}
    folder = os.path.join(cases.DATA, "matrices")
    for file in sorted(os.listdir(folder)):
        name = file.removesuffix(".matrices")
        done = subprocess.run([os.path.join(cases.DATA, "build", "testbed"), "matrix", name], capture_output=True, text=True, check=True)
        result = json.loads(done.stdout)
        out[name] = {"hash": hashlib.sha256(open(os.path.join(folder, file), "rb").read()).hexdigest()[:16], **result["size"],
                     "klu_pairs": result["reference"]["counts"]["factor_pairs"]}
    return out


def main():
    if sys.argv[1:] == ["record"]:
        json.dump(matrices(), open(MATRICES, "w"), indent=1)
        return 0
    recorded = json.loads(subprocess.run(["git", "-C", HERE, "show", "HEAD:./cases.json"], capture_output=True, text=True, check=True).stdout)
    made, same, rounded, wrong = json.load(open(cases.RECORD)), 0, [], []
    for name, entry in recorded.items():
        new = made[name]
        for suffix, digest in entry["files"].items():
            if new["files"][suffix] == digest:
                same += 1
            else:
                rounded.append(name + suffix)
        wrong += [f"{name} {k}: {new.get(k)} here, {entry[k]} recorded" for k in ("tran", "op", "dc") if k in entry and new.get(k) != entry[k]]
    print(f"cases: {same} files as recorded; other bytes, judged by their counts: {' '.join(rounded) or 'none'}")
    here = matrices()
    for name, want in json.load(open(MATRICES)).items():
        have = here.get(name)
        if have is None:
            print(f"matrices: {name} is not here")
        elif have == want:
            print(f"matrices: {name} as recorded")
        elif {k: v for k, v in have.items() if k != "hash"} == {k: v for k, v in want.items() if k != "hash"}:
            print(f"matrices: {name} differs in rounding, its counts agree")
        elif name in OWN_PATH and all(have[k] == want[k] for k in ("unknowns", "entries")):
            print(f"matrices: {name} TOOK ANOTHER PATH: {have['matrices']} matrices and {have['klu_pairs']} pairs here, {want['matrices']} and {want['klu_pairs']} at home; "
                  "compare an idea with KLU on one machine only")
        else:
            wrong.append(f"{name}: {have} here, {want} recorded")
    print("\n".join(["COUNTS DIFFER:"] + wrong) if wrong else "every count as recorded, but for what took another path")
    subprocess.run(["git", "-C", HERE, "checkout", "-q", "--", "cases.json"], check=True)   # the record stays the repository's
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
