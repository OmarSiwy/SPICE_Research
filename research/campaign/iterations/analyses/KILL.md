# Kill lines of the ideas outside the transient, written before the first run

`periodic.py`: harmonic balance as `src/analysis/periodic/balance.zig` does it (collocation, `2K + 1` samples, GMRES to `reltol` of the
Newton residual, the period's mean `G + jkwC` as preconditioner) and shooting, on circuits of smooth MOS transistors.
`decks.py`: decks on ngspice with BSIM4.

| Idea | Killed if |
|---|---|
| D-P4b | the preconditioner with the frequency column and phase row takes under 1.3x fewer GMRES iterations a Newton step, summed over an LC oscillator and rings of 3 and 9 at 8, 16 and 32 harmonics |
| D-P6c | complex GMRES takes under 1.3x fewer iterations than GMRES on the real system of twice the size, same preconditioner and tolerance, summed over the periodic small-signal systems of the same circuits and a driven mixer at 10 offsets |
| RQ-39 | the share of unknowns behind devices (over or under 10%) names the wrong solver on one of six circuits: filters, amplifiers and a switch, each driven by a sine and by sharp pulses. The right one takes fewer device evaluations for 0.1% of the output's swing |
| Y3c | under 1.15x fewer Newton iterations a slow step on a converter's envelope, against no predictor |
| Y3b | the amplitude read from `a^-2` after 10 cycles of growth is over 10% off, on a cross-coupled LC oscillator in ngspice with BSIM4 |
| D-K6c | ngspice solves a floating gate and an unconnected node by its own rule (then its rule is the one to follow), or refuses both |
