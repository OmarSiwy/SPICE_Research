# Coverage: which circuits a user can bring, and which stand for them here

`axes.toml` names the categories and the pairs of them that send the core down another path, each with the place in
`src/plan` or `src/run` that decides it. `circuits.tsv` has one line a circuit: what we had (`have`), what a user would
bring (`user`), what was made to fill a cell (`built`). `python3 -I cells.py` prints every cell nobody fills;
`cells.py have` says where we stood on 23 December 2026: 63 of 101 cells empty.

**The holdout.** Nine of the 28 user circuits, those whose names hash lowest (sha256), drawn before any circuit was
made. They are run once for the first table and then not looked at while anybody tunes. Each cell only they would fill
has an open sibling.

**A circuit stays in** whatever comes out of it: refused, failed, slower than ngspice. Those are the point.

**Where the files are.** What may be stored is here; the rest is built or fetched by script into
`/home/omare/Documents/Projects/Ongoing/spice-work/coverage/`, and nothing is run from inside a download.
