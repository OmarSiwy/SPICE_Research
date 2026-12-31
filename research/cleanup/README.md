# The cleanup

The owner said yes on 26 December 2026. The aim: the least code that does what `main` does, and an architecture one can read from top to bottom. Not a byte of any answer moves, and no optimization goes that is not named here.

## The rules

1. **Only what stands in the four lists goes:** [analyses](analyses.md), [frontend](frontend.md), [run](run.md), [solver](solver.md). They are from 25 December and nothing in them was tried: look for callers again before you cut. What you find beyond them is a row in your list and a question to the lead, not a cut. Read the traps of your list first.
2. **The chord on a nominal factor stays.** So do `r3_cmc`, `mosvar`, `psp103_nqs` and the VBICs among the models, the eight models that compile but that no deck can name, and every file on the list `unmapped` that compiles after all (`vera`, 26 December: BSIM-BULK, BSIM-IMG, BSIMSOI, HiSIM2, HiSIM_HV, HiSIM_SOI, HiSIM_SOTB; five of them have a level in the reader and run by `-Dmodels=`; 15 of the 23 do not compile): the owner's yes was to files that no build compiles.
3. **One branch a heading, one kind of change a commit.** A move is a commit of its own and changes no line; a deletion comes before a rewrite. A branch is small enough to be read whole.
4. **What a branch has to show**, beside its style check and `zig build test`, by exit code:
   - `research/stranger/transient/netlists.py` against the program it started from, with the conformance suite's folder: 732 netlists, no byte moved, none ends otherwise. Also `research/frontend/corpus.py`.
   - The ledger: no line over 1.001 of the baseline in instructions. A line that falls is named.
   - Code lines before and after, as `tools/check_style.py` counts them.
   - All of it that needs no clock in one run and one exit code: `research/cleanup/judge.py <build before> <build after> <base> <branch>`. It also finds a guard that fell silent: a check whose function has another name, a pair of machine code or a line of the ledger that is gone.
   - What is timed by a clock alone in `docs/OPTIMIZATIONS.md` and lies in a file you changed: a pair by `timed.sh`.
5. **An approved optimization that goes** keeps its row in the register, marked `taken out by <who>, <date>: <number>`, for the number at which it would be wanted again has its place there. Its guard, its tests and its other words in `docs/` go; its decision gets one sentence, that it is gone and since when; its idea in `docs/research` keeps its verdict. Which rows may go stands in `approved.txt`, by the places they name.
6. **Tests:** what a removed function was the oracle of gets another oracle, or the test goes with the function. No test is weakened for a deletion.
7. **The device interface may lose what nobody uses:** the owner said so for it by name on 26 December, 12:02: the eight declarations of `src/device/model/contract.zig` that analyses.md lists, and `residual` in what every model gives. Nothing else there changes without asking.
8. **An answer that moves is a finding.** Stop, name the deck, and do not renew a verdict.
9. **"Nobody gets it" is said of the condition, not of our decks.** Read under which condition the program would take the method, draw circuits inside it, small and large, and measure those; "none of our decks" is a sentence about our decks. Learned on 26 December from nested dissection: none of 718 decks had it, the owner said yes on that, and thick networks from some 6,000 nodes on need 1.1 to 1.7 times the instructions without it (`cube.py`). It was held on its way to `main` and stays. What only a pin or nobody at all can reach needs no such circuits, but the line that shows it.

At the start `src` has 57,661 code lines without comments and tests, `tests` 23,894, `models` 123,013.

## Who has what

| Ground | List | Who |
|---|---|---|
| `src/text/output`, what only it reads in `src/base/core`, `src/estimate` | run.md 1 and 2 | `espice` |
| `src/session/run`, `plan`, `sched`, `exec`, `core`, `events`, `solver/integrate`, `tools`, `build` | run.md 2 and 5 | `steps` |
| First the seventh optimization; then `src/analysis`, `src/device`, `src/device/kernel`, the seam of techniques | analyses.md | `analyses` |
| `models/`, `build/models.zig`, values without slopes in the library (V5) | analyses.md 1 | `vera` |
| `src/solver`, `src/analysis/operating_point` | solver.md, once the islands are in | `solver` |
| `src/text`, `research/frontend` | frontend.md | the reader's session |
| The ledger's baseline, and every branch by the rules of 4 before it is merged | | `rivals` |
