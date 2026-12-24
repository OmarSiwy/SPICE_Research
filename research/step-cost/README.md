# What a step costs beside the evaluation

Circuits of 1 to 20 transistors, one core. 25 of 121 rows of the coverage table are slower than ngspice 47, most of them of this size and none with BSIM4 (`research/coverage/table.tsv`, the rows held out not looked at).
The models' own evaluation is another branch's; this is the rest of the step.

## What was seen (24 December 2026, Ryzen 9 3950X, f6e2545e)

**The least it can cost, by arithmetic.** `load_switch`: 12 unknowns, one power MOS, one diode, 0.44 steps an iteration.

| An iteration needs | Operations | About, ns |
|---|---|---|
| The system pulled | 87 terms and products into 44 destinations | 50 |
| The factor | 10 multiply-subtracts, 8 divisions, 28 entries put in place | 20 |
| The solve | some 30 multiply-subtracts, one waiting for the other | 20 |
| Newton's test, the gather | 12 unknowns, 11 terminals | 10 |
| 0.44 of a step: histories, rates, bounds, sources, the point written | 12 rows and 10 charges | 30 |
| **Together** | | **130** |

The operations are counted (the pull's in a throwaway build); their price is mine, at Zen 2's one to two operations a cycle and 4.2 GHz.

**What it costs.** 1,621 ns an iteration, 426 of them the models. So 1,195 ns stand beside the evaluation, nine times the arithmetic. By samples of 25,000 a second, start-up left in:

| Where | ns | What of it is no arithmetic |
|---|---|---|
| The pull (`kernel/pull.zig`) | 256 | a list of one or two terms has two loops of its own; 20 of the 44 destinations go one by one |
| The factor, its replay | 147 | |
| The solve | 109 | |
| The time loop's `attempt` | 103 | |
| `run.shareOf` | 82 | every iteration fills the same column pointers again; since KR9, mine |
| `kernel.library`'s body | 66 | a remainder an instance, taken before it is known whether the limiter moved it |
| Copies of memory | 61 | the `Stage`, 816 bytes, is handed over by value 2.4 times an iteration |
| The assembly's loop over batches | 54 | each model's layout looked up eight times |
| Everything else, some 30 functions | 317 | none over 30 |

## The line, committed before its code

**The form.** Nothing is computed another way: the same bytes from fewer frames.
(1) The shares of the evaluation are made once and kept. (2) The `Stage` goes by pointer. (3) The remainder only where a limiter moved a point.
(4) Short lists of the pull are filled up with the cell that holds zero and go in groups of eight as equal ones do: a sum that starts at plus zero is never minus zero, so adding zero changes no bit. The path for mixed lists goes with it.
(5) Whatever the samples show in the factor, the solve and `attempt` once those four are gone.

**It holds if**, whole runs, pairs, one core, undisturbed, over f6e2545e:

| Decks | At most |
|---|---|
| Twelve of 1 to 14 transistors: `mcnc_rca`, `colpitts`, `linear_supply`, `load_switch`, `opamp_open`, `latch`, `lc_vco`, `pulse_train`, `crossing`, `snap`, `w_tank`, `strongarm_offset` | mean 0.88, none over 1.00; `colpitts` and `load_switch` 0.82 |
| Guard, one worker and four: five of about 100 transistors, five of 1,000 without replay, the 15 decks as they come | mean 1.005, none over 1.02 |

The same bytes on the 102 circuits of `research/kinds` at one worker and four. No more lines in `src/` than before, tests aside. One miss and it does not merge as it stands.
**Not covered:** the models' evaluation, the start, dc sweeps, and circuits of MOS 1, 2, 3, 6 and 9, whose time analyses are refused until Meyer's charge is right.
