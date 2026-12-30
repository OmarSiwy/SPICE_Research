# Kill lines of `research/cell-starts`, each committed before the runs that decide and never edited

Engine: batch-128 (5c58327a, main 3aa94bcc with ST15), Ryzen 9 3950X, instructions of one thread, nothing folded. Judges: `../quick-start/{cells,whole,states,unseen,kinds}.py`, and what stands here.

## 1. `kept-nodesets`: a nodeset is heeded on whatever way the point is found (29 December 2026, before any code)

**Why.** Plain Newton holds the nodesets until it first passes. Where it fails, `gmin` stepping begins at zero with nothing held: 4,316 of 4,336 cells that nine FinFET circuits name stand in the middle, in ngspice 47 all, for it holds them in the first rung alone, under 1 mS from every node to ground.
**The change:** every rung holds them, their volts scaled with the sources; where the climb ends they are let go, and Newton goes on from there with nothing loaded, as behind plain Newton. Where that way finds no point, the ladder is climbed without them, as today. The devices' own `gmin` and the settling in time begin with them as well.

**The line,** the new build over batch-128:
1. *No nodeset, the same bits:* every circuit without one, at every node, and at most 1.0005 of the instructions.
2. *Heeded today, heeded then:* a circuit whose plain Newton settles keeps its bits; no named cell that stands where the deck says stands elsewhere.
3. *The gain:* of the 4,336 cells of the nine FinFET circuits at least 99% stand where the deck says; and in every circuit judged a named cell that does not is one that the circuit does not hold: begun at the named volts, every source still, it leaves them within 1 ns by a careful run.
4. *Cells nobody names, in a deck that names others:* none that batch-128 decides stands in the middle; one on another side is told with its reason (what drives it is named), and stands still for 1 ns.
5. *Points:* none is lost; each within Newton's own bound of a careful one begun there; each stands still for 1 ns within 1 uV, or as still as batch-128's.
6. *Price:* a circuit with nodesets none of whose cells moves takes at most 1.05 of its operating point and 1.005 of a whole run; no kind is slower on the mean.
7. *A nodeset against the circuit gives way:* chains, logic and amplifiers with nodesets on the wrong rail have the point they have without, within Newton's bound, and the deck is told which node; a deck whose nodesets hold is told nothing. The warning of balanced cells recommends no `.nodeset` for a cell that has one.
Clause 3 missed: it is out. Another: one correction, judged on circuits nobody has seen.

**The circuits.** Known: the campaign's as FinFETs, with tunnelling and on PSP103 (`kinds.py`); `unseen.py`, seeds 1 to 3, and with `cells=named`, seeds 21 to 23. At the end, once: seeds 16 to 18, and `cells=named` and `cells=bare` with seeds 31 to 33, which nobody has run.
