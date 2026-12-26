# The conformance suite as SPRack Python, and a bench of four programs

Not begun. The owner's order of 25 December 2026: after the paper the netlists of Scouren/Conformance-Suite become SPRack Python, which is written into
any dialect, and circuit-spice runs against ngspice, Xyce and VACASK. This page is what stood on 26 December, by `sprack`.

**What stands**
- SPRack with the dialect `espice`: OmarSiwy/SPRack, branch `espice-dialect`, 19af886, held to circuit-spice a866d301.
- `sprack.to_python` turns a netlist into a script; `tests/suite.py run --scripts DIR` writes one for each deck and runs every deck by way of its script.
- 951 decks, 872 of them meant to run. By translation alone, without an error: ngspice 793, ESpice 538, Xyce 469, VACASK 416; all four take 380; ngspice, ESpice
  and Xyce 449; ngspice, ESpice and VACASK 406.
- Answers of ESpice against ngspice: 528 decks run in both, 508 the same to 0.1%, each of the other 20 with its reason.
- The programs, in this machine's nix store: Xyce 7.10.0 `ycm9h9v6gwsd5idc9nc8ywxl6kpxalr7-xyce-7.10.0`, with the tool for Verilog-A plugins; VACASK b2c1551
  `zms9qy7gjnvlnwbbmhfq4x70v09pv3nz-vacask-b2c1551` (the other path of that name dies of an illegal instruction here). Nine decks have run in each.

**What is missing**
1. A clock. Nothing in SPRack times a run, and `suite.py` runs many decks at once: write each netlist first, then time the program alone, one at a time.
2. Circuits large enough. Most of the 380 are small (68 `ac`, 67 `dc`, 51 `op`, 34 `noise`), where the clock sees the program start. The 16 of `stress` and circuits
   that can be scaled are the ones to time.
3. Equal accuracy. `reltol` does not mean the same in the four: each needs its error against a fine run beside its time.
4. One analysis a netlist for Xyce, which SPRack refuses otherwise.
5. A full run of the suite in Xyce and VACASK before their times are believed; ESpice's first showed 36 silent differences, most of them the script's.

**For the owner:** which ngspice (44.2, 45, 47); one thread each or what each does by itself; whether the bench stands in SPRack or here.

`four.py`, `corpus7.py` and `lacks.py` are `sprack`'s scripts as they stood: one deck in four programs, the corpus by way of SPRack in two readings, and what the engine
lacks by reason. They name folders of that day.
