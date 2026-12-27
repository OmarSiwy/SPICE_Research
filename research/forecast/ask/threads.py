"""threads.py [folder of the coverage table's results]: what a choice between one thread and four can save, by the seconds of vs-driver in the coverage table. Runs nothing."""
import glob, json, os, sys
folder = sys.argv[1] if len(sys.argv) > 1 else "/home/omare/Documents/Projects/Ongoing/spice-work/coverage/results-34"; rows = []
for path in sorted(glob.glob(folder + "/*.json")):
    took = {k: v["seconds"] for k, v in json.load(open(path))["core"].items() if v.get("status") == "complete" and v.get("seconds")}
    if {"1", "4"} <= took.keys():
        rows.append((os.path.basename(path)[:-5], took["1"], took["4"]))
for kind, is_it in (("transients", lambda n: n.endswith(".tran")), ("all others", lambda n: not n.endswith(".tran"))):
    for low, high in ((0, .003), (.003, .01), (.01, .03), (.03, .1), (.1, .3), (.3, 1), (1, 10), (10, float("inf"))):
        some = [r for r in rows if low <= r[1] < high and is_it(r[0])]
        if some:
            print(f"{kind}, {low} to {high} s on one: {len(some)}; four quicker by 5%: {sum(b < .95 * a for _, a, b in some)}, slower by 5%: {sum(b > 1.05 * a for _, a, b in some)}; ms together: "
                  f"one {1e3 * sum(a for _, a, _ in some):.1f}, four {1e3 * sum(b for *_, b in some):.1f}, the better of each {1e3 * sum(min(a, b) for _, a, b in some):.1f}")
print("slower by over 5% on four:", ", ".join(f"{n} {1e3 * a:.2f} to {1e3 * b:.2f} ms" for _, n, a, b in sorted((b - a, n, a, b) for n, a, b in rows if b > 1.05 * a)[::-1]))
