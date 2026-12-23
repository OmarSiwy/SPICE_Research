"""Sums and ratios over the decks of a log of pairs.py: python3 sums.py <log> [sides a deck]"""
import re,sys
rows=[l for l in open(sys.argv[1]) if l.startswith("  testbed")]
n=int(sys.argv[2]) if len(sys.argv)>2 else 2
for what in ("linear least","linear .*?median","loop least","loop least.*?median"):
    v=[float(re.search(what+r"\s+([\d.]+)",l).group(1)) for l in rows]
    s=[sum(v[k::n]) for k in range(n)]
    print(f"{what:22s}",[round(x) for x in s],[round(x/s[0],3) for x in s],"worst",[round(max(v[i+k]/v[i] for i in range(0,len(v),n)),2) for k in range(n)])
