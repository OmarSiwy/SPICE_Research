# The conformance suite in four programs

27 December 2026. The circuits of Scouren/Conformance-Suite (4877a5c) as SPRack Python, from each script the netlist of circuit-spice, ngspice, Xyce and VACASK, each run once and judged by the
answer the suite stores. **No clock has run.** What is worth timing stands at the end.

**What it says.** 1,037 decks are meant to run. Of those SPRack writes for a program, right are: circuit-spice 673 of 710, ngspice 633 of 687, Xyce 456 of 542, VACASK 439 of 500. 339 are right in all
four, 626 in at least two. The suite was made for ESpice, with ngspice as its oracle for the most part, so these shares are no ranking: 222 answers are not right, and 36 of them are SPRack's netlist, 47 a stored value
that is one release's own rule or tolerance. Of the suite's 16 `stress` circuits 14 are right in all four;
the chain of 4,000 inverters is close in all four, by its supply's current between edges, and the RC ladder of 1,000 in VACASK, by 1.1 tolerances.

## Run it

```sh
export SPRACK=<the fork, built: OmarSiwy/SPRack, espice-dialect> SPRACK_SUITE=<the suite> SPRACK_CIRCUIT_SPICE=<our program>
export NGSPICE_X=<an ngspice with XSPICE and OSDI> PSP103_OSDI=<psp103.osdi>     # ngspice, Xyce, vacask and openvaf-r on the PATH
python3 write.py <folder>                             # three minutes: a script, up to four netlists a deck, table.tsv with why one is missing
JOBS=8 python3 run.py <folder> results.tsv [part ...] # seven minutes at eight jobs
python3 table.py                                      # the tables below, from results.tsv and causes.tsv
python3 <folder>/ac/bench_medium_ladder_filter.py xyce   # one circuit for one program
```

- Here the folder is `/home/omare/Documents/Projects/Ongoing/spice-work/four`; the programs were circuit-spice bd40fd90, ngspice 47 (the project's build), Xyce 7.10.0 and VACASK b2c1551.
- The project's ngspice 47 has neither XSPICE nor OSDI. The decks with `poly`, `rshunt` or PSP103 ran in ngspice 45, which has both.
- **How it is judged** (the head of `run.py`): the stored value to the deck's own tolerance, `right` to 1, `close` to 10, else `off`. In a transient the tolerance is of the wave's highest value, and
  a value may stand within a hundredth of the run beside its time. Where nothing stored can be compared, ngspice's run is the oracle, to 0.1%.
- **`results.tsv`** is the second full run, with the judge as it stands but for a slip in it. Three `stress` decks were run again for a line of ours that had stopped VACASK, and one deck of Xyce that the limit
  of 300 s had cut: it is right after 408 s beside others, and the limit is now 1,500.
- **`causes.tsv`** has a line for each answer that is not right.

## By kind of analysis

Each cell: right / close / off / no answer / not comparable

| | circuit-spice | ngspice | xyce | vacask |
|---|---|---|---|---|
| periodic | 50 / 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 / 0 | 10 / 2 / 0 / 0 / 0 | 29 / 3 / 5 / 2 / 0 |
| Fourier, distortion | 21 / 0 / 0 / 2 / 0 | 22 / 0 / 0 / 0 / 6 | 12 / 0 / 0 / 0 / 4 | 0 / 0 / 0 / 0 / 0 |
| transfer, poles, loop, sensitivity | 46 / 0 / 1 / 1 / 0 | 31 / 0 / 1 / 3 / 0 | 0 / 0 / 0 / 0 / 0 | 16 / 0 / 1 / 0 / 0 |
| statistics, noise in time | 9 / 0 / 0 / 6 / 2 | 0 / 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 / 1 | 0 / 0 / 0 / 0 / 0 |
| op | 154 / 0 / 1 / 1 / 0 | 153 / 0 / 4 / 2 / 1 | 124 / 5 / 14 / 2 / 0 | 125 / 2 / 3 / 2 / 0 |
| dc | 111 / 1 / 1 / 0 / 0 | 113 / 0 / 3 / 0 / 0 | 81 / 7 / 11 / 0 / 0 | 91 / 0 / 3 / 4 / 0 |
| ac | 110 / 1 / 3 / 1 / 0 | 118 / 0 / 1 / 1 / 0 | 95 / 1 / 8 / 0 / 0 | 85 / 1 / 14 / 2 / 0 |
| tran | 114 / 4 / 5 / 1 / 0 | 144 / 3 / 9 / 0 / 1 | 92 / 2 / 12 / 8 / 0 | 65 / 7 / 2 / 4 / 0 |
| noise | 25 / 1 / 1 / 0 / 0 | 24 / 2 / 0 / 0 / 1 | 15 / 1 / 2 / 1 / 0 | 22 / 0 / 1 / 0 / 0 |
| sp | 22 / 0 / 0 / 1 / 0 | 9 / 0 / 0 / 14 / 0 | 21 / 1 / 0 / 1 / 0 | 0 / 0 / 0 / 0 / 0 |
| several | 11 / 1 / 2 / 0 / 0 | 19 / 0 / 1 / 1 / 0 | 6 / 0 / 1 / 2 / 0 | 6 / 1 / 2 / 2 / 0 |
| all | 673 / 8 / 14 / 13 / 2 | 633 / 5 / 19 / 21 / 9 | 456 / 19 / 48 / 14 / 5 | 439 / 14 / 31 / 16 / 0 |

"Not written" is not in the cells: 327, 350, 495 and 537 decks, each with its reason in `table.tsv`. 113 are the same for all four, a line that none of SPRack's readers knows (`.hdl`, `.stb`,
`.envelope`, `.qpss`, `.matex` and the like). An empty column under "periodic" or "sp" is mostly an analysis the program has not.

**Not comparable, 16:** the six `disto` decks whose stored table is ESpice's own form, which ngspice does not print; `.fft` in Xyce, which writes it to a file this judge does not read (4); Monte Carlo, whose
draws are random (3), and a deck of random values in ngspice (1); two where ngspice is itself the only oracle. Never compared: the total of a noise over the band, where each program has a rule of its own between the points.

## Why an answer is not right

Each cell: close / off / no answer

| | circuit-spice | ngspice | xyce | vacask |
|---|---|---|---|---|
| SPRack | 0 / 1 / 0 | 0 / 6 / 2 | 0 / 6 / 6 | 0 / 11 / 4 |
| constants | 0 / 0 / 0 | 0 / 0 / 0 | 13 / 6 / 0 | 0 / 0 / 0 |
| model | 0 / 0 / 0 | 2 / 4 / 0 | 1 / 9 / 0 | 1 / 10 / 1 |
| open | 1 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| program | 0 / 0 / 13 | 0 / 8 / 19 | 0 / 15 / 8 | 0 / 0 / 11 |
| steps | 2 / 0 / 0 | 2 / 1 / 0 | 3 / 0 / 0 | 9 / 0 / 0 |
| suite | 5 / 13 / 0 | 1 / 0 / 0 | 2 / 12 / 0 | 4 / 10 / 0 |

- **SPRack**: the netlist is not the circuit. **constants**: Xyce computes with k and q of 1973, measured here on a diode and a resistor: 6.6e-4 on a current at 0.6 V, 1.9e-5 on a noise density.
  **model**: another version or law of a transistor. **program**: a limit or a fault of the program. **steps**: its error of a step at reltol 1e-3. **suite**: the stored value is a rule, a constant, a step or
  a tolerance of one program, not the circuit's. **open**: no cause found.
- **How sure.** The first run had said "off" 27 times for Xyce and 19 for VACASK. It had never looked at a current in either, had taken a sweep of a parameter for an operating point and the second of two `.tf` for the first.
  With that mended there are more, and they are real. Some 30 causes were settled by a run of their own (the deck in ngspice 44.2, 45 and 47, or the netlist written by hand as it should be); the others were read off the
  netlist, the program's message, SPRack's `ISSUES.md` or our own record (`research/frontend/verdicts.tsv`). None was read from another program's source.
- **ngspice's slopes, checked in ngspice.** Its `.ac` gain is not the slope of its own `.dc` curve: 0.0774 against 0.0865 S with IRB, 0.0917 against 0.0981 with RBM, 0.02709 against 0.02734 with VTL. Ours and VACASK's are the slope.

**What SPRack writes badly** (its author's, not mended here)

| Program | What | Decks |
|---|---|---|
| all four | an unbraced `r=2k%3` becomes `{2k%3}`, another number | `syntax/ngspice_mod_idiv` |
| all four | a transistor's level that ngspice has not (`level=1040`, our PSP103) is taken for level 1 without a word; `write.py` reads that deck as ours instead | `stress/vacask_ring` |
| ngspice 47 | SFFM in the order of 44 and 45; 47 reads the third number as the carrier | 4 |
| Xyce, VACASK | a VBIC of three nodes leaves its substrate and its temperature node open; in Xyce it needs level 12 | 5 |
| Xyce | `vt0` of a MESFET, which is `vto` there; a JFET of level 2, another model there | 3 |
| Xyce, VACASK | `tc1=` behind a B source and `ac=1` go through as they stood | 4 |
| VACASK | the small signal of `.pac` as `mag=`, which has no effect there; it wants `spur=` and `smag=` | 5 |
| VACASK | a `.nodeset` node by node does not hold; as a difference, `{"q", "qb", 5}`, it does | 2 |
| VACASK | the words of a longer `.hb` line among its harmonics | `hb/kinduc_pair` |
| others | `.alter`, HSPICE's `scale=`, a capacitor's value before its model's name, an `ic=` on an O line, `.print noise` | 8 |

**Faults of ngspice 47 that 44.2 and 45 have not,** each silent but the third: a capacitor by formula with `m=` and `tc1=` gives 49,746 V for 0.54 (`tran/behavioural_capacitor`); the slope of `x^y`, y a voltage, has the wrong sign at a negative x
(`multi_analysis/bsource_power_ngspice`); gf180's MIM capacitor stops the reader. Whoever takes 47 for an oracle should know them.

## Where circuit-spice is off or without an answer

None is new: each stands in `research/frontend/verdicts.tsv`, is a refusal, or comes of SPRack's netlist. One has no cause yet, `dc/device_jfet2_temp`, by 0.009%. "Silent" means that no message says so.

**Ours alone, the silent ones first**

| deck | circuit-spice | the others | cause |
|---|---|---|---|
| `tran/bench_tline_txl1_1_line` | off | ngspice right | suite: ngspice's TXL is no line at such a loss: it settles at 1.042 V where the telegraph equations, LTRA and ours say 0.9993 (T18). Silent |
| `tran/txl_tran_card_length_ignored` | off | ngspice right | suite: 0.5 exp(-0.01/100) by hand: ngspice's TXL throws the 0.01 ohm away. Silent |
| `tran/bench_tline_ltra1_1_line` | close | ngspice right | suite: the stored wave is ngspice's at its own steps, 86 to 194 mV from its own fine run; ours is 54 mV from that (T18). Silent |
| `tran/bench_tline_ltra2_2_line` | close | ngspice right | suite: the stored wave is ngspice's at its own steps, 86 to 194 mV from its own fine run; ours is 54 mV from that (T18). Silent |
| `ac/inductor_coil_geometry` | no answer | ngspice right | program: no inductance from a coil's turns and size: refused |
| `hspice/fft_meas` | no answer | none has it | program: no measurement over .fft: refused |
| `hspice/fft_meas_ngspice` | no answer | none has it | program: no measurement over .fft: refused |
| `pz/unstable_negative_conductance` | no answer | none has it | program: no poles of a circuit without a source: refused |
| `tran_noise/hspice_samples` | no answer | none has it | program: the noise in time is worked out and not drawn, so the words of a drawing (samples, method, fmin) are refused |
| `tran_noise/hspice_samples_ngspice` | no answer | none has it | program: the noise in time is worked out and not drawn, so the words of a drawing (samples, method, fmin) are refused |
| `tran_noise/hspice_sde_flicker_ngspice` | no answer | none has it | program: the noise in time is worked out and not drawn, so the words of a drawing (samples, method, fmin) are refused |
| `tran_noise/hspice_sde_rc_ngspice` | no answer | none has it | program: the noise in time is worked out and not drawn, so the words of a drawing (samples, method, fmin) are refused |
| `tran_noise/jfet_flicker` | no answer | none has it | program: the noise in time is worked out and not drawn, so the words of a drawing (samples, method, fmin) are refused |
| `tran_noise/jfet_flicker_ngspice` | no answer | none has it | program: the noise in time is worked out and not drawn, so the words of a drawing (samples, method, fmin) are refused |

**Shared with another program**

| deck | circuit-spice | the others | cause |
|---|---|---|---|
| `noise/behavioural_resistor_noiseless` | off | ngspice right, xyce off, vacask right | suite: ngspice's rule that a resistor by formula makes no noise; ours has a resistor's (NL15), as Xyce's. Silent |
| `noise/device_bsim4_noise_ad_velocity` | off | ngspice right, xyce right, vacask off | suite: ngspice's conductances hold a factor of VTL's limit fixed; ours are the slopes of its current (M13). Silent |
| `noise/device_bsim4_noise_ad_velocity_lc_explicit` | off | ngspice right, xyce right, vacask off | suite: ngspice's conductances hold a factor of VTL's limit fixed; ours are the slopes of its current (M13). Silent |
| `noise/device_bsim4_noise_ad_velocity_lc_zero` | off | ngspice right, xyce right, vacask off | suite: ngspice's conductances hold a factor of VTL's limit fixed; ours are the slopes of its current (M13). Silent |
| `regression/bjt_rbb_irb_ac` | off | ngspice right, xyce right, vacask off | suite: ngspice's AC leaves out the base resistance's own slope; ours is the slope of the DC curve (M13). Silent |
| `regression/bjt_rbb_rbm_ac` | off | ngspice right, xyce right, vacask off | suite: ngspice's AC leaves out the base resistance's own slope; ours is the slope of the DC curve (M13). Silent |
| `tf/tiny_input_conductance` | off | ngspice right, vacask off | suite: ngspice's ceiling of 1e20 ohm; 1/1e-30 S is 1e30. Silent |
| `tran/bench_tline_txl2_3_line` | off | ngspice off | suite: ngspice's TXL is no line at such a loss: it settles at 1.042 V where the telegraph equations, LTRA and ours say 0.9993 (T18). Silent |
| `dc/device_jfet2_temp` | close | ngspice right, xyce off | open: 0.009% on the current of a gate, 1.75 tolerances. Silent |
| `regression/bjt_card_tempco` | close | ngspice right, vacask close | suite: ngspice's AC leaves out the base resistance's own slope; ours is the slope of the DC curve (M13). Silent |
| `dc/diode_area_sidewall` | off | ngspice off, vacask no answer | suite: IBV counts per area, by the manual and ngspice's source since 47; the stored value is 45's (M13). Told |
| `syntax/ngspice_mod_idiv` | off | ngspice off, xyce off, vacask off | SPRack: r=2k%3 without braces is written {2k%3}, another number: ngspice reads 2k there |
| `tran/behavioural_capacitor` | off | ngspice off, xyce off | suite: ngspice divides a capacitor by formula by its temperature factor and multiplies a plain one; ours multiplies both (NL19), Xyce too. Told |
| `tran/gear_maxord6_ngspice` | off | ngspice right, xyce off | suite: the stored value is Gear 2's own damping of a tank without a loss at ngspice's steps: 0.341 V, ours 0.369, true 1. SPRack drops the maxord that ours refuses |
| `noise/device_bsim4_noise_rsh_nrd` | close | ngspice right, xyce off, vacask off | suite: a tolerance of 1e-9; 7e-9 off |
| `phasenoise/acphasenoise_rc_ngspice` | close | ngspice right, xyce off, vacask right | suite: the stored value has Boltzmann's constant of 2014, ours of 2019 |
| `stress/scaling_inverter_chain_4k` | close | ngspice close, xyce close, vacask close | steps: the supply's current between edges, 4% off; the others 1.7 to 2.7 tolerances as well |
| `tran/device_hfet_inverter` | close | ngspice close | steps: the current's spike on an edge of 5 ps, 1.4% off; ngspice 47 has the same |
| `hspice/value_modifier` | no answer | ngspice no answer, xyce no answer, vacask no answer | program: no scale= and max= of HSPICE behind a source by formula: refused |
| `sp/balanced_mixed_mode` | no answer | ngspice no answer, xyce no answer | program: no balanced port of two sources: refused |
| `tran/behavioural_inductor` | no answer | ngspice right, xyce no answer | program: no inductance that follows the circuit: refused |

## Worth timing: a proposal, nothing timed yet

Twenty circuits, all right or close in at least two programs at the suite's size. A size in bold has not been run yet: it needs one run in each program first.

| | Circuit | From | Size: the suite's; proposed | Programs |
|---|---|---|---|---|
| 1 | inverter chain, one edge runs through | `stress/scaling_inverter_chain_4k` | 8,000 MOS1, 50 ns; the same | 4 |
| 2 | inverters side by side, all switch at once | `stress/scaling_parallel_inverters_2000` | 4,000 MOS1; **20,000** | 4 |
| 3 | the chain of 1 with BSIM4 cards | the same script, another `.model` | none; **2,000 BSIM4** | 4 |
| 4 | ring of PSP103, VACASK's benchmark | `stress/vacask_ring` | 18 transistors, 1 us; **198, 100 ns** beside it | 4 |
| 5 | rectifier, VACASK's | `stress/vacask_graetz` | 4 diodes, a million steps | 4 |
| 6 | multiplier, VACASK's | `stress/vacask_mul` | 10 elements, 500,000 steps | 4 |
| 7 | RC under a pulse train, VACASK's | `stress/vacask_rc` | 2 elements, a million steps | 4 |
| 8 | RC ladder in time | `stress/scaling_rc_ladder_100k` | 100,000 nodes | 4 |
| 9 | resistor mesh, `.op` | `stress/scaling_resistor_grid_100x100` | 10,000 nodes; **90,000** | 4 |
| 10 | controlled sources, `.op` | `op/controlled_source_scaling` | 2,048 stages; **20,000** | 4 |
| 11 | amplifiers, `.ac` | `stress/sweep_opamp_wl_5000` | 25,000 MOS1, 91 frequencies | 4 |
| 12 | LC ladder, `.ac` | `ac/bench_medium_ladder_filter` | 20 sections; **10,000** | 4 |
| 13 | fan-out with coupling | `layout/fanout_tran` | 32 branches, 10,000 steps; **1,000** | 4 |
| 14 | idle diodes on a ladder | `tran/bench_bypass_idle_ladder` | 40 diodes; **4,000** | 4 |
| 15 | MOS2 amplifier | `tran/bench_ngspice_mosamp` | 28 transistors, 100,000 steps | 4 |
| 16 | bipolar adder | `tran/bench_tran_fourbitadder` | 1, of 446 elements; **32 side by side** | 4: Xyce and VACASK are off by 60 microvolts on a node at 0 V alone |
| 17 | noise of BSIM4 stages | `noise/device_bsim4_noise_ad_tnoimod0` | 1; **1,000** | 4 |
| 18 | lossy line over a long run | `tran/ltra_tran_long_run_past_8192` | 1 line, 25,000 steps | 3, not VACASK |
| 19 | harmonic balance of a rectifier | `hb/diode_rectifier_rc` | 32 harmonics; **256** | 3, not ngspice |
| 20 | lines side by side | `tran/txl_wide_batch_1000` | 1,000 lines | 2, ours and ngspice |

**Equal accuracy.** `reltol` does not mean the same in the four, so no time stands without its error.

1. A careful run of each program (`reltol` 1e-6, a tenth of the step's bound). Where the careful runs do not agree among themselves to a tenth of the error asked for, the models differ, each program is held to its own, and the table says so.
2. The loosest setting of each program whose rms error over the same few saved nodes is under 1e-3 of the swing; a second line at 1e-4. For `.op`, `.ac` and `.noise` the greatest relative error, 1e-6. These runs need no quiet machine.
3. The clock then runs at those settings alone: the four in turns, three turns, medians, the time and the error side by side, and the program's start by an empty deck taken off the small ones.
4. The same for all: ngspice's bound on a step, one core each, the same few nodes written (VACASK writes 2 GB of circuit 1 otherwise), KLU where there is a choice.

**How long, an estimate.** At the suite's sizes the eleven longest (1, 2, 4 to 9, 11, 15, 18) took 15 minutes together, once in each of the four, beside others' work and with the reading of the files in it. With the larger sizes
some 35 minutes a turn: **about an hour and three quarters for three turns at one accuracy, twice that for two,** in pieces under ten minutes. The eleven alone, at one accuracy: 45 minutes. Steps 1 and 2 are some three hours beside others' work.

**Decided by the lead, 27 December:** ngspice 47 is timed, as in the rest of the project, and 45 for circuit 4 alone, which the table marks; each circuit on one core first, then as each program does by itself on four; SPRack's faults are not
waited for. The clock runs after the final measurement, by a new helper.
