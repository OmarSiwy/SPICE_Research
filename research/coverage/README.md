# Coverage: which circuits a user can bring, and which stand for them here

`axes.toml` names the categories and the pairs of them that send the core down another path, each with the place in
`src/session/plan` or `src/session/run` that decides it. `circuits.tsv` has one line a circuit: what we had (`have`), what a user would
bring (`user`), what was made to fill a cell (`built`). `python3 -I cells.py` prints every cell nobody fills;
`cells.py have` says where we stood on 23 December 2026: 63 of 101 cells empty.

**The holdout.** Of the 26 user circuits we wrote or fetched first, nine: those whose names hash lowest (sha256), drawn
before any was made. Of MCNC's 37, twelve by the same rule, drawn before the core ran any. They are run once for the first
table and then not looked at while anybody tunes. Each cell only they would fill has an open sibling.
`vreg` and `gilbert_mixer` were used for the bipolars' kernels and are open from 24 December 2026 on. Two circuits with bipolars take their places,
in `unseen.py`, picked outside this collection by a helper who tunes nothing; who tunes does not read that file. `opamp_741`, one of the two, had to be looked into on the 25th and is
open since; `comparator_111` takes its place there.

**A circuit stays in** whatever comes out of it: refused, failed, slower than ngspice. Those are the point.

**Where the files are.** What may be stored is here; the rest is built or fetched by script into
`/home/omare/Documents/Projects/Ongoing/spice-work/coverage/`, and nothing is run from inside a download. `fetch.sh` brings the
downloads and holds each against `fetched.sha256`. MCNC's circuits (CircuitSim90, from Sandia's Xyce regression suite) and
IBM's power grids carry no licence that lets us pass them on, so they are not here.

**How a deck is made.** `deck.py` holds one circuit and writes it for both programs: ngspice as a user would, the core
through `../vs-ngspice/deck.zig`. What the core has no way in for is refused by name (`Unsupported`) or stood in, and the
table's last column says by what. `blocks.py` has the built circuits, `user.py` ours, `fetched.py` reads the others';
`run.py reader` holds that reader against the original file in ngspice.

**The table.** `run.py fine` runs ngspice at the tightest tolerances that reach the end, in a tenth of its longest step:
what the errors are against, not an exact answer. `pieces.py` times ngspice 47 (Sparse and KLU, one thread, two and four) and
the core (1, 2 and 4 cores) in pieces of under five minutes, each `run.py time` inside `timed.sh`; a piece that others
disturbed is thrown away, and none starts while another project works on the machine. **The first run counts, on both sides:** every
run is a process of its own, and a time is the analysis without reading the file, building the circuit included, the middle of three
such, or one where it takes over 20 s. A run is stopped after 240 s; none that ever ended took over 150. `run.py table`
writes `table.tsv`. An error is the root mean square over the run, over the node's own swing, of the worst node watched;
for an operating point it is in volts.

**The table of 24 December 2026** is the engine of becf724b against ngspice 47 (its last column names the commit of each
row). Its last line has the three numbers to watch: wrong and called `complete`, stopped where ngspice finishes, refused. `wrong` is an
answer over 0.5% off and over twice as far as ngspice's own, or a transient whose nodes swing over a tenth more or less than in the careful
run over its second half, however far ngspice's is: `ring` stood still at 1.296 V and passed, for its rms of 0.46 stood beside ngspice's 0.82, both a
matter of when it starts. Of a circuit that swings by itself the period is judged, in columns of its own, where the rms was (`run.py judge` holds the judge). Where ngspice at its usual
settings misses the careful run's swing by over a tenth as well, the word is `both wrong`: a hard deck, not a fault of ours alone. Every row of today's table is of
1acd50ab. Of the seven that start by `uic` later engines (DN5) move `lc_vco`, by 0.6%; five keep their waves, `layout_100k` was not run again. A memory
that nobody has written stands either way, and both are right: `cram` has a careful run from each state (`run.py other`), and each program is held
against the nearer. Eight circuits of the list have no row: chip2, smult20, ram2k,
mem_plus, pc_frame, grid_1m, power_grid_ibm_tran and layout_100k, and power_grid_ibm was disturbed; ngspice needs over 400 s
for most of them. References come from 47, which multiplies the base-collector current of a bipolar by its area twice:
`bandgap` is judged by the head from the next table on.
