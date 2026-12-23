# One partition for a whole run

Closed. Its programs (`reads.zig`, `count.zig`) build at commit ef2035e4, against the assembly of that day.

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

## Result, 00c2d25: the line fails, and nothing was built

`count.sh` on a GitHub runner (`logs/step0-00c2d25.txt`), main ff762ae, 16 parts everywhere, two workers. A transistor weighs 3.0 entries.

| Case | Foreign reads, replay as merged | with parts | Transistors | Entries | Both |
|---|---|---|---|---|---|
| `digital_pll` | 51% | 5.9% | 1.00 | 1.05 | 1.04 |
| `caravel_clocking` | 50% | 8.1% | 1.00 | **1.16** | 1.11 |
| `logic_10k` | 50% | 8.3% | 1.00 | 1.03 | 1.02 |
| `sram_10k` | 30% | 9.0% | 1.00 | 1.29 | 1.14 |
| `ring_10k` | 50% | 1.2% | 1.00 | 1.00 | 1.00 |
| `tran_chain_10k` | 50% | 50% | 1.00 | 1.00 | 1.00 |

Clause 1 holds on both layouts. **Clause 2 fails on `caravel_clocking`: 1.16 of the stored entries, 1.15 allowed.** The rows above
the parts (14%) are shared out by their number and not by their entries, so that much could be repaired; `sram_10k` is further off.
On the chain the tree puts every row above the parts: it has no cut there. With 16 workers 18 to 22% of the reads stay
foreign on the layouts, and the busiest has 1.9 to 2.0 of the entries.

**Equal weights against what wakes.** Cost of evaluation pass by pass, the busier of two workers over an equal share; "equal
stretches" is a cut by number in batch order, close to today's blocks of 256:

| Case | Awake a pass | Equal stretches | Parts | Parts after the first tenth | Dealt again there | Foreign reads then |
|---|---|---|---|---|---|---|
| `digital_pll_use` | 20.3% | 1.03 | 1.10 | 1.10 | 1.03 | 9.0% |
| `caravel_clocking_use` | 16.8% | 1.03 | 1.06 | 1.07 | 1.08 | 11.6% |
| `digital_pll` | 34.8% | 1.04 | 1.06 | 1.06 | 1.02 | 9.1% |
| `caravel_clocking` | 27.5% | 1.04 | 1.03 | 1.03 | 1.02 | 14.6% |
| `logic_10k` | 12.1% | 1.04 | **1.29** | 1.31 | 1.02 | 14.9% |
| `sram_10k` | 41.2% | 1.19 | 1.01 | 1.01 | 1.01 | 9.7% |

Parts keep neighbours together, and neighbours wake together: on `logic_10k` one worker gets 1.76 of an equal share of the woken. One
re-deal repairs that, but puts the foreign reads over 10% on three of the six; on `caravel_clocking_use` it does not help.

**The premise is weaker than the proposal said.** (Wrong on Intel: the test at the end. This was read off one EPYC.) Replay's one section deals its blocks in batch order, so one of two workers has the
n-channel transistors and the other the p-channel ones. The loop deals every batch by itself. So the 50% above is replay's;
the loop's shares are those of `../replay/README.md`: 2% on `logic_10k`, 0% on `ring_10k`, 8% on `sram_10k`. Both ran in one binary
on two real cores (`../replay/logs/cores-559dcf3.txt`). Assembly, one worker over two:

| Case | Loop: foreign reads; assembly | Replay: foreign reads; assembly |
|---|---|---|
| `logic_10k` | 2%; 1.71 | 50%; 1.75 |
| `ring_10k` | 0%; 1.56 | 50%; 1.58 |
| `sram_10k` | 8%; 1.63 | 30%; 1.63 |
| `digital_pll` | 52%; 1.44 | 51%; 1.46 |
| `caravel_clocking` | 50%; 1.45 | 50%; 1.48 |

More foreign reads did not slow the assembly. That is not proof that they are free: replay rewrites the partials of the woken alone,
so fewer of the lines it reads are fresh from the other core, and the two effects are not told apart here. But on the layouts, too, rewriting
a third as many partials bought 0.02 to 0.03. These are ratios from a shared runner, two cores under one L3; cores that share no L3 were not measured.
What holds the layouts at 1.45 is not known.

## The test that settles it: who wrote the cells

**The line, committed before the first run** (the lead's, 23 December). The same assembly, main 5d17be3 with `groups`, on `digital_pll`
and `caravel_clocking`, on two real cores, its cells rewritten before every assembly by the core that reads them (*same*), by the other
one (*other*), or by nobody (*still*). Medians of the assembly's time:

- the largest of the three over the smallest is at most 1.05 on both layouts: any partition for the data's sake is closed, for many
  cores too, "unless cores share no L3", and that case goes into the 16-core run's list with this program;
- else: *other* over *same* is the most that a partition could give the assembly, and that is said.

`reads.zig` gives every worker a copy of its own of the cells and of what it writes, so that no line has two readers and *same* is what a
perfect partition would have. Every cell is rewritten, which is the loop's case; replay rewrites fewer. Threads are pinned, one a core, and a
round in which another thread took a share is thrown away. A job whose *same* spreads by more than 20% between turns is void.

Beside it, without a line: *all same* and *all other*, where a core also reads what the assembly wrote, as the solver does; and, to name
what holds the assembly if data does not: each worker's own time in its share (an uneven cut, or waiting), the time of every chunk
on one worker (long rows), and each worker doing the whole assembly for itself at once (what the cores share: L3, memory, clock).
Line A's number is measured in the same job, in whole runs (`../replay/cores.py`): one worker over two, at least 1.6 was asked.

### Result: the line fails; whose core wrote the cells matters, and how much depends on the machine

`reads.sh`, 1d4ecbe and 0f505ce, GitHub's runners (`logs/reads-*.txt`), two real cores. The assembly alone, microseconds:

| Machine, case | one worker | still | same | other | largest over smallest | other over same | *all other* over *all same* |
|---|---|---|---|---|---|---|---|
| Xeon 6975P-C, `digital_pll` | 172 | 84 | 88 | 117 | **1.39** | 1.34 | 1.36 |
| the same, second job | 167 | 83 | 84 | 108 | **1.31** | 1.29 | 1.29 |
| Xeon 6975P-C, `caravel_clocking` | 197 | 100 | 104 | 132 | **1.32** | 1.27 | 1.29 |
| the same, second job | 190 | 99 | 100 | 124 | **1.25** | 1.24 | 1.25 |
| EPYC 9V74, `digital_pll` | 240 | 124 | 124 | 131 | **1.055** | 1.06 | 1.11 |
| EPYC 9V74, `caravel_clocking` | 267 | | | | void: *same* spread by 57% | | |
| EPYC 7763, `logic_10k` | 223 | 125 | 124 | 125 | 1.003 | 1.00 | 1.00 |
| EPYC 7763, `sram_10k` | 150 | 85 | 85 | 85 | 1.006 | 1.00 | 1.01 |

So a partition for the data's sake is **not closed**. The two Xeon cores share an L3 as the EPYC's do, so "unless cores share no L3" is
the wrong border: it is the machine that decides. No layout ran on the 7763 and no generated circuit on the Xeon, so circuit
and machine are not told apart there.

**The most a partition could give.** With *same*, two workers do the layouts' assembly 1.89 to 1.99 times as fast as one on the Xeon.
In whole runs there it takes 72 to 79 ms on two workers, 1.32 to 1.39x. At *same*'s ratio it would take some 21 to 23 ms less, of runs of
531 to 567 ms: **4% of a run at most**, 5% with replay. On the EPYC under 1% on `digital_pll`. That is the assembly alone; what the held
solve would gain was not tested. It has the same symptom, more of the run, and the same split by machine: 1.11 to 1.13x on the Xeon, 1.38 to 1.48x on the EPYC.

**Line A** (one worker over two in whole runs, 1.6 asked), with `groups`, loop; replay:

| Machine | `digital_pll` | `caravel_clocking` | |
|---|---|---|---|
| EPYC 9V74 | 1.83; 1.86 | 1.76; 1.78 | holds |
| Xeon 8573C | 1.47; 1.52 | 1.46; 1.51 | fails |
| Xeon 6975P-C, two jobs | 1.36, 1.39; 1.40, 1.42 | 1.32, 1.36; 1.39, 1.41 | fails |

**What else holds the assembly.** Not long rows: the dearest chunk costs 1.1 to 1.8 times the mean a unit of work, and there are 25 to 28 of
them. The split leaves the longer share 2 to 12% over the mean. Two whole assemblies at once cost each worker 7 to 10% on the
Xeon and nothing on the EPYC: clock, L3 or memory, not told apart. The runs lie below even *other* on the Xeon (1.39 against 1.54), and the assembly takes
a fifth longer there than here, on one worker too: other parts of an iteration push its data out of the near caches.
