# Optimizations we do not build

Ideas that could make the program faster and that the owner has ruled out, because a patent lies near them. Nobody builds one, tries one behind a pin, or
comes back to one in another form without the owner's word. `docs/OPTIMIZATIONS.md` has what is built; the research on each idea stands under its id
(`python3 docs/research/find.py -v <id>`).

Nothing here is legal advice, and nothing here says that something would or would not be covered. The status is what Google Patents showed on the day named; that
page calls it an assumption.

| Not built | Patent | Shown | What it could have given | What we do instead | Decided |
|---|---|---|---|---|---|
| **One evaluation for all transistors in the same state** (`r3-dedup`): while a run goes, awake transistors of one card within 1 uV of each other share one evaluation of the model, found by a table of states | **US 8,832,635 B2**, "Simulation of circuits with repetitive elements" (Mentor Graphics, now Siemens Industry Software; priority 6 January 2012, granted 9 September 2014): groups of memory cells driven by a word line, model values stored by the group's state of voltage | active, to 10 December 2032 (seen 28 December 2026) | at most 1.85 times on a memory of 10,000 transistors, 1.01 to 1.07 on logic and layouts, nothing where transistors are unlike | the circuit folded by its symmetry before the run (`rep-fold`): decided from the netlist alone, with no table of states and no tolerance | the owner, 28 December 2026: "lets not implement it" |
| **One solve for the state and the time of a crossing together** (`D-O-TI`) | US 8,437,988 B2 (Texas Instruments) | active, to 10 December 2031 (seen 19 December 2026) | not measured | the crossing is found on the accepted step's own curve, checked by one evaluation; the step is cut there | the owner; DECISIONS O-TI |
| **One summed matrix for the devices that are skipped** (`D-O-BA`) | US 10,002,217 | not looked up | the largest gain left in a large layout's transient: at most some 150 GB of the 1,200 that a run of `layout_rw` takes from memory: 47 MB a system of matrix entries' cells, names and places, if no slot had an awake transistor (from the sizes, neither built nor run) | each skipped device's own entries are read | the owner; DECISIONS O-BA |
| **The new matrix written into the emptied places of the old factor and eliminated there** (`D-O-NV`) | US 9,170,836 | not looked up | not measured | values pass through a buffer of each worker; finished ones alone are stored | the owner; DECISIONS O-NV |

**To add a line:** the idea in one sentence, the patent by number, title and holder, the status with the day it was seen, the most the idea could give and on what, what stands in its place, and the owner's word with its date.
In the same commit: `owner ruled out` in `docs/research/ideas.tsv`, a dated line in the verdict, the patent in `docs/research/14-references-and-patents.md`.
**Before an idea near a patent of chapter 14 is built,** put its elements beside the claims and ask the owner; draw no conclusion.
