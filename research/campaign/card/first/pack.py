#!/usr/bin/env python3
"""What the first card run needs and cannot make itself, small enough for the repository.

    python3 pack.py make            in research/testbed, on a runner: runs the testbed, writes pack/*.xz and pack/expected.json
    python3 pack.py model <folder of ../kernel/build.sh>
    python3 pack.py open <folder>   unpacks them there; needs numpy

The matrices of a window go in as single precision and come out as double: the system on the card is then that rounded one,
and every program judges its answer against the file it reads. The testbed's own answer to the unrounded system stays in the
file for comparison. A layout's wires are the same at every step: those rows go in once.
"""
import json, lzma, os, re, struct, subprocess, sys
import numpy as np
here = os.path.dirname(os.path.abspath(__file__)); folder = os.path.join(here, "pack")
LAYOUT = "ideas=r5w-W,cg-couple,ce-publish width=12 strict=1 stop=1e-3 by=pencil segment=2 near=0.05 thin=3e-2 single=1 patch=0.3".split()
LOGIC = "ideas=r5w-W,cg-couple,ce-publish width=32 strict=1 stop=1e-3 by=block".split()


def squeeze(name, raw):
    data = lzma.compress(raw, preset=9 | lzma.PRESET_EXTREME)
    if len(data) > 4.9e6: raise SystemExit(f"{name}: {len(data)} bytes packed, over what the repository takes in one file")
    open(os.path.join(folder, name + ".xz"), "wb").write(data); print(f"{name}: {len(raw)} -> {len(data)}", flush=True)


def shuffled(a): return np.frombuffer(np.ascontiguousarray(a).tobytes(), np.uint8).reshape(-1, a.itemsize).T.tobytes()       # equal bytes together
def unshuffled(raw, kind): size = np.dtype(kind).itemsize; return np.frombuffer(np.frombuffer(raw, np.uint8).reshape(size, -1).T.tobytes(), kind)


def window(path):
    raw = open(path, "rb").read(); n, w, e, used = struct.unpack_from("<4i", raw); at = 24; small = raw[:at + 4 * (n + 1 + 2 * e) + 24 * w]; at = len(small)
    m = np.frombuffer(raw, np.float64, 2 * e * w, at).astype(np.float32).reshape(-1, w); at += 16 * e * w; rest = np.frombuffer(raw, np.float64, 3 * n * w, at)
    if at + rest.nbytes != len(raw): raise SystemExit(f"{path}: not a snapshot")
    still = (m == m[:, :1]).all(axis=1)
    parts = [small, np.packbits(still).tobytes(), shuffled(m[still, 0]), shuffled(m[~still].T), shuffled(rest[:2 * n * w]), shuffled(rest[2 * n * w:].astype(np.float32))]
    return struct.pack("<6q", *map(len, parts)) + b"".join(parts)


def unwindow(raw):
    sizes = struct.unpack_from("<6q", raw); at = 48; parts = []
    for size in sizes: parts.append(raw[at:at + size]); at += size
    n, w, e, _ = struct.unpack_from("<4i", parts[0]); still = np.unpackbits(np.frombuffer(parts[1], np.uint8))[:2 * e].astype(bool); m = np.empty((2 * e, w), np.float32)
    m[still] = unshuffled(parts[2], np.float32)[:, None]; m[~still] = unshuffled(parts[3], np.float32).reshape(w, -1).T
    return parts[0] + m.astype(np.float64).tobytes() + unshuffled(parts[4], np.float64).tobytes() + unshuffled(parts[5], np.float32).astype(np.float64).tobytes()


def testbed(case, options, out):
    sys.path.insert(0, os.getcwd()); import testbed as T
    done = subprocess.run([T.PROGRAM, "tran", case, f"data={T.DATA}"] + options, capture_output=True, text=True)
    if done.returncode: raise SystemExit(f"{case}: {done.stderr[-400:]}")
    d = json.loads(done.stdout); return {"steps": d["counts"]["steps"], "rejected": d["counts"]["rejected"], "rounds": d["counts"]["rounds"], "applications": int(d["notes"]["applications"])}


def make(which):
    os.makedirs(folder, exist_ok=True); work = "/tmp/pack"; os.makedirs(work, exist_ok=True); path = os.path.join(folder, "expected.json"); expected = {}
    for case in which:
        if case == "logic_10k":
            expected[case] = testbed(case, LOGIC + [f"snapshot={work}/logic", "at=10", f"problem={work}/logic.problem", f"waveform={work}/logic.wave"], work)
            squeeze("logic_10k.window", window(f"{work}/logic")); squeeze("logic_10k.problem", open(f"{work}/logic.problem", "rb").read())
            raw = open(f"{work}/logic.wave", "rb").read(); squeeze("logic_10k.wave", raw[:16] + shuffled(np.frombuffer(raw, np.float64, offset=16)))
        else:
            expected[case] = testbed(case, LAYOUT + [f"snapshot={work}/{case}", "at=100"], work)
            packed = window(f"{work}/{case}"); squeeze(case + ".window", packed); raw = open(f"{work}/{case}.held", "rb").read(); squeeze(case + ".window.held", raw)
            # What this source finds on a processor, on the very numbers a card will get.
            open(f"{work}/{case}.window", "wb").write(unwindow(packed)); open(f"{work}/{case}.window.held", "wb").write(raw)
            subprocess.run(["g++", "-O2", "-std=c++17", "-x", "c++", "-o", f"{work}/layout", os.path.join(here, "layout.cu")], check=True); text = subprocess.run([f"{work}/layout", f"{work}/{case}.window"], capture_output=True, text=True); print(text.stdout, text.stderr, flush=True)
            expected[case]["processor"] = {k: int(v) for k, v in re.findall(r"SOLVE patches (\d): (\d+) applications", text.stdout)}
        json.dump(expected, open(os.path.join(folder, f"expected-{case}.json"), "w"), indent=1); expected = {}


def model(built):
    """The transistor for a card, from ../kernel/build.sh's folder: its PTX, and points with the processor's answer."""
    os.makedirs(folder, exist_ok=True); squeeze("bsim4.ptx", open(os.path.join(built, "bsim4.ptx"), "rb").read())
    subprocess.run([sys.executable, os.path.join(here, "anchor.py"), "want", built, "/tmp/want.npz"], check=True); squeeze("bsim4.want.npz", open("/tmp/want.npz", "rb").read())


def unpack(out):
    os.makedirs(out, exist_ok=True)
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".xz"): continue
        raw = lzma.decompress(open(os.path.join(folder, name), "rb").read()); name = name[:-3]
        if name.endswith(".window"): raw = unwindow(raw)
        elif name.endswith(".wave"): raw = raw[:16] + unshuffled(raw[16:], np.float64).tobytes()
        open(os.path.join(out, name), "wb").write(raw); print(name, len(raw))


if __name__ == "__main__": {"make": lambda: make(sys.argv[2:]), "model": lambda: model(sys.argv[2]), "open": lambda: unpack(sys.argv[2])}[sys.argv[1]]()
