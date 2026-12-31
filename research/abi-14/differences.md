# Models from another compiler beside VerA's: what differs

Of 31 December 2026, the fourteenth set (61 models, 32 with `values/`, 50 kernels), both compilers at one commit, the set as it came. How it is judged: `judge.py` (whole decks by both, at 1 and 8 threads), `six.py` (the models no netlist reaches), the corpus, `driver.zig` (`model-clock`), `refusal.py` and
`causes.py` (why a kernel refuses a card), the suites with `-Dmodels=all -Dcore-models=<folder>`. Clocks are user cycles by `perf` in turns on one core of a Ryzen 9 3950X, whose other cores had work.

**Answers.** All suites are green, with the default models and with all. The corpus, 1,097 decks: 0 worse, 0 moved. Beside VerA's own run at 1 and 8 threads, of 1,070 decks of the corpus and the ledger 710 have an answer: 708 are within a hundredth of Newton's tolerance on the same steps; one has its columns in another order
(`ledger/instants.cir`), and `device_mesa_oscillator.sp` ends 4.9e-5 V away, where one capacitor 1e-14 off moves VerA's own by 6.8e-5 V. Of the 261 decks of `judge.py` all but two (finding 2). BSIM4's fatal cards are refused by name before the first step. The bytes are the same at 1 and 8 threads.

**Whole runs** over VerA's, the same steps, iterations and kernels, at most 2.9e-7 V apart:

| Circuit | Instructions | Cycles | Cycles, eight workers |
|---|---|---|---|
| c6288, 10,112 PSP103 | 0.89 | 0.81 | 0.92 |
| logic, 100, 1,000 and 10,000 BSIM4 | 0.95, 0.98, 0.99 | 0.91, 0.95, 0.97 | , 0.99, 1.03 |
| memory, 1,000 | 0.96 | 0.93 | 1.00 |
| logic, 10,444 MOS1 | 0.95 | 0.95 | 1.00 |
| 4,000 FinFETs | 0.96 | 0.89 | 0.89 |
| ring of BSIMSOI | 0.98 | 1.00 | |

**An evaluation,** `limit` and `linearize`, width 8, 256 points, the least over five layouts of the columns. Kernels: 0.87 in the mean of 50; over 1.02 `gummel_poon_npn_plain` 1.06. BSIM-CMG 0.74 to 0.84, PSP103 0.85 and 0.93, BSIM4 0.74 to 0.96, diodes 0.78 to 0.86, MOS1 to 3 0.82 to 0.98, `b3soidd` 0.87 and 0.95, bipolar 0.88 to 1.06.
Whole models: 0.77 in the mean of 53; over 1.02 `vbic13_4t` 1.07, `juncap200` 1.05, `r2_cmc` 1.04, `hfet1` 1.02. **The default's 13 are all under 1:** `bsim4va` 0.89, `mos1` 0.85, `vcvs` 0.84, `bsource` 0.79, 0.77 and 0.74, `diode` 0.76, `psp103` 0.68, the others 0.51 to 0.63.
**Where the columns lie decides up to half of such a time:** 256 doubles apart `mos1_oxide` took 2.1 times VerA's, 280 apart 0.95, and no circuit shows it.

**The build,** `programs` with an empty cache, a pair: the default models 437 s of a processor, library 18 MB, `circuit-spice` 53 MB, cache 461 MB for VerA's 963 s, 161 MB, 138 MB, 2,074 MB. All models (the eleventh set): 890 s, 51 MB, 74 MB, 677 MB for 2,389 s, 479 MB, 348 MB, 4,918 MB. Nothing of VerA is built then.

**Reading 100,000 unlike transistors** (BSIM4, 21,156 different cards) takes 1.26 of the instructions; to the first step 0.85, in 276 MB for 279. A card is finished once and asked of two kernels once each; `collapse` and `prepare` are not called. A third of the reading is `admit`, which works the model's set-up out again before it looks
at a parameter; `finish` with its checks is under half of VerA's.

**Cards that no kernel serves,** by `causes.py`: 744 of 3,178 (the thirteenth set) of the corpus and the coverage decks, without `stress/sweep_opamp_wl_5000.sp`, whose 3,104 are one card in many widths.

| Model | Cards | Decks | Devices | Cause |
|---|---|---|---|---|
| `mos1` | 470 | 46 | 14,850 | no junction capacitance, all; 463 for that alone |
| `mos2` | 65, 51 | 2, 10 | 4,244, 101 | `nfs=0` with `vmax`; without it, and others |
| `diode` | 54, 25 | 6, 20 | 99, 41 | `rs=0`; no `cjo`; and five others |
| `bsim4va` | 33 | 21 | 49 | no `ad` and `as` on a card with resistances or a body network |
| `mos3` | 28 | 10 | 75 | `xj=0`, 24 of them |
| `gummel_poon` | 7 | 3 | 8 | `nk`, a temperature of its own |
| `psp103` | 6 | 2 | 2,046 | the default card, whose gate overlaps nothing |

**The fifteenth set** is the fourteenth with one byte more in each record, `return_row`. With it `zig build test` is green with the default models and with all as texts, module tests included; the fourteenth has three red in `step_charges.zig`: a transient of a BSIM4 or BSIM3 that no kernel serves was bounded by the wrong charges (DECISIONS SC2), which
four transients in 326 could have shown and none did. `unserved.py` draws 120 that do: 34 were off, now none. Over all eight models that have kernels and cards without one it draws 480: VerA's steps in each, at most 0.02 mV apart.

**The sixteen stress decks,** the last not run until then: fifteen have VerA's points, at most 1.4e-6 V in 20 apart, and the same time. `vacask_ring.sp`, nine PSP103 inverters for 290 periods, takes 20,626 steps for 20,843, its period 1.3e-4 longer: VerA's own takes 20,489 to 20,843 and moves by up to 2.0e-4 when its supply
is pushed by 1e-15 to 1e-13 of itself, and with `reltol=1e-6` both take the same 305,638 steps and the same period to nine digits.

## What differs

| # | Models | What | Whose |
|---|---|---|---|
| 1 | all | No image for a graphics card in the build. Twelve tests skip | ours, a part of its own |
| 2 | `hicumL0`, `mextram_t` with self-heating | A transient stands up to 0.75 and 4.8 of Newton's tolerance from VerA's. The unknown of `I_cth = ddt(cth * V)` is a flow in the texts and held to `abstol`; VerA calls it a potential and holds it to `vntol`. With `vntol=1e-13`, or `reltol=1e-5`, both agree to 1e-5 of the tolerance | VerA's: the text is right |
| 3 | `r2_cmc` | A card with `p2=-1` is refused as out of range: `[0, 1 - p3)`. VerA does not check a range that hangs on another parameter | VerA's: the text is right |
| 4 | `diode` | `js` is an alias of `is` (`aliasparam`): in the text both are one parameter, with VerA a second one that wins, and a sensitivity to the other is refused | VerA's |
| 5 | `psp103_nqs`, `psp104_nqs` | The channel's delay: the texts have ngspice's (DECISIONS ML16), VerA's none | VerA's |
| 6 | `bsimcmg` | The kernels of the warm n card and the short p card take the cold and the long one too, with VerA's answers | neither's |

## Mended since the fourth set

`admit` took numbers of the card's set-up for decisions; `limit` ran the whole model; a branch current's zero partial by itself; `bounding_states`; the reference's rows; the slope of a root at 0; the row of BSIM4's gate in `dc_pattern`; the window on the host; the words of `prepare` began at the core's; `kernel.window` was one symbol
in 17 objects; PSP103's kernels refused `cf` above 0; the bipolar's refused 21 of 59 cards; numbers that are 0 or 1 by chance were folded. A noise source is named by its two nodes now, for the order of the generators is no compiler's promise. Of the eleventh to the thirteenth: values by name; the overlaps in the bounding charges of `mos6` and `mos9` and BSIM4's `$fatal`, ours; whole models that took up to 1.4 of the time.
