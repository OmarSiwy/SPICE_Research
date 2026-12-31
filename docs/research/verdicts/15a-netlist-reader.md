# Verdicts: the netlist reader

How a netlist's text becomes a circuit (`src/text/`). Plan and sizes: [FRONTEND](../../FRONTEND.md). Ledger: [ideas.tsv](../ideas.tsv).

Measured on the Ryzen 9 3950X. "Prototype" is `research/frontend/prototype.zig` of 3dbc33f5, which read text into tables and built no circuit; it is gone since 26 December 2026.

### nl-masks Words of a netlist by bit masks: TAKEN

- **What it is.** 64 bytes at a time become masks of blanks, punctuation and newlines; a comment and the `+` that continues a card vanish in carries, so nothing is joined or copied.
- **Reasoning.** Real decks: 2 to 3 GB/s, against a tokenizer that copies continued lines first; the marks that need a quote's parity are rare and looked at alone.
- **What would improve or reopen it.** AVX-512 would take 64 bytes in one register; kill if a reader has to know quotes at every byte.
- **Best number.** `ibmpg6` (175 MB): 58 ms on one core, 2.3 times the plain reader with cards and names (measured). **Where:** `src/text/reader/index.zig`.
- **On a card.** Closed, argued: a read is a few milliseconds of dependent byte work beside a driver's start of tens.

### nl-keys A name of up to fifteen bytes is its own key: TAKEN

- **What it is.** Names fold to small letters in one 16-byte vector and are compared, hashed and kept as that vector; longer ones are a 120-bit hash.
- **Reasoning.** Nearly every node of a deck has a short name; no pointer is followed and no string kept.
- **What would improve or reopen it.** A netlist of names longer than fifteen bytes throughout: 24-byte keys.
- **Best number.** names of `ibmpg6` to numbers: 302 ms for 4.8 million references (measured). **Where:** `src/text/reader/names.zig`.
- **On a card.** Closed, argued: a hash table built by first appearance is a chain.

### nl-prefetch Prefetch in the name table: DISCARDED

- **What it is.** Hash twelve names ahead and prefetch their slots.
- **Reasoning.** 7% faster to 10% slower on three decks: the table of a small deck is in the cache, and a large one is better cut into shards that are.
- **What would improve or reopen it.** A table that cannot be cut and does not fit the last cache.
- **Best number.** 0.93 to 1.10 of the time (measured, prototype). **Where:** `research/frontend/prototype.zig` of 3dbc33f5.
- **On a card.** Closed, argued: a card has no such table.

### nl-shards Names in shards, one worker a shard: OPEN

- **What it is.** References are dealt by hash into shards that fit the second cache; each shard numbers its own names by first appearance and a prefix sum makes them ranks of the whole.
- **Reasoning.** Same numbers as one table, checked in every run of the prototype; pays from about 10 MB of text.
- **What would improve or reopen it.** Build it when a user's deck passes 10 MB; kill if reading is under a tenth of that deck's run anyway.
- **Best number.** `ibmpg6`: 302 to 107 ms on four cores, 264 on one; no gain at 2 MB (measured, prototype). **Where:** `research/frontend/prototype.zig` of 3dbc33f5.
- **On a card.** Closed, argued: as nl-keys.

### nl-handover The first circuit handed to the first run: OPEN

- **What it is.** The command builds a deck's first circuit to count its elements and to ask the forecast, frees it, and the first run builds it again; it could take the one that is there.
- **Reasoning.** The same circuit twice, by reading `tools/spice.zig`; the saving is one building a deck, not one a run.
- **What would improve or reopen it.** Build it when a deck of one run and thousands of different cards is waited for; kill if the forecast needs no circuit.
- **Best number.** 350 ms of 936 on 1,000 transistors with a card each, 2 of 25 on ten (measured, machine shared). **Where:** `tools/spice.zig`.
- **On a card.** Closed, argued: the reader runs on the CPU.

### nl-grow A name table that grows with the names: TAKEN

- **What it is.** Start at 1,024 slots and double twice when half full, instead of a slot a reference.
- **Reasoning.** A circuit names each node many times: `logic_10k` has 41,776 references to 5,231 names, and a table for the references left the cache and touched 640 new pages.
- **What would improve or reopen it.** none.
- **Best number.** `logic_10k` read and built in 4.1 ms, 5.5 before (measured, best of 40). **Where:** `src/text/reader/names.zig`.
- **On a card.** Closed, argued: as nl-keys.

### nl-direct Expressions read and computed in one pass: TAKEN

- **What it is.** No tree and no bytecode: the text is read again for each different set of parameters.
- **Reasoning.** A body is evaluated once per different call, not per call, so few expressions are evaluated twice; a tree costs more to build than a handful of words to read again.
- **What would improve or reopen it.** A deck that calls one body with thousands of different sizes.
- **Best number.** two sky130 transistors, 7.1 MB of kit read and bins chosen: 24 ms for the whole process, until the core refuses the cards (measured, 2 of 3 runs). **Where:** `src/text/reader/expression.zig`.
- **On a card.** Closed, argued: it ends before the first iteration.

### nl-compose Sources the core lacks, made of those it has: TAKEN

- **What it is.** A current source is a voltage source from ground to a node of its own that drives a `vccs` of 1 S; F and H feel a current in a wire of theirs behind the source; several small signals are one sweep each, turned and added.
- **Reasoning.** Every answer is exact, the core stays as it is, and each costs a node, a branch and a device.
- **What would improve or reopen it.** A power grid of 100,000 current sources: a table of them in `Circuit`, right-hand side only.
- **Best number.** 50 more decks of ESpice's corpus pass, 369 before it and 419 after (counted). **Where:** `src/text/netlist/place.zig`.
- **On a card.** The same rows on a card; a table is the better answer there too.

### core-expression Values that follow a voltage, as a tape: TAKEN

- **What it is.** The reader drops what a zero makes a constant, and writes the rest of a formula as a list of operations that `models/bsource.va` runs.
- **Reasoning.** A kernel a formula is 4 ns faster than a tape over lanes in a step of 28, and serves no B source; a compiled `.va` costs every user a compiler.
- **What is missing.** Currents and the time in a formula, tables and `pwl`; each is refused by name. The three models are in the default build: 4 to 7 s more of some 215 for a cold `zig build test`.
- **What would improve or reopen it.** A device of our own for the tape where these evaluations are over a tenth of a run.
- **Best number.** 4.7 ns an evaluation as a tape over lanes for 181 by `bsource.va`; 43 formulas within 1e-9 of ngspice 47, and no device of either open kit refused (measured). **Where:** `tests/formulas.zig`, `research/expressions/README.md`.
- **On a card.** Open: one order of operations a batch suits it; no production model has an entry there.

### nl-logarithm Large numbers of a formula by their logarithm: DISCARDED

- **What it is.** Past 1e280 a number on the tape is `1e280 (1 + L - ln 1e280)` with its sign. Sums, products, quotients and powers of such numbers work on the logarithms `L`, `ln` gives it back, and what leaves the tape is a plain number.
- **Reasoning.** ln(1+e^x), softmax and tanh by exponentials are right at every steepness, and nothing under 1e280 changes. Four forms were counted on `cards`: a question at every operation 4.8% dearer, one behind a flag 29%, a sum in the arms 26%, a sum behind them and a second reading of the tape 2.2%. A value that two branches can give is kept by the generated code in a table with all its slopes, and an arm with two results is worked out unasked.
- **What would improve or reopen it.** A deck that needs a softplus past 709, or a generated code without that table.
- **Best number.** 1,694 of 1,694 points of eleven steep functions right against 1,075, at 2.2% of the instructions of `cards` (counted). **Where:** branch `exp-by-logarithm`, `research/frontend/steep.py`.
- **On a card.** Closed, argued: a second reading of the tape for some lanes is a branch on data.

## The decisions, and where each comes from

Their text is in [DECISIONS](../../DECISIONS.md).

| Decision | What it settles | Its idea here |
|---|---|---|
| NL1 | ngspice's language and its arithmetic to the bit; what cannot run is refused by name, file and line | nl-masks reads the words |
| NL2 | a deck's circuit is its dump's, bit for bit, so the reader slows no solve | none: a rule of the tests |
| NL3 | a body is read once and evaluated once per different call | nl-direct |
| NL4 | what the core lacks is made of what it has, where that is exact | nl-compose |
| NL5 | where ngspice's rule surprises, ours says so | none: a rule of the language |
| NL6 | the four linear controlled sources are in the default build, 3.3 s of one core, once | nl-compose needs them |
| NL7 | a ledger holds `run.rows_per_query` rows a query | none: a write past the end, found by a release build |
| NL8 | temperature, `$tnom` and `$gmin` are values of a card, by name | none: it kept the library's interface as it was |
| NL9 | nothing is answered without a word: a parameter the model lacks is refused, one of noise alone is read for a noise | none: a rule of the language |
| NL10 | a card's values are in ngspice's units, which depend on its `version` | none: a rule of the language |
| NL14 | a value inside a device is the model's own word, worked out after the run from the points it solved | the stamps, which mix the channel with junctions; the entry in the model's own object, 719 to 881 ns for one nobody calls |
| NL15 | a voltage in products with a zero is no voltage; `noisy=0` is a source over its own nodes | none: the first part of formulas by voltage, `research/expressions/README.md` on its branch |
| NL13 | the kits' own benches hold the reader, every point of every curve; a call's values in ngspice's order; a doubt about a bin is told | none: a rule of the tests and of the language |
| NL11 | an EXP source is a shape of its own in the table of sources | corners made by the reader: 71 an edge at 1e-4, 707 at 1e-6, each landed on; two damped sines in series: exact, but an unknown and a node nobody wrote |
| NL12 | a switch follows the side its control was last on, and a step ends where that changes | ngspice's form, the position by the iterate at hand: the core's models see no iterate, and without one a switch that moves its own control has no solution at the level |
| NL17 | a port is a source behind its impedance in every analysis; `.sp` is one small-signal run a port, `S` read off the ports' voltages | the core's `sp`: two ports, one impedance, `S` by way of `Y`; one factor for all ports is asked for where many are |
| NL20 | cards about a period: one solver a deck, 32 harmonics or more under those asked, an oscillator started from a transient of forty guessed periods, noise left out is told | the core's warm-up by the guess alone; solving with twice the harmonics asked: a rectifier's first 6% off |
| NL18 | `.four` and `.fft` are sums over the chords between a transient's points, as ngspice's are | cubics between the points, which overshoot at edges; steps that land on the samples, the core's to give |
| NL19 | a formula is written down while it is read, and `bsource.va` computes it; its slope is its value's, a capacitor by formula is multiplied by its temperature factor | a kernel a formula: 4 ns faster, and no B source has one; ngspice's own slopes and its division, which its manual contradicts |
| NL16 | two of SkyWater's transistors stand as off, kept: ngspice's four currents do not sum to zero there, for the kit's parasitic diodes have 1e10 siemens and more; without that one resistance both programs agree at 22,000 points within 7e-8 | none: a proof by striking out one value |
