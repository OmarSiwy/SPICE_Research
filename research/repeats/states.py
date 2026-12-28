"""states.py [cardless] <repeats.bin>...   how much of a run's evaluations and rows is the same numbers again.

The states that `dump.patch` writes in (each call of `linearize`: the iterate, and which transistors the replay's budget wakes); for each
run, over all its calls: the evaluations, those left if every transistor of one card (and one set of its own fields) in one state were
evaluated once, and the rows left if every node that sees the same transistors in the same states were assembled once. A state is the drain's, gate's and
bulk's volts over the source, equal to the bit or in one box of an edge of 1 uV to 10 mV; a box parts some neighbours, so the counts are a little high.
`moved`: how far a transistor had gone from the point of its last evaluation when it woke, the median and the tenth part: how wide a budget is.
`cardless` counts equal states of transistors whose cards differ as one: what the volts alone would allow."""
import sys
import numpy as np

EDGES = (0, 1e-6, 1e-5, 1e-4, 1e-3, 1e-2)
A, B = np.uint64(0x9E3779B97F4A7C15), np.uint64(0xbf58476d1ce4e5b9)

def mix(x):
    x = (x ^ (x >> np.uint64(30))) * B
    return x ^ (x >> np.uint64(27))

def keys(volts, edge, card):
    h = card
    for v in volts:
        q = (v + 0.0).view(np.uint64) if edge == 0 else np.floor(v / edge + 0.5).astype(np.int64).view(np.uint64)
        h = mix(h * A + q + np.uint64(1))
    return h

def main(path):
    raw = np.memmap(path, np.uint8, "r")
    at = 0
    def take(dtype, count):
        nonlocal at
        size = np.dtype(dtype).itemsize * count
        out = raw[at:at + size].view(dtype) if at % np.dtype(dtype).itemsize == 0 else np.frombuffer(raw[at:at + size].tobytes(), dtype)
        at += size
        return out
    runs = []
    while at + 16 <= len(raw):
        head = take(np.uint64, 2)
        if head[0] == 1:
            entries, (batches, blocks, awake_size, count) = int(head[1]), map(int, take(np.uint64, 4))
            tape, card, lens = [[], [], [], []], [], []
            for _ in range(batches):
                first, n, h, fields = map(int, take(np.uint64, 4))
                for k in range(4): tape[k].append(take(np.uint32, n).astype(np.int64))
                own = np.full(n, 0 if 'cardless' in sys.argv else h, np.uint64)
                for _ in range(fields): own = mix(own * A + take(np.float64, n).view(np.uint64))
                card.append(own); lens.append(n)
            tape = [np.concatenate(t) for t in tape]; card = np.concatenate(card)
            # Which bit of the masks each element has: blocks of 256 a batch.
            place = np.concatenate([256 * b + np.arange(n) for b, n in zip(np.cumsum([0] + [-(-n // 256) for n in lens[:-1]]), lens)])
            now = dict(entries=entries, tape=tape, card=card, place=place, calls=0, woke=0, all=np.zeros(len(EDGES)), left=np.zeros(len(EDGES)), rows=0, rows_left=np.zeros(len(EDGES)), at=None, moved=[], size=blocks * awake_size, cards=len(np.unique(card)))
            runs.append(now)
            continue
        assert head[0] == 2, "not a record"
        x = take(np.float64, now["entries"]); bits = np.unpackbits(take(np.uint8, now["size"]), bitorder="little")[now["place"]].astype(bool)
        t = now["tape"]; volts = np.stack([x[t[k]] - x[t[3]] for k in range(3)])
        now["calls"] += 1; now["woke"] += int(bits.sum())
        if now["at"] is None: now["at"] = np.full_like(volts, np.nan)
        gone = np.abs(volts[:, bits] - now["at"][:, bits]).max(axis=0); gone = gone[np.isfinite(gone)]
        if len(gone) and now["calls"] % 8 == 0: now["moved"].append(gone)
        now["at"][:, bits] = volts[:, bits]
        for e, edge in enumerate(EDGES):
            h = keys(volts, edge, now["card"])
            now["all"][e] += len(np.unique(h)); now["left"][e] += len(np.unique(h[bits]))
            if now["calls"] % 8 == 0:
                seen = np.zeros(now["entries"] + 1, np.uint64)
                for k in range(4): np.add.at(seen, np.minimum(t[k], now["entries"]), mix(h + np.uint64(k + 1)))
                seen = seen[np.unique(np.concatenate(t))]
                now["rows_left"][e] += len(np.unique(seen)); now["rows"] += len(seen) if e == 0 else 0
    for run in runs:
        n = len(run["card"])
        if run["calls"] < 20: continue
        moved = np.concatenate(run["moved"]) if run["moved"] else np.zeros(1)
        name = path.split("/")[-2]
        ratio = lambda total, left: " ".join(f"{total / max(1, l):8.2f}" for l in left)
        print(f"{name:18} {n:7} {run['cards']:6} {run['calls']:6} {run['woke']:10} {run['woke'] / n / run['calls']:6.1%}  awake {ratio(run['woke'], run['left'])}")
        print(f"{'':18} {'':7} {'':6} {'':6} {'moved ' + format(np.median(moved) * 1e3, '.3g') + ' mV, ' + format(np.quantile(moved, .1) * 1e3, '.3g'):>17}   all   {ratio(n * run['calls'], run['all'])}")
        print(f"{'':18} {'':7} {'':6} {'':6} {'':17}   rows  {ratio(run['rows'], run['rows_left'])}", flush=True)

np.seterr(over="ignore", invalid="ignore")
print(f"{'run':18} {'devices':>7} {'cards':>6} {'calls':>6} {'evaluated':>10} {'awake':>6}  fewer " + " ".join(f"{('bits' if e == 0 else format(e, 'g') + ' V'):>8}" for e in EDGES))
for path in sys.argv[1:]:
    if path != 'cardless': main(path)
