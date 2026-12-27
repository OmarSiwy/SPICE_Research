# The conformance suite as SPRack Python, in four programs

The owner's order of 25 December 2026, begun on the 27th: each netlist of Scouren/Conformance-Suite as a Python script of SPRack's, and from the script the netlists of
circuit-spice, ngspice, Xyce and VACASK, so that the four can be timed on the same circuits. The files are written and each program has run them once. **No clock yet.**

- `write.py` writes `spice-work/four`: a script a deck, the netlists, `table.tsv` with why one is missing. Under three minutes. `python3 ac/bench_medium_ladder_filter.py xyce` prints one.
- `run.py` runs each program once over its netlists and judges the answers: `spice-work/four/results.tsv`. Some 15 minutes on six processes. What `right` means stands in its head.
- Suite 4877a5c (21 December 2026; 1,037 decks that are meant to run), SPRack's dialect `espice` at 42e1214, circuit-spice bd40fd90, ngspice 47, Xyce 7.10.0, VACASK b2c1551.

**Written, and right**

| | circuit-spice | ngspice | Xyce | VACASK |
|---|---|---|---|---|
| netlists written without an error, of 1,037 | 710 | 687 | 542 | 500 |
| right: within the deck's own tolerance of the value the suite stores | 639 | 589 | 437 | 425 |
| right against ngspice's run, where nothing stored can be compared | 15 | (51 are that run) | 35 | 21 |
| up to ten tolerances off | 8 | 4 | 9 | 8 |
| farther off | 16 | 20 | 31 | 20 |
| random numbers in the deck, not judged | 0 | 1 | 2 | 0 |
| does not end | 13 | 22 | 15 | 18 |
| ends, nothing to compare | 19 | 0 | 13 | 8 |

All four take 409 decks and are right in 358 of them. circuit-spice, ngspice and Xyce are right together in 410, circuit-spice, ngspice and VACASK in 395. A time counts only there.
`run.py results.tsv` prints the same by kind of analysis.

**Why a netlist is missing** (the first reason of each deck)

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

**Silent differences:** 28 answers are off where SPRack warned of nothing. Two are SPRack's to mend, `dc/param_source_collision` in Xyce and `syntax/ngspice_mod_idiv` in ngspice.

| Program | Deck | Cause |
|---|---|---|
| ngspice, 19 | `ac/hicum2_collapsed_resistors`, `dc/device_vbic_forced_output`, `dc/diode_area_sidewall`, `hspice/gshunt_ngspice`, `multi_analysis/bsource_power_ngspice`, `multi_analysis/device_vbic_ce_amp`, `noise/ngspice_vdmos_cs`, `noise/ngspice_vdmos_theta`, `op/option_rshunt_ngspice`, `op/vdmos_breakdown_m`, `stress/scaling_inverter_chain_4k`, `stress/vacask_ring`, `tran/bench_tran_sffm_source`, `tran/device_hfet_inverter`, `tran/jitter_sffm`, `tran/source_pulse_zero_edges_ngspice` | ngspice 47 itself: the original deck gives the same numbers there. The stored ones are of 44.2, 45, VACASK or a formula. In `jitter_sffm`, `source_pulse_zero_edges` and `bsource_power` 47 says otherwise than 45, seen by running both. This build has no XSPICE, without which `rshunt` does nothing |
| | `tran/bench_tline_cpl3_4_line`, `tran/bench_tline_txl2_3_line` | ngspice 47 gives other line currents each time it runs the same deck |
| | `multi_analysis/bench_sens_diffpair` | `run.py`: two `.tf` in one deck, of which it keeps the first. circuit-spice is off by the same |
| ngspice, 1 | `syntax/ngspice_mod_idiv` | SPRack: ngspice reads `r=2k%3` as 2k, SPRack as 2000 modulo 3. circuit-spice gets the same, with a warning |
| Xyce, 3 | `dc/param_source_collision` | SPRack: `.dc V1` beside `.param v1` sweeps the parameter in Xyce. One of the two needs another name |
| | `ac/device_tline_delay` | Xyce: its T line has no delay in `.ac` at all (0.5 at every frequency for a line of 1 ns, by hand `0.5 exp(-j w td)`). SPRack should warn |
| | `sp/two_port_yz` | the digits Xyce prints: 2 tolerances of 1e-9 |
| circuit-spice, 4 | `noise/behavioural_resistor_noiseless` | `r='1000+0*v(out)'` is a plain resistor here and makes noise; in ngspice any formula of the circuit makes none |
| | `tf/tiny_input_conductance` | ngspice writes 1e20 for anything larger; here it is 1e30 |
| | `tran/behavioural_capacitor` | not looked into: ngspice 47 says 66,000 V, circuit-spice and Xyce 0.76 V |
| | `phasenoise/acphasenoise_rc_ngspice` | 1.7 tolerances, equal to six digits |
| VACASK, 1 | `pss/rc_slow_settling` | 1.6 tolerances |

Of circuit-spice's differences that SPRack did warn of, six were read directly as well: the same bytes, so they are the engine's own, and `../frontend/verdicts.tsv` has the reason of each.
The warned differences of Xyce and VACASK were counted and not looked into.

**Worth timing: a proposal**

15 of the 16 decks of `stress` are right in ngspice and Xyce or nearly so, 14 in all four. The other decks end in the time a program takes to start. The clock comes behind the final measurement.

| Family | Sizes that stand | To add | What it asks |
|---|---|---|---|
| RC ladder, `.tran` | 1,000 and 100,000 sections | 10,000 | a sparse solve and stamping, linear |
| resistor grid, `.op` | 32 x 32 and 100 x 100 | 300 x 300 | the ordering and the factor's fill |
| inverter chain, MOS1, `.tran` | 256 and 4,000 | 1,000 | models and Newton along a wave |
| inverters side by side, `.tran` | 100 and 2,000 | 10,000 | models alone, and threads |
| op-amps of many widths, `.ac` | 200 and 5,000 | 1,000 | complex solves |
| VACASK's own: `rc`, `graetz`, `mul` | one each, a million steps | | the cost of one small step |
| `tran/bench_tran_fourbitadder` | 1 | 16 and 64 in a row | bipolar logic; Xyce and VACASK are still off here, so first why |

- Not `vacask_ring`: at default accuracy each program's ring runs away from the stored one. A ring needs its period compared, not its volts.
- `scaling_inverter_chain_4k` makes a file of 2 GB in VACASK, which `run.py` does not read: name the nodes to keep.
- Take only sizes that need 1 to 60 s in the slowest program, one program at a time, one thread each and then as each does by itself.
- Equal accuracy: `reltol` is not the same thing in the four. Each needs its error against a fine run of its own beside its time.

**For the owner:** which ngspice is to be timed (44.2 and 45 have XSPICE, the build of 47 here has not), and whether the bench stands in SPRack or here.
