# Lines of the three experiments, committed before their first run (23 December 2026)

Circuits: `logic_10k`, `sram_10k`, `digital_pll_use`, and `islands` (islands.py): six blocks of random logic behind supply resistors, of which one switches at a time.

**A. Slices from bits** (`ideas/r7a-forget.cpp`). ngspice's run is cut at a quarter, a half and three quarters of its length. From each cut a second run starts on the same grid, its charges at rest, from (bits) every node moved to its nearer rail, and (late) the state of five steps earlier. Distance to the first run, worst node and rms over nodes, step by step.
With 16 slices of a run of length L a slice is L/16 and its warm-up F, the time after which the distance is under ngspice's own error (rms); 16 cores then give L / (L/16 + F).
Dead if from bits F is over L/16 on both `digital_pll_use` and `islands` at two of the three cuts: under 8x on 16 cores is no better than parts in space. If `late` passes where `bits` fails, only a scout with phases can save it, and that is said.

**B. The big step for all, small ones where an edge runs** (`clocks.py`, on ngspice's waveforms). For every node and every aligned stretch of 2, 4, 8, 16, 32 steps: may the points inside be dropped and read off the parabola through the stretch's ends and middle (off a line for 2) to within `tau`? The longest stretch that holds, its parts holding too, is the node's own step. A transistor's step is the shortest of its terminals'; a row's the shortest of its own and of the nodes it hangs on.
Dead if, with `tau` = 0.1 mV, rows and transistors together take over a third of today's node-steps and device-steps on `digital_pll_use`, or over a half on `islands`: borders, interpolation and repayment cost as much again, and 1.5x is not worth a new time loop. `tau` = 1 mV and 0.01 mV are printed beside it. This is a bound by the answer: no error of a real run is in it.

**C. Eight steps in a vector, on one core** (`combined.py`, rows at-once-W8-budget-held and A-thin; price in `lanes.py`). The window's rounds, lanes, evaluations and applications, with ngspice's grid, added error in class.
Price, from A's measured parts: evaluation by count; assembly, bound, test and publishing by lanes, eight lanes of one transistor side by side at a third of eight single visits (a guess on the good side: its cells are read once); the solve by applications, each eight sweeps at the 0.28 measured for eight right sides (9.5 us for 33.5).
Dead if the price is over 0.7 of A's loop on `digital_pll_use`.

**Changed before the runs that count, 23 December.** `clocks.py` was tried at home on ngspice's own points of `digital_pll` (the old deck), `logic_10k` and `sram_10k`: those points carry what Newton's test leaves, up to 1.2 mV, so a stretch may fail by noise and not by the waveform. The runs that count read the points with ce-publish (Newton's error under some uV), on the same grid. The line stands.

**A's first run is void, 23 December.** Two faults of ours: the upper rail was read from the highest overshoot, 60 mV over the supply, and one step of backward Euler left the start's jump ringing in every stiff node until the next corner (all nodes off by over 1 mV for 45 steps, then all well at once). Repeated with the supply's own voltage and ten damped steps; the line stands.

**B passed (0.22 to 0.23 on `digital_pll_use`, 0.22 to 0.28 on `islands`), so a second line, before its run.** The lengths were known beforehand there. With the longest stretch tried first, every failed try paid for, and its halves tried after it (`tried` in `clocks.py`; the worst rule a program would use): dead if rows and transistors at 0.1 mV are over a third on `digital_pll_use` or over a half on `islands`.

**Second line, first answer (at home, `islands`, ngspice's points): rows 0.59, transistors 0.44, together 0.52: dead by it.** Trying from the top every time wastes what is saved. Third rule, written before it was run on any circuit: a row begins each block of 32 steps one level above where it ended the last (`followed`), failed tries paid for. Same limits; if it fails them on either circuit, B needs somebody who knows the lengths beforehand (the calendar of the sources, a scout) and is dead as a rule of its own.

**Third rule's answer: 0.37 on `digital_pll_use` (0.333 allowed), 0.39 on `islands`: dead on the layout, by a tenth. "Longest first" 0.44 and 0.53: dead.** One more rule, the last, written before its run on any circuit: the big step over 32 is paid for by all, and the bend it shows names the length (`told` in `clocks.py`, constants 4 and 8 fixed here). Same limits, 0.1 mV. The bend is read off the true points, not off a coarse run's own: passing is necessary and not enough.

**Its answer: 0.38 on `digital_pll_use`, 0.48 on `islands`; 27% of the lengths it names on the layout are too long. Dead at 0.1 mV.** No further rule is tried on these points. At 1 mV all three pass (0.17 to 0.18), and which of the two is right only a run with an error can say.

**C's answer:** 1,956 of 2,785 ms on `digital_pll_use`, 0.702 where 0.70 was allowed: dead. **A's, repeated: dead** on both circuits at every cut. Times of the runs: A and B's last form at home (counts), B's earlier forms and C on runners; the logs hold B's last form, which prints all the others.
