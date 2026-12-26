# A stranger's round over the reader

Four judges, by one who had not read the reader. Each holds two programs against each other byte by byte, exit code, words and files; a refusal's words and the line it names are the answer. The oracle is the older program.

```sh
export OURS=<circuit-spice> BEFORE=<circuit-spice> NETLISTS=<conformance suite>/tests/netlist
busy.sh python3 edges.py          # 1,058 netlists by hand at a reader's edges, half of them wrong on purpose: 10 s
busy.sh python3 mutate.py 12      # 25,848 broken netlists: 10 minutes; `mutate.py 3 run` runs what is taken, too
busy.sh python3 cross.py          # 24 analyses with 45 settings and 10 cards beside them: a minute
busy.sh python3 analyses.py 3000  # drawn circuits under every analysis: a minute
```

26 December 2026, main 2d149d05 against the cleanup of the reader and of ten analyses' settings (34d8aced): 0 different in all four. Seen red: `edges.py` and `mutate.py` against main of that morning, 4a8c04c9, at the two sentences that had changed; `cross.py` where one
setting was taken from one analysis, 66 and 24 places, of which `analyses.py` found 1 and 2 in 600, so the crossing is the sharper of the two. `edges.py show` prints each netlist with what BEFORE says of it, for the eye; of 307 that ngspice 47 answers too one has other volts, and it is told.
