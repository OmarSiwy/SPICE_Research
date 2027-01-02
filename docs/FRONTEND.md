# The netlist reader

**Status: built, 24 December 2026**, in `src/text/`. To write netlists, read [the guide](frontend/README.md); this page is for who changes the reader.
Read for it: ESpice `main` 9578555 (`src/frontend/`, `docs/using/`), its corpus (Scouren/Conformance-Suite 4877a5c), ngspice 47. "Measured" is on the
Ryzen 9 3950X through `timed.sh`, undisturbed unless said; "prototype" is `research/frontend/prototype.zig` of 3dbc33f5, which read text into tables and built no circuit; it is gone since 26 December 2026.

## 1. The answer

- **ESpice's language, not its reader.** That one is about 18,000 code lines and needs 190 to 230 ms for a deck of 11,559 transistors.
- **It sits on top.** Nothing in the core imports it, which the build enforces, and it uses only what any front end may. It ends before the first
  iteration and hands over a `Circuit` and a `Session`: the circuit is the one a plain dump gives, bit for bit, so no solve is slower.
- **4,423 code lines without tests. The plan said 3,000, and to stop at 4,000.** What it had not counted: 250 of measurements, 200 of steps and sweeps, some 150 that make
  current sources, F and H out of what the core has, and the refusals. There is one path for everything; what could go is a feature.
- **`logic_10k` (10,444 transistors) is read and built in 4.1 ms** on one core, 3.5 on four. Its run to 0.36 ns takes 337 ms from the deck and 331 from the dump (medians
  of 5; the deck's holds the 2.5 ms of building, and where the other 3.5 go was not looked into). Reading is 1.2% of that run; the plan's line was 1%.

## 2. What was measured

The reader itself, milliseconds, best of 20 (2 for the last), 24 December, undisturbed. Read is files to columns, build is columns to `Circuit` with every card prepared.

| Deck | Size | Read, 1 core | Build, 1 core | Read, 4 cores | Build, 4 cores |
|---|---|---|---|---|---|
| `logic_10k`: 10,444 transistors, 4 cards | 1.1 MB | 1.6 | 2.5 | 1.0 | 2.5 |
| `mem_plus`: 7,454 transistors, 231 cards | 1.2 MB | 1.8 | 4.2 | 1.4 | 3.8 |
| `ram2k`: 13,880 transistors, 115 cards | 1.6 MB | 2.5 | 3.8 | 1.7 | 3.6 |
| `smult20`: 11,559 transistors, 602 cards | 2.3 MB | 3.7 | 9.2 | 2.3 | 7.9 |
| `ibmpg2`: a power grid of 208,325 resistors | 11 MB | 14 | 57 | 8.4 | 46 |
| `ibmpg6`: one of 1.6 million, and 1.6 million sources | 175 MB | 216 | 1,323 | 143 | 1,156 |

ESpice reads `smult20` in 80 to 117 ms and makes the problem in 70 to 127 more (four runs on a busy machine). In the three CircuitSim90 decks `ld` below 0 and `mj` above 1 were changed, which `mos2` does not take.
A grid's build hardly gains from cores: numbering the names and filling the core's `Builder` are one thread's work. The prototype's shards for the names (nl-shards) are not built; they wait for somebody's deck of 10 MB.

### Before it was built, by the prototype

Milliseconds, best of 15 (3 for the largest). "Plain" is the same job with std's tokenizer, hash map and float parser.

| Deck | Size | Find words | Cards to columns | Names to numbers | Sum, 1 core | Text on 4 cores | Names on 4 | Plain, 1 core |
|---|---|---|---|---|---|---|---|---|
| `smult20` (11,559 transistors) | 2.3 MB | 1.1 | 1.5 | 1.8 | **4.4** | 1.6 (was 2.7) | no gain | 7.0 |
| `ibmpg2` (power grid) | 11 MB | 3.6 | 4.2 | 9.2 | **17** | 4.0 (was 8.1) | 7.2 | 45 |
| `ibmpg6` (3.2 million elements) | 175 MB | 58 | 78 | 302 | **438** | 43 (was 136) | 107 | 1,112 |

| Compared with | Time | Worth |
|---|---|---|
| ESpice, `smult20`: read, then make the problem | 80 to 117, then 70 to 127 ms | four runs on a busy machine |
| ESpice, `ibmpg2`: the same | 462, then 1,166 ms | one run |
| Two sky130 transistors: ESpice reads; ngspice's whole run | 190 to 425 ms; 1.7 s | two runs; one run |
| This engine's plain dump of `logic_10k`: read, build, run | 2.8, 0.8, 466 ms | disturbed run |

- **sky130's `tt` corner** is 170 files, 7.1 MB, 1,019 model cards. A deck uses a handful. Finding every word in it takes 2.3 ms; parsing the unused rest is the waste.
- **A geometry is a card, a batch and a set-up.** 1,200 equal transistors: 7.4 ms for the process with one geometry, 40.7 with 1,200. Real
  decks have few: 231 for 7,454 transistors, 115 for 13,880, 602 for 11,559. So `smult20` pays about 16 ms for cards (estimate), four times its text.

## 3. What of the language runs

[The guide](frontend/README.md) says all of it, [its last page](frontend/9-refusals.md) what is refused. **Nothing is dropped in silence** but cards and options about printing (`.print`, `.plot`, `.probe`). Of ESpice's 1,097 decks
(`research/frontend/corpus.py`, every model built):

| Verdict | Decks | |
|---|---|---|
| pass | 479 | every value within the corpus's tolerance |
| refused, by name, file and line | 555 | 312 for a card the reader does not know, 82 for an element the engine lacks, the rest one by one in `verdicts.tsv` |
| stopped | 5 | nodes that hang on capacitors alone have no operating point here |
| wrong, and called complete | 55 | 26 are the engine's or a model's: ngspice 47 agrees with the corpus. 21 where ngspice 47 does not give the corpus's answer either. 8 that the corpus wants refused: 5 by HSPICE's rules, 2 steps of a `.tran`'s end, which work here, and a `.probe` |
| not judged | 3 | |

The 26: noise at 300 K for 27 degrees (6), BSIM4's noise (2) and its `rsh` (2), `vdmos` (5), the AC of a bipolar transistor's base (2), and one each of `vbic`'s noise,
the noise of each element, `.ac dec`'s grid, `mos6`, `mos2`'s gate charge, `jfet2`, `mosamp`, `.sens` of a transistor, `.tf` into an open input.

## 4. What the engine could still offer

| Missing | Decks refused for it, or why it matters |
|---|---|
| Analyses: `.hb`, `.disto`, `.four`, `.mc` and more; Verilog-A at run time (`.hdl`; there since 1 January 2027, NL47) | 243 |
| **Not the engine's lack but the reader's**: a card for `.sp`, `.pss`, `.pac`, `.pnoise` and `.trannoise` | 69: the next step |
| Expressions in a source (`B`), delays and lines (`T`, `O`, `W`, `P`, `Y`), switches (`S`), `K` | 82 |
| Noise at the circuit's temperature | 7 |
| An `.ic` that holds its nodes while the start is solved; an element's own `ic` | 2; ngspice's usual way to start an oscillator |
| Charges in `bsim3`, which is a core for DC: `.tran` and `.ac` are refused with it | every BSIM3 deck |
| Parameter ranges of ngspice: `mos2` with `ld` below 0, sky130's cards | three CircuitSim90 decks; a process |

What it lacked and the reader makes of what there is (docs/DECISIONS.md NL4): current sources, F and H, several small-signal sources, sweeps of
anything but one source. A table of current sources is worth having when a power grid of 100,000 of them is somebody's deck.

## 5. The design

```zig
var deck = try frontend.read(gpa, io, &pool, &notes, path);
defer deck.deinit();
const told = try deck.simulate(&memory, arena, io, &pool, &notes, machine, setup);   // or passes() and build(), one by one
```

| File | In to out |
|---|---|
| `brought` | a source of Verilog-A to a model of the core: VerA's text, Zig's library, the user's cache folder |
| `files`, `index`, `cursor` | paths to bytes, each file once; bytes to bit masks of words and cards, 64 at a time; a word where it is asked for |
| `walk`, `outline` | the dot cards to scopes, models and what is asked |
| `template` | a body's cards to columns, one table a letter, node names to numbers by first appearance |
| `expression`, `elaborate` | a body and its parameters to values: once per different call |
| `models`, `cards`, `passive`, `source` | a `.model` a device names, and the device's sizes, to one card per different text, prepared on the pool |
| `place` | variants and calls to the core's `Builder`: an offset per call, no text |
| `passes`, `session`, `measure`, `answers` | `.step` and sweeps to runs; analyses and options to a `Session`; results to the user's names and `.meas` |
| `number`, `names`, `notes`, `root` | ngspice's arithmetic; a name as a 16-byte key; refusals with file and line; the calls above |

Pieces of text are counted from the input's size, never from the workers, so 1 and N workers give the same bytes.

## 6. The techniques the owner asked for, each with its verdict

| Technique | Where | Verdict |
|---|---|---|
| Minimal data | parse only what is referenced; read a subcircuit once | the largest gain: 1,019 model cards become a handful |
| Data-oriented | one array a field, `u32` numbers, no tree, no string kept | yes |
| SIMD | finding words: 2 to 3 GB/s; names as 16-byte vectors | yes |
| Branchless | comments, continuations, offsets written eight at a time, new or known name as a select | yes. Next to try: sort a piece's cards by letter, so that `smult20`'s mix (1.5 GB/s) reads as fast as a grid (2.6) |
| Threads | text in pieces, cards; names in shards in the prototype only | text 3.1x on 4 cores at 175 MB. Shards of names lose below about 10 MB and are not built |
| Prefetch | the name table | **left out**: 7% faster to 10% slower. What helped is a table that starts small and grows: 5.5 to 4.1 ms for `logic_10k` |
| A graphics card | none | no: text is short, dependent work, and the whole of it is a fraction of one start of a driver |

## 7. Tests

`tests/frontend/`, and `research/frontend/` for what a suite is too small for.

| What could be wrong | Oracle |
|---|---|
| The masks, the numbers | a reader of one byte at a time; ngspice's `INPevaluate`, transcribed |
| **The circuit** | the core's own dump: 60 random circuits in the suite, the 36 of `compare.py` in `same.py`, bit for bit |
| Meaning | closed forms; ngspice 47's printed digits; `corpus.py`, every deck with a verdict |
| The guide | `tests/frontend/guide.zig` runs every deck of it and compares what the page prints |
| Bad input | 1,500 damaged decks: a refusal with file and line or a circuit, no panic, no leak; each kind of fault by name |
| Threads | one worker's circuit |

## 8. Left out, until a user's deck needs it

Spectre (one deck of 1,097). HSPICE's `.mosra`, `.vec`, S-parameter and W-element fitting. `.control` scripts (skipped with a warning, as ESpice does). Expressions over lanes: once equal
parameter lists are evaluated once, too few are left. A cache of parsed files: 2.3 ms does not need one.
