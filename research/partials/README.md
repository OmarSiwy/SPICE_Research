# Are a model's partials the slopes of its currents, on cards that switch its physics on?

24 December 2026. MOS level 1 had a body slope that was no slope, and no test saw it: a default card has `gamma` 0 (request 67). The
question here: which other model hides one behind its default card, and would the suite see it.

## The three models that leave a slope out on purpose

`hfet1`, `hfet2` and `mesa` stage their gate capacitances without the capacitance's own slope, by a mark in the file (`vera_nodiff`), as
ngspice's C does. The answers are right, and so is a small signal, for at the point a model remembers that slope has nothing to act on.
Newton's method is what gets a direction that is not the slope. M13 says a partial is the slope of its current, but here the slope can turn
negative on a wide step, where the capacitance never does, so taking the mark out may cost iterations.

*The line, written before the change is run.* Five circuits: a ring of 11 and a chain of 10 MESFET inverters (`mesa`), a chain of 10 of
`hfet1`, a chain of 10 and a ring of 11 of `hfet2`. Without the marks:
- Newton's iterations over the five together at most those of before, and on none over 1.05 times.
- Steps, taken and refused, within 2% on each; every run ends.
- The rms error against a run at `reltol` 1e-6 at most 1.05 times that of before, on each.
- No deck of the corpus worse.
- `tests/models.zig` holds the three without a gap in its list, `hfet2`'s drain current apart, whose cause is still to be found.
A miss of any of these, and the marks stay and the list says why.
