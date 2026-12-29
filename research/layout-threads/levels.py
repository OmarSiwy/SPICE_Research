"""levels.py <log>: an own factor's two sweeps by levels of rows that need nothing of each other. A level is shared where that is quicker by the prices below, else
worker 0's with its neighbours; a meeting before and after every shared stretch. Prices: a sweep's instructions spread over its entries and rows, at the serial rate."""
import statistics, sys
SWEEPS = 129.7e9 / 25341  # instructions of both sweeps, a direction (logs/split.txt)
RATE = 0.267e-9           # s an instruction alone (seconds.py)
MEETING = 1e-6            # s, the lead's
made = []
for line in open(sys.argv[1]):
    if line.startswith("levels "):
        w = line.split(); made.append((w[1], [tuple(map(int, x.split(":"))) for x in w[2:]]))
pairs = list(zip(made[::2], made[1::2]))
print(len(pairs), "factors; levels down, median", statistics.median(len(a[1]) for a, b in pairs), "up", statistics.median(len(b[1]) for a, b in pairs))
rows = sum(r for r, e in pairs[0][0][1]); print("rows", rows, "mean width down", round(rows / statistics.median(len(a[1]) for a, b in pairs)), "up", round(rows / statistics.median(len(b[1]) for a, b in pairs)))
for name, k in (("down", 0), ("up", 1)):
    lv = pairs[len(pairs) // 2][k][1]; total = sum(e for r, e in lv)
    wide = [(r, e) for r, e in lv if r >= 1000]
    print(name, "of the factor in the middle:", len(wide), "levels of 1,000 rows and more hold", round(100 * sum(e for r, e in wide) / total), "% of entries and", round(100 * sum(r for r, e in wide) / rows), "% of rows; under 16 rows:", sum(r < 16 for r, e in lv), "levels,", round(100 * sum(e for r, e in lv if r < 16) / total), "% of entries; the widest", max(lv))
def cost(pair, p, meeting):
    # a row weighs as two entries: its own value read and written
    whole = sum(e + 2 * r for side in pair for r, e in side[1]); unit = SWEEPS * RATE / whole; t = 0; meetings = 0
    for side in pair:
        together = False
        for r, e in side[1]:
            work = (e + 2 * r) * unit; shares = min(p, max(1, r // 16)); shared = work / shares + meeting
            if shared < work: t += shared; meetings += 1; together = True
            else:
                t += work + (meeting if together else 0); meetings += together; together = False
    return t, meetings
for meeting in (0.0, 0.3e-6, 1e-6, 2e-6):
    out = []
    for p in (1, 4, 8, 16):
        got = [cost(x, p, meeting) if p > 1 else (SWEEPS * RATE, 0) for x in pairs[::10]]; out.append(f"{p}: {statistics.mean(g[0] for g in got)*1e6:6.0f} us, {statistics.mean(g[1] for g in got):4.0f} meetings")
    print(f"a meeting {meeting*1e6:.1f} us |", " | ".join(out))
