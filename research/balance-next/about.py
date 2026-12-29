"""Small signals about a period found by the short way: python3 -I about.py <program>. The answers of research/balance/cases.py with and without the switches, and how far apart."""
import concurrent.futures, os, re, sys
program = sys.argv[1]
sys.argv = [sys.argv[0], program, "X=1", "none"]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import growth
import cases, beside
def judged(case):
    name, kind, deck, card = case
    before, one, had, said = growth.ran(program, deck, card)
    after, two, has, short = growth.ran(program, deck, card, ["HB_GROW=1", "HB_ONCE=1", "HB_KNOWN=1"])
    return name, before, after, had, has, one == two, beside.apart(one, two) if had and has and one != two else 0, re.findall(r"GROWN (\w+) samples (\d+)", short)
with concurrent.futures.ThreadPoolExecutor(3) as pool:
    for name, before, after, had, has, same, off, grown in pool.map(judged, cases.every()):
        print(f"{name:34}{before / 1e6:10.1f}{after / 1e6:10.1f}{after / before:7.3f}  {'same bytes' if same else f'{off:.1e} apart'} {'' if had == has else 'LOST'} {grown}", flush=True)
