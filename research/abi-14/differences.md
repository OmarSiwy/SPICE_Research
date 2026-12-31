# Models from another compiler beside VerA's: what differs

One line a finding: whose it is, and a deck or a test that shows it. Of 31 December 2026, the eleventh set (56 models, 50 kernels), both compilers at one commit, the set as it came. How it is judged: `judge.py` (whole decks by both, at 1 and 8 threads),
`six.py` (the models no netlist reaches), the corpus, `driver.zig` (`model-clock`), `refusal.py` (why a kernel refuses a card), the suites with `-Dmodels=all -Dcore-models=<folder>`.

**Answers.** Partials: `card-slopes` on 5,503 cards, none wrong. Of the 261 decks of `judge.py` that have an answer all but two (finding 4) and of the 1,097 of the corpus all but two (findings 1 and 2) have VerA's, within a hundredth of Newton's tolerance, on the same steps, with
the same bytes at 1 and 8 threads. `device_mesa_oscillator.sp` ends 4.9e-5 V from VerA's; one capacitor 1e-14 off moves VerA's own by 6.8e-5 V. Of 1,462 cards of the nine models with kernels no kernel serves 748 by VerA's and 747 by the texts.

**Whole runs,** one worker, instructions, cycles and time over VerA's, the same steps, iterations and kernels, at most 2.9e-7 V apart:

| Circuit | Instructions | Cycles | Time | Time, eight workers |
|---|---|---|---|---|
| c6288, 10,112 PSP103 | 0.895 | 0.833 | 0.814 | 0.836 |
| logic, 10,000 BSIM4 | 0.987 | 0.962 | 0.964 | 0.981 |
| memory, 1,000 | 0.968 | 0.926 | 0.927 | 0.846 |
| logic, 10,444 MOS1 | 0.956 | 0.931 | 0.923 | 1.012 |
| 4,000 FinFETs | 0.960 | 0.890 | 0.890 | 0.891 |
| ring of BSIMSOI | 0.983 | 1.019 | 1.021 | |

**The kernels' clock,** width 8, 256 points of a kernel's own card, one core of a Ryzen 9 3950X, `perf stat` in turns, the least over five layouts of the columns: 0.90 in the mean of 50 in cycles, 0.95 in instructions. BSIM-CMG 0.66 to 0.83, PSP103 0.86, BSIM4 0.79 to 1.03, diodes 0.83 to 0.95,
MOS1 to 3 0.85 to 1.01, `b3soidd` 0.95, bipolar 0.89 to 1.35. Over 1.02: `gummel_poon_npn_plain` 1.35 (1.15 in instructions), `gummel_poon_npn` and `_pnp_graded` 1.10 (1.07), `_npn_graded` 1.03, `bsim4va_bare` 1.03. **Where the columns lie decides up to half of such a time:** 256 doubles apart `mos1_oxide`
took 2.1 times VerA's, 280 apart 0.95. What stood here before of single kernels and models was not better than 10%, some of it wrong.

**Whole models,** `limit` and `linearize` over VerA's, the same five layouts, two runs within 0.03: median 0.94, 37 of 53 within 1.02; `hisim2_va` 0.23, `psp103t` 0.62, `mos6` 0.63. Over: `jfet` and `r2_cmc` 1.41, `mesa` 1.38, `vbic13_4t` 1.34, `isource` 1.30, `asmesd` 1.24, `hfet1` 1.17, `bsim3` 1.16,
`hfet2` and `mextram_t` 1.14, `juncap200` 1.13, `bsim2` 1.09, `bsim4va` 1.08, `capacitor` 1.06, `asmesd_dio` and `gummel_poon` 1.05.

**Set-up,** transistors that are all unlike (BSIM4): reading and building 1.27 of the instructions at 10,000 devices and 1.26 at 100,000; to the first step 1.03 and 0.85; peak memory 51 MB for 51 and 229 for 224.

**The build,** `programs` with an empty cache, seconds of a processor, library, `circuit-spice`, cache: the default models 494 s, 17 MB, 52 MB, 454 MB for VerA's 1,125 s, 161 MB, 138 MB, 2,074 MB; `-Dmodels=all` 890 s, 51 MB, 74 MB, 677 MB for 2,389 s, 479 MB, 348 MB, 4,918 MB. Nothing of VerA is built then.

## The thirteenth set (31 December)

Its suites are green, `-Dmodels=all` among them, but for the one test of the overlaps in mos6's and mos9's bounding charges, which waits for texts of the changed sources; the corpus has 0 worse and that inverter moved. Values by name are there (`values/`), and finding 1 is gone.

**Cycles,** as above. Whole models with `limit`, 53: 0.81 in the mean; over 1.02 `vbic13_4t` 1.25, `asmesd` 1.21, `hfet1`, `mextram_t` and `juncap200` 1.09, `hfet2` 1.07, `r2_cmc` 1.05. Kernels, 50: 0.89, none over 1.03. Three circuits of 2,000 formulas, whole runs: 0.94, 0.81, 0.89.

**Cards that no kernel serves,** by `causes.py`: 744 of 3,178 of the corpus and the coverage decks, without `stress/sweep_opamp_wl_5000.sp`, whose 3,104 are one card in many widths.

| Model | Cards | Decks | Devices | Cause |
|---|---|---|---|---|
| `mos1` | 470 | 46 | 14,850 | no junction capacitance, all; 463 for that alone |
| `mos2` | 65, 51 | 2, 10 | 4,244, 101 | `nfs=0` with `vmax`; without it, and others |
| `diode` | 54, 25 | 6, 20 | 99, 41 | `rs=0`; no `cjo`; and five others |
| `bsim4va` | 33 | 21 | 49 | no `ad` and `as` on a card with resistances or a body network |
| `mos3` | 28 | 10 | 75 | `xj=0`, 24 of them |
| `gummel_poon` | 7 | 3 | 8 | `nk`, a temperature of its own |
| `psp103` | 6 | 2 | 2,046 | the default card, whose gate overlaps nothing |

**Reading 100,000 unlike transistors** (21,156 different cards) takes 1.32 of the instructions. A card is finished once and asked of two kernels once each; `collapse` and `prepare` are not called. By card: `finish` 5,600 instructions (VerA's 13,200), `admit` 11,300 for a no and 10,500 for a yes (VerA's 2,800 for both): it works the
model's set-up out again before it looks at a parameter.

## What differs

| # | Models | What | Whose |
|---|---|---|---|
| 1 | all | No `names` and `values`: a deck that asks for `@m1[gm]` is refused (`op/sky130_opvars.sp`). Nine tests | the compiler's: a text of its own a model, asked for |
| 2 | `mos6`, `mos9`, `bsim4va` | The set was made before these three sources changed: the overlaps in the gate's sums, without which an inverter is off by 5 tolerances (`tran/device_mos6_inverter.sp`), and `$fatal` in place of a variable (`models.zig` "a BSIM4 card is refused ...") | ours: to be made anew |
| 3 | all | No image for a graphics card in the build. Eleven tests skip | ours, a later part |
| 4 | `hicumL0`, `mextram_t` with self-heating | A transient stands up to 0.75 and 4.8 of Newton's tolerance from VerA's. The unknown of `I_cth = ddt(cth * V)` is a flow in the texts and held to `abstol`; VerA calls it a potential and holds it to `vntol`. With `vntol=1e-13`, or `reltol=1e-5`, both agree to 1e-5 of the tolerance | VerA's: the text is right |
| 5 | `r2_cmc` | A card with `p2=-1` is refused as out of range: `[0, 1 - p3)`. VerA does not check a range that hangs on another parameter | VerA's: the text is right |
| 6 | `diode` | `js` is an alias of `is` (`aliasparam`): in the text both are one parameter, with VerA a second one that wins, and a sensitivity to the other is refused | VerA's |
| 7 | `bsimcmg` | The kernels of the warm n card and the short p card take the cold and the long one too, with VerA's answers | neither's |
| 8 | the kernels and models named above | time over VerA's | the compiler's |

## Mended since the fourth set

`admit` took numbers of the card's set-up for decisions; `limit` ran the whole model; a branch current's zero partial by itself; `bounding_states`; the reference's rows; the slope of a root at 0; the row of BSIM4's gate in `dc_pattern`; the window on the host; the words of `prepare` began at the core's; `kernel.window` was one symbol
in 17 objects; PSP103's kernels refused `cf` above 0; the bipolar's refused 21 of 59 cards; numbers that are 0 or 1 by chance were folded. A noise source is named by its two nodes now, for the order of the generators is no compiler's promise.
