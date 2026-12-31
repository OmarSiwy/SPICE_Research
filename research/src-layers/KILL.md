# The folders of `src/`: what decides, written before the run (30 December 2026)

Part 1, `tools/layers.py` run on 7cb6e3db, held against 7cb6e3db itself. It is offered when all of these hold:

1. **Answers:** the four core programs and `circuit-spice`, `-Dmodels=all`, give the same bytes on the corpus (`research/frontend/corpus.py`, 0 verdicts changed) and on the ledger's decks at 1, 4, 8 and 16 threads.
2. **Counts:** every line of `research/audit/ledger.py counts` is 0.00% off.
3. **The graph:** the modules of `build/modules.zon`, their imports, their order, the suites and the drivers are the same but for paths; no line of `.zig` differs but in a path.
4. **The models:** after the one build that sees them at their new place, an edit of the core compiles none of them. (Zig keys a compilation by the paths of its sources, so the move itself costs one build of the library; how long it took is told.)
5. **Programs** may differ in bytes by the names of files and by what follows from them; the difference is shown.
6. The script run a second time changes nothing; run on the tips of `card-auto` and `abi-14` it leaves trees that `zig build check` takes, and the merge of the moved main after it has no conflict.
7. `docs/research/check.py`, `docs/optimizations.py` and `tools/check_style.py` end with 0.

Part 2, `src-modules`, held against the moved main:

1. The same bytes as above; every line of the ledger at most 0.2% off.
2. `zig build test` after an edit in the core at most 5% slower than before.
3. No circle between modules, no file outside its module's folder, no module that only passes names through.
A line that misses is recorded as missed, and the cut that caused it is taken back.
