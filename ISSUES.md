# Issues

Faults that are known and not ours to mend, or not mended yet. What the research tried and why stands in `docs/research/INDEX.md`; what is open in our own code in `HANDOFF.md`.

## OpenVAF-reloaded loses a term of a formula

`c*(k*x + y)` gives 0 where `c*k` is 1 and `y` is 0, or may be 0 on one way through the text. Not reported to its makers (the owner, 27 December 2026).

- **Smallest text:** `b = 0.0; I(p, n) <+ 0.5 * (2.0 * a + b);` gives 0 in place of `a`. A module of 17 lines that shows it, and what does and does not bring it out:
  `research/rivals/openvaf_zero_term.txt`.
- **Seen in** openvaf-r as it comes with VACASK b2c1551 and in 24.0.2 and 24.0.2mob as Nix packages them, at every level of optimization.
- **Whom it touches:** nobody who runs `circuit-spice`, for VerA translates our models and reads the line right. It touches our judges: ngspice loads our `.va` files through openvaf-r. The
  construct stands in three of the 47 files that it takes, HiSIM2, HiSIM_HV and HiSIM_SOI, and no fixture is judged by one of those.
- **What to do:** where openvaf-r and VerA agree, all is well. Where they part, work out the line by hand first. Written the other way round, `(2.0 * a + b) / 2.0`, both read it right.
