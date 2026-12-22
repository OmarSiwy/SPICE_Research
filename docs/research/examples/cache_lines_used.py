"""Shows: how much of what a loop fetches it uses, for the layouts of a device's staged outputs. The counter
walks a loop's reads, marks bytes used in each 64-byte line, and reports lines fetched and the share used.
This is the measurement the owner's cache question needs (plan step 6), on layouts instead of code.
Topic: ../11-cpu-architecture.md
Source: r5/audit-loops working set and r5/runtime section 3 (17,750 lines for 142 outputs of 1,000 instances)
Run: python3 cache_lines_used.py
"""
LINE, WORD = 64, 8


def lines(addresses):
    """Lines touched and the share of their bytes read, for 8-byte reads at `addresses`."""
    used = {}
    for at in addresses:
        used.setdefault(at // LINE, set()).add(at % LINE)
    return len(used), sum(len(s) for s in used.values()) * WORD / (len(used) * LINE)


def assembly(instances, outputs, wanted, address):
    """What the pull reads: `wanted` of `outputs` values of every instance."""
    picked = [k * outputs // wanted for k in range(wanted)]
    return lines(address(i, k) * WORD for i in range(instances) for k in picked)


count = 1000
layouts = {
    "column an output (SoA)": lambda outputs: lambda i, k: k * count + i,
    "record an instance (AoS)": lambda outputs: lambda i, k: i * outputs + k,
    "tiles of 8 instances": lambda outputs: lambda i, k: (i // 8 * outputs + k) * 8 + i % 8,
}
result = {}
for outputs, wanted in ((142, 142), (142, 24), (24, 24)):
    for name, layout in layouts.items():
        n, share = result[outputs, wanted, name] = assembly(count, outputs, wanted, layout(outputs))
        print(f"{outputs:3d} staged, {wanted:3d} pulled, {name:25s} {n:6d} lines, {100 * share:3.0f}% of bytes used")

assert result[142, 142, "column an output (SoA)"][0] == 142 * 1000 // 8  # the runtime report's 17,750
assert result[142, 24, "record an instance (AoS)"][1] < 0.25  # sparse picks from a wide record
assert min(result[24, 24, name][1] for name in layouts) > 0.99  # 24 columns: nothing fetched is wasted
one = lines((k * count + i) * WORD for k in range(24) for i in range(2))  # a wave of two instances, columns
two = lines((k * 8 + i) * WORD for k in range(24) for i in range(2))
print(f"a call of 2 instances in columns: {one[0]} lines, {100 * one[1]:.0f}% used, restarted each call; the pass mark is 75%")
assert one[1] < 0.75 and two[1] == one[1]
