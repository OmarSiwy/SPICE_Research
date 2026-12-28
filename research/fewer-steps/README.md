# Fewer steps at the same error, by instructions (28 December 2026)

What is asked: how much of a transient's work is saved if a program is told an error and not a longest step, and whether anything better than ngspice's rule is worth building. The campaign judged this by iterations; since then an evaluation costs a tenth, and replay leaves out what rests.
`front.py` turns the built program's own knobs (7040abab, one thread) on 36 circuits of 12 kinds, 31 of 10 kinds judged. Nothing in `src/` was changed. Work is the loop's instructions, set-up and operating point taken off.

## The references, checked before any saving was read

Ours: a sixteenth of the longest step, tolerances a hundredth (a tenth on `logic_1k_rc`, where the program stops at a hundredth). Against ngspice 47's own careful run it lies within 1.6% of the error of the default run, `pulse_train` 2.8%; `clocktree`, `logic_1k_t50` and `logic_1k_rc` have none that keeps the same nodes.
Left out of every verdict, and named: `crystal_oscillator` (the two careful runs differ by 39% of what is judged), `load_switch` and `charge_pump` (15 and 11%, and no shorter step lowers their error), `lc_vco` and `colpitts` (at the defaults the phase is lost, rms 0.5: no error there is equal to another).

## The line, committed when the runs were made and their errors at the defaults known, but no saving read

Families: *cap*, the longest step times 4 to a quarter; *free*, no longest step, `trtol` 7 to 0.03; *charge*, no longest step and `chgtol` 1e-16, so that the test acts on a gate, `trtol` 70 to 0.2.
Work at equal error: a family's instructions at the error of the default run, read off its curve in logarithms; of the rms over all nodes and the worst node's, at the run's own points and along the lines between them, the reading that saves least counts.

1. *A free step at equal error* is worth a prototype if one family takes at most 0.85 of the default's work on the geometric mean over kinds, and no kind over 1.00.
2. *As a default* it needs one setting for all circuits with no circuit over 1.05 of the default's error: nothing may become less accurate than ngspice.
3. *As an option told an error* it needs that the error asked for is the error made, within a factor of 3 either way on nine circuits of ten.
Under 3% everywhere closes an idea.

## The bounds ([front.txt](logs/front.txt), 660 runs)

- **Line 1 is missed.** Without a longest step the default's error costs at least 1.14 of its work on the mean over kinds, 1.13 with `chgtol` 1e-16, where 0.85 was asked: logic 1.34, wires 1.52, ring 1.46, FinFETs 1.90, the layout 1.51. Less only for amplifiers 0.58, memory 0.73, sampler 0.87. The first reading said 0.25 for amplifiers: twelve curves ended above the default's error and were read as if they had reached it; seven tighter settings closed all but `filter_bank_1k`'s, `opamp_loop`'s and `opamp_two_stage`'s.
- **Line 2 is missed** by every single setting. The mildest that saves anything, `trtol` 0.3 without a longest step, saves 2% and is over 1.05 of the error on 19 of 31; `trtol` 1 saves 25% and is over on 22, the longest step doubled 29% and 28.
- **Line 3 is missed.** At one setting the errors made spread over two orders of magnitude; at best 18 of 31 circuits lie within 3 times the median. ngspice's knobs cannot be told an error.
- **What an asked error would save, the best knob of each circuit known beforehand:** 0.73 of the default's work at 1% rms, 0.84 at 0.5%, 0.98 at 0.1%, 1.74 at 0.01%. Three of four amplifiers 0.12 to 0.23 at 0.1%, the fourth, `chain_analog`, 2.02; chains, trees and wires 0.23 to 0.47 at 1%; circuits that are over it today cost more.
- **The clock tree that began this:** with no longest step at all 52 points for 265, 0.21 of the work, at 33 to 63 times the error; at equal error 0.95.
- **What holds the steps,** mean of 31: the longest length 56%, the growth behind a corner 24%, a corner ahead 12%, the truncation test 8%. On logic with many edges and on the layout corners hold 70 to 97%.
- **Refused steps, not looked for.** Of the 103 transients of the coverage table that end (held-out ones not opened) 18 refuse over 5% of the steps they try and 10 over 10%: `soi_ring` 34%, `pchip` 23%, `ecl_chain_1k` 21%, `g1310` 20%, `mux8`, `smult20` 19%. ngspice's rule takes the whole of its bound as the next step. Half the longest step on `soi_ring` has no refusal, 0.72 of the work and 0.61 of the error.

## The second line, committed before the patch is built

Two trials behind a patch of the core that stays a patch (`trial.patch`), at one thread, by instructions, each at five tolerances from 0.999 to 1.001 and averaged.

**A margin.** An accepted step held by the truncation test is followed by `safe` times the bound, not the whole; what is accepted does not change. `safe` 0.95, 0.9, 0.8, 0.7, one for all circuits. Judged on the 31 circuits and on those of the table that refuse over 5%.
Worth building as the default if at one `safe`: the circuits that refuse over 5% take at most 0.90 of the work on the geometric mean; no circuit over 1.03 of its work; none over 1.02 of its rms error at its own points or along the lines.

**A known grid,** the bound of every estimator and controller. The engine is given its points beforehand, spread so that each step makes the same error by the third derivative of the careful run, corners landed on, at several counts of points. If at the default's error it saves under 1.2 times on the mean over kinds, no better estimate and no better controller is worth a line, and Soderlind's filters, embedded pairs and a global goal are closed with that number for the trapezoid.
