# Models from another compiler beside VerA's: what differs

One line a finding: whose it is, what shows it, a deck or a test anybody can run. Made on 31 December 2026 with the ninth set, commit `4e9e5d71` (56 models, 50 kernels); what stood here of the fourth set (`45130f38`) and is mended is at
the end. How it is judged: `judge.py` (whole decks by both, at 1 and 8 threads), `six.py` (the models no netlist reaches), the corpus, `driver.zig` (`model-clock`), `refusal.py` (why a kernel refuses a card, by the names of its
parameters), the suites with `-Dmodels=all -Dcore-models=<folder>`. Two things of the set were shifted by `sed` in a copy before it could run: findings 1 and 2.

**What holds.** Partials: `card-slopes` on 5,797 cards of 1,439 decks, none wrong. Whole decks: of the 261 of `judge.py` that have an answer all but two (finding 11) and of the 1,097 of the corpus all but two (findings 5 and 6) have VerA's answer, on the same
steps, with the same bytes at 1 and 8 threads. Large circuits (`vs-driver`, one worker): logic of 100 to 10,000 BSIM4 transistors, memory of 1,000, 10,444 of MOS1, 4,000 FinFETs, a ring of BSIMSOI, c6288 of 10,112 PSP103: the same counts of
steps and iterations, at most 3e-7 V apart.

**Whole runs,** instructions over VerA's, one worker: logic 0.96 to 0.99, memory 0.97, MOS1 0.96, FinFETs 0.96, BSIMSOI 0.98, c6288 3.43 (finding 3).

**The kernels' clock.** At a width of 8, 256 points of a kernel's own card, one core of a Ryzen 9 3950X, `perf stat` in pairs, the least of five. **No time by `timed.sh` was undisturbed in some twenty tries, so these are cycles on a shared machine, a few per cent
uncertain.** Cycles over VerA's: BSIM-CMG 0.78 to 0.88, PSP103 0.78 and 0.79, BSIM4 0.82 to 0.97, `diode` 0.82 to 0.89, `mos1` 0.94, `mos2` and `mos3` 0.84 to 1.01 but for `mos2_series` 1.28 (0.98 on the fourth set: disturbed, by its 1.09 of instructions),
`b3soidd` 0.95 and 1.04, `gummel_poon` 0.79 to 1.13. Over 1.00 in instructions as well: **`gummel_poon_npn_plain` 1.13 (1.15), `gummel_poon_npn` 1.05 (1.09), `gummel_poon_pnp_graded` 1.05 (1.07)**, `mos3_ends` 1.01 (1.07).

**Whole models,** `limit` and `linearize` over VerA's (disturbed, within a few per cent): 31 of 50 within 1.13, 20 within 1.02; `hisim2_va` 0.26, `mos6` 0.74, `l_utsoi` 0.74, `resistor` 0.75, `psp103t` and `psp104t` 0.85 and 0.79. Over: `asmesd` 2.0, `hicumL2_va` 1.8, `gummel_poon`,
`mextram_t` 1.6, `mextram`, `hicumL0`, `r2_cmc`, `jfet` 1.5, `bsim4va`, `mesa`, `vdmos` 1.4, `bsim2`, `bsim3`, `hfet1`, `ccvs`, `mos1`, `hfet2` 1.2 to 1.3.

## Of the compiler

| # | Models | What | Shown by |
|---|---|---|---|
| 1 | all | `prepare` begins its words at `card[word_count]`. That word is the core's: it says which kernel serves the card, and is why a kernel's table begins one behind it. They are to begin at `word_count + 1` | without the shift a card is taken for a kernel's |
| 2 | 17 kernels | `kernel.window` is a symbol of each object and not its own (`internal`), so two kernels do not link: "duplicate symbol definition" | any build with two of them |
| 3 | `psp103_n`, `psp103_p` | A card with `cf` above 0 is refused, for the shape's card has it at 0. VerA's kernel serves both. Where the arm that is left out is a product with the parameter it may stay in the line | c6288: 3.4 times the instructions. `refusal.py <folder> psp103 psp103_p` with the parameters of card `k0` |
| 4 | `gummel_poon` | 21 of 59 cards of the corpus are refused that VerA's kernels take | `refusal.py <folder> gummel_poon gummel_poon_npn_bare is=1e-16 bf=100`; `dc/bench_bjt_diff_amp.sp`, `inner_nodes.zig` "one bipolar and two ..." |
| 5 | all | No `names` and `values`: a deck that asks for `@m1[gm]` is refused. Nine tests, and the one deck of the corpus that is worse | `op/sky130_opvars.sp` |
| 7 | `bsim4va` | The generators are not in the order of the source (the body's five resistances come as 8-9, 8-10, 3-8, 9-3, 3-10; the source has 8-9, 3-9, 3-8, 3-10, 8-10); generators of one name are told apart by it | `frontend/periodic.zig` "the noises inside a device ..." |
| 8 | kernels with `units` | A number that is 0 or 1 by chance is folded: `0.5 * (1 + (clc / Leff)^cle)` is 1 on both cards of `bsim4va_bench`, for both have `l=0.1u`, and a transistor of 0.2 um goes to the kernel behind it, `bsim4va_bench_flags`, at 1.4 times the cycles. Fold what is one by the parameters alone, or ask for shapes of two lengths (ours) | `refusal.py <folder> bsim4va bsim4va_bench ... l=2e-7`; 16 cards of the corpus; `device_sensitivity.zig`, by `l` |
| 9 | the kernels and models named above | time over VerA's | `model-clock` |

## Ours, or VerA's

| # | Models | What | Whose |
|---|---|---|---|
| 6 | `mos6` | Its gate charges stand in `ddt` with the overlap added (`ddt(qmgs + cgso * ...)`), so the states 0, 1, 2 lack it, and the step is bounded by less than ngspice bounds it by: an inverter is off by 5 tolerances (`tran/device_mos6_inverter.sp`) | ours: `mos6.va` can keep the sum, as `mos1.va` does |
| 10 | `bsim4va` | A card that ngspice calls fatal is taken: the model says so in the variable `Fatal_Flag`, which VerA's mapping reads by its name, and not by `$fatal` | ours: `bsim4va.va` can call `$fatal` |
| 11 | `hicumL0`, `mextram_t` with self-heating | A transient stands up to 0.75 and 4.8 of Newton's tolerance from VerA's. The unknown of `I_cth = ddt(cth * V)` is a flow in the texts and held to `abstol`; VerA calls it a potential and holds it to `vntol`. With `vntol=1e-13`, or `reltol=1e-5`, both agree to 1e-5 of the tolerance | VerA's: the text is right |
| 12 | `r2_cmc` | A card with `p2=-1` is refused as out of range: `[0, 1 - p3)`. VerA does not check a range that hangs on another parameter | VerA's: the text is right |
| 13 | `diode` | `js` is an alias of `is` (`aliasparam`): in the text both are one parameter, with VerA a second one that wins | VerA's |
| 14 | tests | `inner_nodes.zig` has letters for unknowns that the texts do not have, `spine.zig` states (`asmesd`), `finfet.zig` the kernel that takes a cold card, where a text's first one does; `periodic.zig` wants a harmonic balance to fail that a text's rounding lets through | ours |
| 15 | images | The set brings 17 for a card (`card/`); the build takes none yet, so nothing of a text runs on a card. Nine tests | ours, a later part |

## Mended since the fourth set

`admit` took numbers of the card's set-up for decisions (`logic_10k` 9.8 times as long, now 0.99); `limit` ran the whole model (BSIM4 2,208 ns, now 24); a branch current's zero partial by itself; `bounding_states`; the reference's rows; the slope of a root at 0; the row of BSIM4's
gate in `dc_pattern`; no `window` on the host. What was said here of `same` was wrong: finding 8 was behind it.
