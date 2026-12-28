# Fewer steps at the same error, by instructions (28 December 2026)

What is asked: how much of a transient's work is saved if a program is told an error and not a longest step, and whether anything better than ngspice's rule is worth building. The campaign judged this by iterations; since then an evaluation costs a tenth, and replay leaves out what rests.
`front.py` turns the built program's own knobs (7040abab, one thread) on 36 circuits of 13 kinds. Nothing in `src/` was changed. Work is the loop's instructions, set-up and operating point taken off.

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
