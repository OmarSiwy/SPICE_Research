# Left open by `analyses`, 27 December 2026

1. `.pss` beside a node that only capacitors hold still has no period; `.hb` has (C20). Its place would be the shooting matrix, `src/analysis/pss.zig`.
2. An alternating `.sens` beside such a node, and a transistor's parameters where a level hangs on its charge: NOT COMPLETE, by two `ponytail:` comments in `src/analysis/sens.zig`.
3. Nine of 900 drawn circuits miss a slope by 0.02 to 0.2%. Three were looked at: the operating point's own scatter. The other six were not.
4. `.pac` and `.pnoise` about a `.hb` beside such a node were not tried.
5. `pivtol=1e-20` with `reltol=1e-9`: a false point, silent; the deck is in the log.
6. The mesh's factor in double was no worse in instructions on any mesh drawn, before the first direction was taken as it is; not asked again since. The lead's word: single stays (TK3, K18).
7. No clock was run on `mesh-asked`: instructions and steps alone. The clock in `solver.md` section 0 is the solver's before it.
8. Cold MOS1 points at `abstol=1e-15` on meshes of an ohm were 1.15 to 1.25 of main before those ten lines; not counted since.
9. The table of what the core knows of a model by name (`analyses.md` section 4) is on paper; no code was written.
