# One partition for a whole run

Evaluation, assembly, the devices' step charges and the held solve each deal their work to the workers by a cut of their
own. So a core reads what another one wrote: on `digital_pll` half of the cells an assembly on two workers reads
(`../replay/README.md`). The proposal: whole parts of the circuit, cut once by the held factor's tree (docs/DECISIONS.md
HF6), belong to one worker in all of them. The parts depend on the circuit and never on the number of workers, every
transistor is computed alone, and every sum is made by the owner of its row in the order of its list. So the bits stay.

## Step 0: does the tree's cut keep the reads at home, and is it even?

**The line, committed before the first count.** With two workers, on `digital_pll` and on `caravel_clocking`, the whole
proposal stops where

1. more than 10% of the reads are foreign: (transistor, terminal) pairs whose row is in the matrix and has another owner
   than the transistor; or
2. the busier worker has more than 1.15 of an equal share, of the transistors alone, of the rows' stored entries alone, or
   of both together. Alone too, because until one run holds a whole iteration every section ends at a barrier of its own.

The tree is the core's own, made as `run/admission.heldEntries` makes it. A transistor goes to the part most of its nodes
are in; then the fuller parts hand over those that also touch others, until none has over an equal share
(`../testbed/ideas/a-timed.cpp`, `lay_devices`). Both together weighs an entry 1 and a transistor what the two cost on
`digital_pll` with replay at af87d1b: 215 ms of evaluation and step charges, 488 of assembly and solve.

**Counted beside it, without a line:** how far equal weights are from the work where transistors sleep. Per part and per
worker the transistors that replay wakes, over a run and pass by pass (a pass ends when its busiest worker does), with 20 ns
for a transistor tested and carried and 105 more for one that wakes; on the two decks as the chip uses them too
(`../campaign/matrix/in_use.py`). And what one re-deal of whole parts after the first tenth of the passes would give for the rest.
