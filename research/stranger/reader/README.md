# A stranger's round over the reader

Eleven judges, by one who had not read the reader. Each holds two programs against each other byte by byte, exit code, words and files; a refusal's words and the line it names are the answer. The oracle is the older program.

```sh
export OURS=<circuit-spice> BEFORE=<circuit-spice> NETLISTS=<conformance suite>/tests/netlist
busy.sh python3 edges.py          # 1,058 netlists by hand at a reader's edges, half of them wrong on purpose: 10 s
busy.sh python3 digits.py         # 187 kinds of number in 28 places: 10 s
busy.sh python3 loops.py 3000     # loops of coils and sources, up to 100,000 of them: a minute
busy.sh python3 alone.py          # every element alone, two of it, and beside one source, under every card: no signal, no silence, no endless run
busy.sh python3 outputs.py        # 153 spellings of an output in 33 cards that may read one: half a minute; `all` names every deck
busy.sh python3 mutate.py 12      # 25,848 broken netlists: 10 minutes; `mutate.py 3 run` runs what is taken, too
busy.sh python3 heat.py 4         # the temperature node of an `N` card, 16 ways, hot and cold; wants NG with OSDI and our .va compiled in OSDI: two minutes
busy.sh python3 probes.py         # a .probe, .print and .plot beside twelve kinds of .save, 15,456 decks; wants NG=<ngspice 47>: two minutes
busy.sh python3 shunts.py 150     # rshunt, gshunt and cshunt against the same shunts written out, and ngspice 45: three minutes
busy.sh python3 cross.py          # 24 analyses with 45 settings and 10 cards beside them: a minute
busy.sh python3 analyses.py 3000  # drawn circuits under every analysis: a minute
```

26 December 2026, main 2d149d05 against the cleanup of the reader and of ten analyses' settings (34d8aced): 0 different in all four. Seen red: `edges.py` and `mutate.py` against main of that morning, 4a8c04c9, at the two sentences that had changed; `cross.py` where one
setting was taken from one analysis, 66 and 24 places, of which `analyses.py` found 1 and 2 in 600, so the crossing is the sharper of the two. `edges.py show` prints each netlist with what BEFORE says of it, for the eye; of 307 that ngspice 47 answers too one has other volts, and it is told.

The same day, 34d8aced against reader-approved (cdcb20d6): 0 different in all six. `digits.py` seen red in 130 places where a full-width or an Arabic digit counts as one, `loops.py` in 100 of 400 where a coil is named otherwise.

The same day, main 01a3f154 against one-output (ef112527): `outputs.py` finds 30 answers that became refusals (`v(b,)`, `v(b, )`, `i(v1,)` in ten cards, meant) and 1,044 other sentences; `edges.py` 12, `mutate.py 3 run` 27, `mutate.py 12` 93, all of them sentences. `.print` and `.probe` are read by nobody in that main, so their decks prove nothing there.

The same day, `heat.py`: main 9fc660f3 has 717 faults in 7,200 questions, an `N` of `hicumL2va` or of `level=72` that leaves its node out and stays cold; n-heat c557f110 none. Its first head, f47aca23, held a cold card's node to ground with a micro-ohm: a heated transistor on the same node stood at 0 K for ngspice's 9.31, which only the pair of a hot and a cold one shows.

The same day, warm-four 32babc6c against main ad266708: `probes.py` 5,416 columns that ngspice adds and main drops, 40 there; but it refuses 32 spellings of a `.probe` that ngspice runs, which `outputs.py` shows. `shunts.py` red on main in every noise analysis; there right without coupled coils, and signal 11 with them. `heat.py`: the cold ESD elements do not feel the heat on their node, 0.535 nA for 9.37.
