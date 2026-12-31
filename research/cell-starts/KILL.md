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

*The first two change the way to the point, so they put cells that nobody names on other sides; out.* The last is built (`src/analysis/operating_point/heeded.zig`). Nodesets that agree with the circuit take 3 to 11 iterations, also inside logic; those against it take 20 to 100, and the twentieth is what they may cost.
*Known beforehand to be missed:* the second half of clause 3 where decks ask cells against their drive (470 cells that would hold one by one are not turned), and of clause 6 the 1.05 on climbs under 200 iterations (1.10 at most).

**The line for the unseen run,** `unseen.py` seeds 16 to 18, and `cells=named` seeds 31 to 33, each with its nodesets and without:
1. Without nodesets the same bits everywhere, instructions at most 1.0005.
2. `lost` 0, `astray` 0, no point lost; what moved within Newton's bound of a careful point and still for 1 ns.
3. Every named cell that `gmin` stepping left elsewhere stands as asked in every circuit whose nodesets all agree with it (memories with their word lines down, comparators' latches before their edge); of the others the count is told.
4. A circuit that gains nothing: at most 1.05 of the operating point on the mean, 1.12 at most, and 1.005 of a whole run.
Missed in 1 or 2: out. In 3 or 4: the lead decides by the numbers.

**What came of 2, 30 December 2026: *held in 1 and 2, missed in 4 by the most; offered.*** Logs: `logs/unseen-nodesets.tsv`, `nine.tsv`, `nodesets-whole.tsv`.
1. *Held:* the same bits in 300 runs, 1.0001 at most.
2. *Held:* none lost. The four `astray` are Schmitt triggers' own outputs, which the deck names: the judge had paired each with its input. All else that turned is inside a cell that turned or behind it. Points that move in 1 ns are those with cells still balanced, fewer than before.
3. The ten FinFET decks: 20 to 6,384 of 6,384. Of the unseen 5,341 named cells 3,977 before and 4,037 after; 631 more would hold one by one, all in decks that ask others against their drive.
4. ***Missed:*** 98 circuits that gain nothing: 1.025 on the mean, 1.106 at most, 12 over 1.05; whole runs of 4 ns 1.000 to 1.028.

## 3. `named-loops`: the start's order freed where every loop goes through a node that the deck names (30 December 2026, before any code)

**The form,** one, by the lead's word: ST15 leaves the gates' own ties out where no transistor's gate stands in one component with another of its terminals. Now the question is asked with the named nodes taken out of the graph: what is left has a loop, or it has none and the deck decides every cell. That sees a latch behind a transmission gate beforehand, and no point is looked at.
*What it cannot give:* a design with a flip-flop that nobody names keeps main's way and main's bits.
**The line,** over the build of part 1:
1. A deck without nodesets, or with a loop that it does not name: the same bits, at most 1.005 of the operating point on the mean and by kind, 1.05 at most.
2. No named cell that stood as asked is lost; no cell that nobody names on another side or in the middle but behind a named one that turned. Each lane its run alone, to the bit.
3. No point lost; within Newton's own bound of a careful one; still for 1 ns.
4. FinFET logic of 1,000 and 10,000 transistors with flip-flops that the deck names: at most 0.8 of the operating point.
5. No kind slower on the mean.
**The unseen set:** `cells=named` seeds 34 to 36 with their nodesets and without, `seed` 19 and 20, and the logic of clause 4 drawn by seeds 41 and 42 (`flops.py`). One correction. Missed in 1, 2 or 3: out, and recorded.

**What the known circuits changed of the form, before its unseen run (30 December 2026).** With the names asked in the order alone, the start put cells where it liked and Newton, holding the names, had the logic behind them to turn: it failed, 1.12 of an operating point. So the start holds the named nodes itself, and where all around a node stands and what drives it would move it by over a quarter of the greatest source, its name gives way there and then; Newton begins with nothing held.
A component of over 64 unknowns left without the ties keeps main's way. Lanes with names are solved each by itself, or a lane's order would hang on its neighbours. `.ic` nodes of a transient's point are names too.
On the known: `flops.py` seed 40 with names 0.080 and 0.009 of part 1's operating point, 2 iterations for 187 and 1,062; latches hung into FinFET logic 0.01 to 0.04 where it arrives, 1.09 at most where it does not; bare the same bits. The line stays as it stands above; the build judged is this commit.

**What came of 3, 30 December 2026: *held in 1 to 4, missed in 5 on three kinds; offered.*** Logs: `logs/unseen-names.tsv`, `names-whole.tsv`.
1. *Held:* the same bits in all 228 runs without a nodeset, 0.9996 on the mean, 1.0011 at most.
2. *Held:* of 5,399 named cells 4,004 as asked before and 4,331 after, none lost; no cell that nobody names elsewhere. Lanes: `tests/wave_order.zig`.
3. *Held:* none lost, the seven that moved still within 2e-10 V for 1 ns; six within 1e-6 of Newton's bound of a careful point, the seventh's careful run from zero came to another of its states, and in time its own point stands within 2.4e-15 V.
4. *Held:* 0.043 and 0.050 of the operating point at 1,000 transistors, 0.016 and 0.020 at 10,000, 2 iterations for 298 to 627, and all 690 latches as named for 372. Of whole runs of two clock periods 0.39, 0.70 and 0.97 (their waves differ, for more latches begin where the deck says).
5. ***Missed:*** latches hung into FinFET logic whose nodesets fight their drive take 1.051 on the mean of three, 1.083 at most, Schmitt triggers inside their hysteresis 1.024 and 1.026: starts that Newton does not take.
A design with a flip-flop that nobody names has main's bits and main's time, as was known. No third form.
