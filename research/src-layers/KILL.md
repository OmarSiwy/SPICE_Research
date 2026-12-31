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

## What came: part 1, 30 December 2026, 7cb6e3db against b4b7b07b, both built `programs vs-driver -Doptimize=ReleaseFast -Dmodels=all`

| Line | Came |
|---|---|
| 1, answers | `circuit-spice` over 1,106 decks at 1, 4, 8 and 16 threads, plots, prints, messages and exit codes: 4,424 pairs, none differs, 2,956 with an answer, 1,468 without one from either (refused, or meant to be). Corpus: 0 worse, 0 moved. The bench: calls and items of 348 regions equal. The hot-path gate: the same but for pages touched at start, 193 and 188, which move from run to run |
| 2, counts | 0 red of 122 lines; 99 at 0.00%, two at -0.01% and -0.02%, whose repeats lie at -0.01 to +0.03% and which part from themselves by as much |
| 3, the graph | the diff of `modules.zon` and of every `.zig` holds nothing but paths |
| 4, the models | `zig build test` after an edit in the core compiles no model; the move itself had all 291 compiled once, in the 11 minutes of the first build |
| 5, programs | `.text`, `.rodata` and `.data` of `circuit-spice` and of `vs-driver` are the same bytes; the debugger's sections name other files. So lines 1 and 2 could not have come otherwise |
| 6, branches | the second run moves nothing. On the tips of `card-auto`, `abi-14` and `card-guard`: no conflict once the move is merged by `-s ours` after the script has run; merged as any other commit it conflicts where a branch wrote beside a line that names a path. `zig build check` on the first two exits 0 |
| 7, pages | all three end with 0 |

*Said too much above, line 1:* of the core programs `circuit-core` was run on 132 dumps at four thread counts, and 522 of the 528 runs gave no output from either program: it does not read these dumps. All five programs are copies of one executable, so its machine code is the comparison.

## What came: part 2, 30 December 2026, b4b7b07b against 17b7d1b5, built as above

| Line | Came |
|---|---|
| 1, answers and counts | 4,424 pairs of runs, none differs, 2,956 with an answer; corpus 0 worse, 0 moved; the bench's calls and items equal; the loops of the hot-path gate as wide as before. Ledger: 0 red of 122, every line within 0.02%. `.text` of `vs-driver` is as long as before to the byte, that of `circuit-spice` 432 bytes shorter of 48.6 million |
| 2, `zig build test` after an edit in the core | instructions of the whole build, two runs each: 3,419 and 3,421 G before, 3,490 and 3,490 after, 2.1% more, for ten more test programs. By the clock not decided: three pairs on four cores of their own, all disturbed by another project: 214 s before and 185 after; 202 s before and 201 after; 213 s before and 201 after. Four turns before them on the shared machine, on no cores of their own, lay the other way: 153, 172, 185, 145 s before and 167, 187, 183, 199 after, 12% more on the mean |
| 3, the graph | `build.zig` refuses an import that points up; no `.zig` of `src/` imports a file of another module by path; `solver/root.zig`, which only named others, is gone |

The tests of one module after an edit in it, seconds of the wall on a shared machine, two turns each, before and after:

| Edit in | Before | After |
|---|---|---|
| `gmres.zig` | `test-solver` 29.6, 20.8 | `test-matrix` 6.9, 6.8 |
| `sparse_lu/pivot.zig` | `test-solver` 21.0, 21.3 | `test-sparse_lu` 15.6, 15.7 |
| `held/gcr.zig` | `test-solver` 20.5, 22.0 | `test-held` 8.4, 11.0 |
| `nonlinear/newton.zig` | `test-solver` 20.5, 27.1 | `test-nonlinear` 6.4, 8.2 |
| `reader/number.zig` | `test-frontend` 22.0, 55.6 | `test-reader` 18.5, 18.9 |
| `netlist/line.zig` | `test-frontend` 21.3, 21.1 | `test-netlist` 15.6, 14.5 |
| `control/runs.zig` | `test-frontend` 22.9, 23.8 | `test-frontend` 17.4, 18.6 |
