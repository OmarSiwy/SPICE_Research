# Kill lines of the last ideas, written before their first run (22 December 2026)

Never edited after a run; a failure is recorded in REPORT.md beside its line.
A line in quotation marks is the verdict's own. "Bound" means that the bound alone decides: under 2% of every testbed case closes an idea.

| Idea | What is run | Dead if |
|---|---|---|
| Ordering of a long chain (no idea: a fault) | the symbolic step on today's `main` at 1,000, 10,000 and 100,000 transistors: its parts, then the ordering alone | fixed if 100,000 cost at most 15 times 10,000 and every order stays the same number for number; a change of order needs at most equal pairs on every case |
| D-A3s | the pattern builder alone and in the symbolic step, 1,000 to 100,000 transistors, the same bytes out | "under 10% of the symbolic region" |
| r5s-D10, small-D10 | what is left of the symbolic step after the two above, against reading the same tables back and checking them against the netlist | what is left is under 5% of today's run at 10,000 and 100,000, or reading saves less than half of it |
| ES-C8 | pairs of every pivoted factor of an operating point against the ordering's count | no factor over 2 times the count |
| ES-bbd | border and inside pairs of a cut into 16 and 64 parts, on the layouts and the memory | "border pairs exceed 30% of nested dissection's" |
| lin-hylu | multiply-adds and entries by class of column (one alone, narrow run, tile) on the thick factors | "thin columns are under 10% of the time"; and by bound where a factor is made once in a run |
| B4-f32, r2-B4f32 | level 1 of the amplifier's offset in f32 beside f64, mismatch 3 and 7.5 mV | variance of the f32 error "over a hundredth of level 1's" |
| R4-LANESET, host half | the core's set-up of 8,192 lanes against the run of those lanes | "under 2% of the run" |
| lin-compressed | bits an entry of the held inverse: 24, 16, 11 and 8, with solves counted | "f16 costs over 2 extra iterations" a solve; on a card also if the bytes saved are under 2% of the loop's price |
| cm-tied | share of evaluation in each case, times the count's 14% | "under 10% of the kernel", or under 2% of every case's run |
| D-P10 | BSIM4's operations by kind, one unknown rate fitted on one card and used on the other | "the error is over 1.5x" |
| r5-jump | two processes, each with as many spinning threads as there are processors, a barrier timed four ways | "yield alone after 2 us does as well" (within 1.2 times) |
| ES-BUILD | `zig build test` twice unchanged and once from another folder, on a runner | nothing is rebuilt or run again the second time: then there is nothing to fix |
| r5-eval-PSP | whether the generated kernel of PSP103 gives finite derivatives today, and its time | "over 250 ns"; without a correct kernel it waits for the kernel builder |
| r5-run-R6 | by counts: the parts and separators of 16 on the two circuits of its toy, at today's evaluation and row costs | "under 1.3x over R1 at 16" |
| cA12-mor2, lin-sketch | bounds that stand in paths.tsv; what of them is left beside the kept GMRES polynomial | under 2% of every testbed case, or a reduction that is not exact where the exact one was already refused |

Added after the parts were measured and before their first runs:

| Idea | What is run | Dead if |
|---|---|---|
| D-A3s, second form: nothing sorted that is a duplicate. The matrix's builder wants each contribution's slot and not an order of contributions, so: one counting pass by column, a mark a row to find what the column already holds, and a sort of the few rows that are new | the same contributions, the same pattern and slots checked | it saves under 10% of the symbolic region on `tran_chain_10k`, `tran_chain_100k` and `sram_10k` (parts of `logs/parts.txt`: the pattern is 50, 51 and 57% of it, so under 1.25x to it), or is slower than the core's on any size or numbering |
| Both changes in the core (branches `rail-order`, `pattern-marks`) | the driver of `main` against the merged one, in turn on one core of a runner, chains with a held supply and with one behind a resistor, operating points, rings, SRAM, logic | an answer or a count differs, or a case of 1,000 transistors or more is over 1.02 times slower |
| The trial of nested dissection orders once and not twice (branch `dissect-once`; found in the parts: 46 of 66 ms on `logic_10k`) | the parts again, and old against new | the symbolic region of `logic_10k` falls by under 20%, or any answer, order or choice of order changes on a case |
