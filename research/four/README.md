# The conformance suite in four programs

The owner's order of 25 December 2026; done on the 27th. The circuits of Scouren/Conformance-Suite (4877a5c) as SPRack Python, from each script the netlist of circuit-spice, ngspice, Xyce and VACASK, each run once and judged by the
answer the suite stores. **No clock has run.** The bench that times the four stands ready at the end.

**What it says.** 1,037 decks are meant to run. Of those SPRack writes for a program, right are: circuit-spice 673 of 710, ngspice 633 of 687, Xyce 456 of 542, VACASK 439 of 500. 339 are right in all
four, 626 in at least two. The suite was made for ESpice, with ngspice as its oracle for the most part, so these shares are no ranking: 222 answers are not right, and 38 of them are SPRack's netlist, 44 a stored
value that is one release's own rule or tolerance. Of the suite's 16 `stress` circuits 14 are right in all four;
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
- **ngspice 47 is the one judged and timed,** as in the rest of the project. Its build here has neither XSPICE nor OSDI. Four decks need them and ran in ngspice 45: `hspice/behavioural_sources` (`poly`),
  `hspice/gshunt` and `op/option_rshunt_ngspice` (`rshunt`), `stress/vacask_ring` (PSP103).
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

**Why a netlist is missing** (the first reason of each deck; all of them in `table.tsv`)

| | circuit-spice | ngspice | Xyce | VACASK |
|---|---|---|---|---|
| the program has no such analysis | 57 | 135 | 139 | 139 |
| a line that SPRack reads in no dialect: 42 `.hdl`, 13 `.hb` of several tones, `.envelope`, `.stb`, `.matex` and the like | 113 | 113 | 113 | 113 |
| a parameter, an option, another statement | 100 | 83 | 110 | 80 |
| no such device or model | 27 | 8 | 80 | 106 |
| a source's word: a port, distortion, a shape | 16 | 1 | 26 | 57 |
| a function in a formula | 10 | 9 | 10 | 20 |
| a measurement | 4 | 1 | 8 | 22 |
| several analyses in one netlist | 0 | 0 | 9 | 0 |

**Not comparable, 16:** the six `disto` decks whose stored table is ESpice's own form, which ngspice does not print; `.fft` in Xyce, which writes it to a file this judge does not read (4); Monte Carlo, whose
draws are random (3), and a deck of random values in ngspice (1); two where ngspice is itself the only oracle. Never compared: the total of a noise over the band, where each program has a rule of its own between the points.

## Why an answer is not right

Each cell: close / off / no answer

| | circuit-spice | ngspice | xyce | vacask |
|---|---|---|---|---|
| SPRack | 0 / 1 / 0 | 0 / 6 / 2 | 0 / 8 / 6 | 0 / 11 / 4 |
| constants | 0 / 0 / 0 | 0 / 0 / 0 | 13 / 6 / 0 | 0 / 0 / 0 |
| model | 0 / 0 / 0 | 2 / 4 / 0 | 1 / 9 / 0 | 1 / 10 / 1 |
| open | 1 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| program | 0 / 0 / 13 | 0 / 8 / 19 | 0 / 13 / 8 | 0 / 0 / 11 |
| suite | 5 / 13 / 0 | 1 / 0 / 0 | 2 / 11 / 0 | 3 / 9 / 0 |
| tolerance | 2 / 0 / 0 | 2 / 1 / 0 | 3 / 1 / 0 | 10 / 1 / 0 |

- **SPRack**: the netlist is not the circuit, or not as the program needs it. **constants**: Xyce computes with k and q of 1973, measured on a diode and a resistor: 6.6e-4 on a current at 0.6 V, 1.9e-5 on a
  noise density. **model**: another version or law of a transistor. **program**: a limit or a fault of the program. **tolerance**: its error of a step or of Newton at reltol 1e-3, or too few harmonics.
  **suite**: the stored value is a rule, a constant, a step or a tolerance of one program, not the circuit's. **open**: no cause found.
- **How sure.** The first judge had never looked at a current in Xyce or VACASK, had taken a sweep of a parameter for an operating point and the second of two `.tf` for the first; with that mended there are more
  differences, and they are real. Each kind of Xyce's and VACASK's was then looked at by a run of its own: the deck in ngspice 44.2, 45 and 47, or the program's netlist changed by one word. What that word is stands in `causes.tsv`.
  None was read from another program's source.
- **Twenty of the `right`, drawn at random** (7 Xyce, 7 VACASK, 3 ngspice, 3 ours), were read by eye beside the stored numbers: all twenty are right, and every stored column was compared but for the total of a noise in one.
- **ngspice's slopes, checked in ngspice.** Its `.ac` gain is not the slope of its own `.dc` curve: 0.0774 against 0.0865 S with IRB, 0.0917 against 0.0981 with RBM, 0.02709 against 0.02734 with VTL. Ours and VACASK's are the slope.

**What SPRack writes badly** (its author's, not mended here)

| Program | What | Decks |
|---|---|---|
| all four | an unbraced `r=2k%3` becomes `{2k%3}`, another number | `syntax/ngspice_mod_idiv` |
| all four | a transistor's level that ngspice has not (`level=1040`, our PSP103) is taken for level 1 without a word; `write.py` reads that deck as ours instead | `stress/vacask_ring` |
| ngspice 47 | SFFM in the order of 44 and 45; 47 reads the third number as the carrier | 4 |
| Xyce, VACASK | a VBIC of three nodes leaves its substrate and its temperature node open; in Xyce it needs level 12 | 5 |
| Xyce | `vt0` of a MESFET, which is `vto` there; a JFET of level 2, another model there, where level 1 is right; LAMBDA of a MOS6, which Xyce reads only beside LAMBDA0 | 4 |
| Xyce | `.dc V1` beside a parameter `v1`, which Xyce sweeps too; `td=` of a PWL, before which Xyce stands at 0 | 2 |
| Xyce, VACASK | `tc1=` behind a B source and `ac=1` go through as they stood | 4 |
| VACASK | the small signal of `.pac` as `mag=`, which has no effect there; it wants `spur=` and `smag=` | 5 |
| VACASK | a `.nodeset` node by node does not hold; as a difference, `{"q", "qb", 5}`, it does | 2 |
| VACASK | the words of a longer `.hb` line among its harmonics | `hb/kinduc_pair` |
| others | `.alter`, HSPICE's `scale=`, a capacitor's value before its model's name, an `ic=` on an O line, `.print noise` | 7 |

**Faults of ngspice 47 that 44.2 and 45 have not,** each silent but the third: a capacitor by formula with `m=` gives 49,746 V for 0.54 (`tran/behavioural_capacitor`); the slope of `x^y`, y a voltage, has the wrong sign at a negative x
(`multi_analysis/bsource_power_ngspice`); gf180's MIM capacitor stops the reader. Its coupled lines (`cpl`, `txl`) differ from 45's too, by the same bytes in
every run. Whoever takes 47 for an oracle should know them.

**`tran/behavioural_capacitor`, by hand.** 2 nC flow into two capacitors of 1n(1 + 0.5 v) side by side, at 100 degrees over the nominal with tc1 = 0.001. With Q = s C0 (v + v^2/4) the node ends at 0.763 V where the
capacitance is multiplied by 1.1 (s = 2.2), as the manual has it and as circuit-spice and Xyce say, at 0.898 V where it is divided by it (s = 1.818), as 44.2 and 45 do, and nowhere at 66,000 V: that is 47's fault, and `m=2` alone brings it out.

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
| `stress/scaling_inverter_chain_4k` | close | ngspice close, xyce close, vacask close | tolerance: the supply's current between edges, 4% off; the others 1.7 to 2.7 tolerances as well |
| `tran/device_hfet_inverter` | close | ngspice close | tolerance: the current's spike on an edge of 5 ps, 1.4% off; ngspice 47 has the same |
| `hspice/value_modifier` | no answer | ngspice no answer, xyce no answer, vacask no answer | program: no scale= and max= of HSPICE behind a source by formula: refused |
| `sp/balanced_mixed_mode` | no answer | ngspice no answer, xyce no answer | program: no balanced port of two sources: refused |
| `tran/behavioural_inductor` | no answer | ngspice right, xyce no answer | program: no inductance that follows the circuit: refused |

## The bench: `bench.py`, ready, not run

```sh
export NGSPICE=<47, serial> NGSPICE_OMP=<47, OpenMP>       # beside the exports above; FOUR_BENCH=<folder> for netlists and careful answers
python3 bench.py list                                      # eight circuits and their sizes
python3 bench.py check                                     # the circuits written with a number are the suite's own, device by device, at its 13 sizes
python3 bench.py chain 4000 equal=1e-2                     # one command: netlists, careful runs, then three turns under timed.sh on one core and three as each does by itself
python3 bench.py chain 4000 equal=1e-2 ready               # all but the clock, beside others' work
```

On this machine `spice-work/four-runs/bench.sh chain 4000 equal=1e-2` sets the exports first, with circuit-spice bd40fd90 unless SPRACK_CIRCUIT_SPICE names another.
`timed.sh` stops everybody's jobs for the second half (`all`), under five minutes a turn. A line that ran ALONE goes to `bench.tsv`; one that stayed DISTURBED three times is printed and not kept.

| Circuit | Sizes (in bold not the suite's) | What it asks |
|---|---|---|
| `ladder` | 1,000, **10,000**, 100,000 sections of RC, `.tran` | a sparse solve and stamping, linear |
| `grid` | 32, 100, **300** nodes a side, `.op` | the ordering and the factor's fill |
| `chain` | 256, **1,000**, 4,000 inverters, MOS1, `.tran` | models and Newton along a wave |
| `parallel` | 100, 2,000, **10,000** inverters, MOS1, `.tran` | models alone, and threads |
| `opamps` | 200, **1,000**, 5,000 amplifiers, MOS1, `.ac` | complex solves |
| `rc`, `graetz`, `mul` | a million steps, `mul` 500,000 (short trials: 10,000 to 20,000) | the cost of one small step; VACASK's own circuits |

Left out: `vacask_ring`, for 47 as built here has no OSDI and a ring wants its period compared; `bench_tran_fourbitadder`. No circuit here has BSIM4: the suite has none of size.

**Tried once, without a clock.** Every family at its smallest size, `ladder` 10,000, `grid` 300 and `opamps` 1,000 went through all of it; `chain` 1,000 and `parallel` 10,000 through the careful runs. The part that calls `timed.sh` was tried with a stand-in for it, never with the real one. All four
programs end everywhere, but that ngspice's own solver needs over two minutes for `grid` 300 (KLU three seconds), where the bench gives a program 120 s a turn and then leaves it out. The errors do not hang on the machine, so they count:

| rms error over the swing, worst node, at reltol 1e-3 | circuit-spice | ngspice | Xyce | VACASK |
|---|---|---|---|---|
| `ladder` 1,000 and 10,000 | 8.6e-4 | 8.6e-4 | 4.9e-4, 9.7e-4 | 2.3e-3 |
| `chain` 256 | **0.14** | **0.14** | 0.015 | 0.020 |
| `parallel` 100 | 5.5e-3 | 5.5e-3 | 2.8e-4 | 2.3e-3 |
| `rc` 10,000 steps | 3.0e-6 | 3.0e-6 | 4.0e-7 | 2.7e-5 |
| `graetz` 20,000 steps | 1.2e-7 | 1.2e-7 | 1.1e-7 | 1.0e-6 |
| `mul` 10,000 steps | 9.6e-6 | 9.6e-6 | 9.5e-6 | 1.2e-5 |
| `grid`, `opamps` | under 1e-12 | the same | the same | the same |

- **One reltol is not one accuracy, and here it flatters us.** On the chain circuit-spice and ngspice are nine times further off than Xyce and seven times further than VACASK, for each stage adds its delay's error to the next. For 1%
  they need reltol 1e-5, Xyce and VACASK 3e-4. On `parallel`, for 0.1%: 3e-5, Xyce 1e-3, VACASK 1e-4. **So take `equal=`**, 1e-2 and 1e-3; a table at one reltol would claim for us a lead that is partly error.
- The careful runs of the four agree to 3e-4 or better but on the chain. There Xyce and VACASK agree to 1e-4, and circuit-spice and ngspice, one answer, stand 1.6e-3 from both: ours is the less exact one, and its error against
  itself is told too small by that much. So on the chain ask for 1e-2 and not for 1e-3. On `rc` they were held to the exact solution: ngspice and ours 1.9e-7, Xyce 5e-9, VACASK 1.7e-5.
- `graetz` has no careful run at a tighter reltol: ngspice and Xyce stop ("timestep too small"), and ours at abstol 1e-15 as well, loudly. Its careful run divides the step alone.

**How long, an estimate** from the trials, scaled by size: some 8 minutes for one turn of the eight largest on one core, as much again by themselves; three turns of both 50 minutes, all sizes about an hour, at a tighter `equal=` up to two.
The careful runs come before it, beside others' work. Done and kept in `spice-work/four-bench` (369 MB) are the smallest sizes, `ladder` 10,000, `grid` 300, `opamps` 1,000, `chain` 1,000 (Xyce 499 s, VACASK 823 s) and `parallel` 10,000 (Xyce 948 s).
Missing are the suite's larger sizes: about an hour for `chain` 4,000, some minutes each for the rest; `ready` makes them.

**Decided by the lead, 27 December:** the clock runs at `equal=1e-2`, and at 1e-3 where the careful runs allow it; the table at one reltol is not published without the errors beside it. ngspice 47 is timed, as in the rest of the project, and 45
only where a circuit needs OSDI, marked so. Each circuit on one core first, then as each program does by itself. SPRack's faults are not waited for. It comes after the final measurement, by a new helper.
