# The conformance suite as SPRack Python, and a bench of four programs

Not begun. The owner's order of 25 December 2026: after the paper the netlists of Scouren/Conformance-Suite become SPRack Python, which is written into
any dialect, and circuit-spice runs against ngspice, Xyce and VACASK. This page is what stood on 26 December, by `sprack`.

**What stands**
- SPRack with the dialect `espice`: OmarSiwy/SPRack, branch `espice-dialect`, held to circuit-spice ad266708.
- `sprack.to_python` turns a netlist into a script; `tests/suite.py run --scripts DIR` writes one for each deck and runs every deck by way of its script.
- 951 decks, 872 of them meant to run: 781 in ngspice's language, 90 in HSPICE's, one in Spectre's. **All 872 become Python that runs, and the Python writes the netlist of the direct
  translation**, so by way of Python nothing is lost (`dry.py`, 26 December). A script has 11 lines in the middle, nine in ten have under 24.
- Without an error for ngspice 793, ESpice 538, Xyce 469, VACASK 416; all four take 380; ngspice, ESpice and Xyce 449; ngspice, ESpice and VACASK 406. The 793 are too kind: a line that no
  rule reads goes back to its own dialect as it stood, and ngspice refuses it.
- What stops the others, by the decks each kind of reason stands in, and in brackets where it stands alone:

| | ESpice | Xyce | VACASK |
|---|---|---|---|
| a line its dialect does not read: commercial analyses in ngspice's language (`.hb`, `.pss`, `.mc`, `.dcmatch`, `.envelope`) | 162 (156) | 162 (156) | 162 (156) |
| Verilog-A by `.hdl` in ngspice's language | 42 (41) | 42 (0) | 42 (41) |
| the program has no such analysis | 55 (38) | 95 (56) | 91 (55) |
| several analyses in one netlist | 1 (1) | 6 (3) | 4 (2) |
| no such device or model | 30 (20) | 108 (48) | 86 (74) |
| a parameter or an option | 36 (29) | 40 (25) | 33 (19) |
| a source's word: a port, distortion, a shape | 7 (5) | 21 (3) | 49 (26) |
| a measurement | 20 (4) | 19 (4) | 26 (9) |

- 663 decks are read whole by their own dialect, 773 by that, `espice` or `hspice`, whichever knows the lines: the suite's ngspice decks with `.hb` or `.mc` are ESpice's language. Read so, 627
  reach ESpice, 488 Xyce and 456 VACASK, but all four take 381, for the analyses gained are those that ngspice has not.
- 99 decks no dialect reads whole: 41 for `.hdl`, the others for `.envelope`, `.hbosc`, `.stb`, `.qpss`, `.matex` and the like, which none of the four programs has as a card.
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
