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

## 2. What the known circuits said, and the form that is judged (30 December 2026, committed before any run on circuits nobody has seen)

`judge.py`, 8 of the nine FinFET circuits (4,350 named cells, 20 as asked in batch-128) and seeds 21 to 23 with a nodeset drawn by dice on every cell (2,082 cells, 927 as asked; most of the rest are asked against what drives them).

| Form | nine | of the 2,082 | turned wrong: `lost`, `astray` | instructions, nine and drawn, mean; most |
|---|---|---|---|---|
| every rung holds them at 1e10 S, then lets go (`ladder-forms.patch`, first) | 4,350 | 1,263 | 9, 8 | 1.086, 1.257; 3.00 |
| `gmin` stepping's own diagonal draws them to their volts (second) | 4,350 | 1,355 | 20, 35 | 1.073, 1.175; 3.90 |
| the ladder as it is; at its point the forsaken nodes are held and let go, steps whole | 4,350 | 1,185 | 0, 0 | 1.081, 1.091; 1.46 |
| the same, a step at most half the point's volts, as long as it takes | 4,350 | 1,400 | 0, 0 | 1.057, 1.082; 1.36 |
| **the same within a twentieth of the climb's iterations, ten at the least** | 4,350 | 980 | 0, 0 | 1.057, 1.036; 1.10 |

*The first two change the way to the point, so they put cells that nobody names on other sides; out.* The last is built (`src/operating_point/heeded.zig`). Nodesets that agree with the circuit take 3 to 11 iterations, also inside logic; those against it take 20 to 100, and the twentieth is what they may cost.
*Known beforehand to be missed:* the second half of clause 3 where decks ask cells against their drive (470 cells that would hold one by one are not turned), and of clause 6 the 1.05 on climbs under 200 iterations (1.10 at most).

**The line for the unseen run,** `unseen.py` seeds 16 to 18, and `cells=named` seeds 31 to 33, each with its nodesets and without:
1. Without nodesets the same bits everywhere, instructions at most 1.0005.
2. `lost` 0, `astray` 0, no point lost; what moved within Newton's bound of a careful point and still for 1 ns.
3. Every named cell that `gmin` stepping left elsewhere stands as asked in every circuit whose nodesets all agree with it (memories with their word lines down, comparators' latches before their edge); of the others the count is told.
4. A circuit that gains nothing: at most 1.05 of the operating point on the mean, 1.12 at most, and 1.005 of a whole run.
Missed in 1 or 2: out. In 3 or 4: the lead decides by the numbers.
