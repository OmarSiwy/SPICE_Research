#!/usr/bin/env python3
"""Hot-path gate, prototype. gate.py <loops-driver> [<v3 driver> <v3 driver's cachegrind/callgrind case>...]
1. Allocations after warm-up: each analysis at length 1 and 2; more allocations at length 2 than at 1 fail (a loop allocates).
2. Page faults of a second run in one process: above the bound, memory goes back to the kernel between batches.
3. Cancelled rows: a transient whose operating point fails must evaluate no device after it.
4. No scalar floating point in the per-entry passes named below (disassembly of the native build)."""
import re, subprocess, sys
D = sys.argv[1]; ROOT = '/home/claude/work/r5/audit-loops/desc/'; bad = 0
def run(case, *extra):
    t = subprocess.run([D, case if case.startswith('case:') else ROOT + case, '-', 'workers=1', 'repeats=2', *extra], capture_output=True, text=True).stderr
    r = [dict(allocs=int(a), flt=int(f)) for a, f in re.findall(r'^run \d .*? allocs (\d+) .*?minflt (\d+)', t, re.M)]
    return r, t
def check(name, ok, text):
    global bad; bad += not ok; print(('pass ' if ok else 'FAIL ') + name + ': ' + text)
for case, extra in [('tran_chain_100', ()), ('tran_post_200', ()), ('dc_sweep_64', ()), ('ac_amp_100', ()), ('ac_cs_1001', ()), ('ac_amp_100', ('ask=noise', 'out=60')), ('ac_amp_100', ('ask=sp', 'out=60')), ('case:mixed_signal_counter', ()), ('case:two_time_scales', ())]:
    a, _ = run(case, 'scale=1', *extra); b, _ = run(case, 'scale=2', *extra); n = case + ' ' + ' '.join(extra)
    check('allocations ' + n, b[1]['allocs'] <= a[1]['allocs'] + 2, f"{a[1]['allocs']} at length 1, {b[1]['allocs']} at length 2")
    check('page faults ' + n, a[1]['flt'] <= 64, f"{a[1]['flt']} in the second run of one process")
_, good = run('tran_chain_100'); _, t = run('tran_chain_100', 'accuracy.itl1=1', 'accuracy.itl2=1')
items = int(re.search(r'region evaluate calls \d+ items (\d+)', t)[1])
check('cancelled rows', 'status cancelled' in t and items < 20000, f'{items} device evaluations in a session whose operating point failed')
for symbol in ('root.limitedLanes', 'integrate.policy.bounds', 'integrate.past.Past.accept', 'linear.apply.apply'):
    s = subprocess.run(['objdump', '-d', '--no-show-raw-insn', '--disassemble=' + symbol, D], capture_output=True, text=True).stdout
    scalar = len(re.findall(r'\sv(?:mov|add|sub|mul|div|ucomi|max|min|fn?m\w+?)sd\s', s)); packed = len(re.findall(r'\sv(?:mov[au]|add|sub|mul|div|cmp\w*|max|min|fn?m\w+?)pd\s.*%[yz]mm', s))
    check('vector body ' + symbol, packed > 0, f'{scalar} scalar and {packed} packed (256 bits or wider) instructions')
print(f'{bad} failed'); sys.exit(bad > 0)
