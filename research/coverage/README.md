# Coverage: which circuits a user can bring, and which stand for them here

`axes.toml` names the categories and the pairs of them that send the core down another path, each with the place in
`src/plan` or `src/run` that decides it. `circuits.tsv` has one line a circuit: what we had (`have`), what a user would
bring (`user`), what was made to fill a cell (`built`). `python3 -I cells.py` prints every cell nobody fills;
`cells.py have` says where we stood on 23 December 2026: 63 of 101 cells empty.

**The holdout.** Of the 26 user circuits we wrote or fetched first, nine: those whose names hash lowest (sha256), drawn
before any was made. Of MCNC's 37, twelve by the same rule, drawn before the core ran any. They are run once for the first
table and then not looked at while anybody tunes. Each cell only they would fill has an open sibling.
`vreg` and `gilbert_mixer` were used for the bipolars' kernels and are open from 24 December 2026 on. Two circuits with bipolars take their places,
in `unseen.py`, picked outside this collection by a helper who tunes nothing; who tunes does not read that file.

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
what the errors are against, not an exact answer. `run.py time`, inside `timed.sh`, times ngspice 47 (Sparse and KLU, one
thread and four) and the core (one core and four); each time is the analysis without reading the file, the least of three
or five runs, one where a run takes long. A row that others disturbed by `timed.sh`'s own rule is not kept. `run.py table`
writes `table.tsv`. An error is the root mean square over the run, over the node's own swing, of the worst node watched;
for an operating point it is in volts.

**The table of 24 December 2026** is the engine of becf724b against ngspice 47 (its last column names the commit of each
row). Its last line has the three numbers to watch: wrong and called `complete`, stopped where ngspice finishes, refused. `wrong` is an
answer over 0.5% off and over twice as far as ngspice's own, or a transient whose nodes swing over a tenth more or less than in the careful
run over its second half, however far ngspice's is: `ring` stood still at 1.296 V and passed, for its rms of 0.46 stood beside ngspice's 0.82, both a
matter of when it starts. Of a circuit that swings by itself the period is judged, in columns of its own, where the rms was (`run.py judge` holds the judge). Eight circuits of the list have no row: chip2, smult20, ram2k,
mem_plus, pc_frame, grid_1m, power_grid_ibm_tran and layout_100k, and power_grid_ibm was disturbed; ngspice needs over 400 s
for most of them. References come from 47, which multiplies the base-collector current of a bipolar by its area twice:
`bandgap` is judged by the head from the next table on.
