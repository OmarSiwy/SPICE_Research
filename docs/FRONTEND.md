# A front end for ESpice's netlists: the plan

**Status: a plan, 23 December 2026. Nothing is built.** Read for it: ESpice `main` 9578555 (`src/frontend/`, `docs/using/`), its corpus
(Scouren/Conformance-Suite 4877a5c) and this repository at 5baef9e3. "Measured" is on the Ryzen 9 3950X through `timed.sh`, undisturbed
unless said; "prototype" is a 400-line throwaway that reads text into tables and builds no circuit.

## 1. The answer

- **Take ESpice's language, not its reader.** The reader is about 18,000 code lines and needs 190 to 230 ms for a deck of 11,559 transistors. Our whole
  run of `logic_10k` is 466 ms. The prototype's stages take 4.4 ms on that deck, though they do less.
- **It sits on top.** One module, `src/netlist/`, above `advise`. Nothing below may import it, which the build enforces. It ends before the first
  iteration and hands over a `Circuit` and a `Session`, so it cannot slow a solve: the circuit has the same bytes as one built by hand (tested).
- **Budget: 3,000 code lines; 4,000 is a stop.** ngspice's rules first, HSPICE's as a second rule set, Spectre left out.
- **Reading text is the small part.** Three other things decide what a user feels: building a card per transistor geometry (about 27 us each), a
  process kit's 7 MB of models, and what the engine does with a real kit's transistors (section 4, first row).

## 2. What was measured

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

## 3. The language, and what of it runs

Taken as ESpice documents it (`docs/using/reference.md`, `dialects.md`): lines, comments, continuations, numbers by ngspice's own arithmetic, `.param`, `.func`,
expressions, `.subckt`, `.include`, `.lib`, `.if`, `.global`, model bins, LEVEL tables, sources, options, `.ic`, `.nodeset`, `.save`, `.meas`, `.step`, `.alter`.
**What the engine cannot run is refused with its name, file and line. Nothing is dropped in silence.**

The corpus has 1,097 decks: 1,044 in ngspice's rules, 52 in HSPICE's, 1 in Spectre's. What each needs, by a text scan (**an estimate**; step 3 replaces it by a run):

| With | Decks that can run |
|---|---|
| a front end alone, the engine as it is | 469 |
| + the other models already in `models/` built (`-Dmodels=all`) | 568 |
| + temperature | 673 |
| + current sources | 715 |
| + AC on any number of sources | 735 |
| + linear E, G, F, H, K | 774 |
| + EXP, SFFM, AM, PAT waves; then expressions (B) | 787; 835 |
| + switches; transmission lines; Verilog-A at run time | 860; 905; 950 |

## 4. What the engine must offer

None of it blocks step 1. Each is a row for `docs/REQUESTS.md`, in this order:

| # | Missing today | Why it matters | Size |
|---|---|---|---|
| 1 | **A kernel, replay and the held factor for BSIM4 with body nodes** (`rbodymod=1`), which all 801 transistor cards of sky130's `tt` corner set | Measured: `logic_1k` takes 0.20 s, and **2.04 s** with that one flag. It falls back to VerA's evaluation with replay off. So expect real sky130 decks far from the speeds in our tables, ten times by this one test | research; sky130's own cards are still to be timed |
| 2 | Temperature on a card | 168 decks name one, and every corner run. No entry sets it (`gmin` has one) | small, in `src/vera/` and `vera_map.zig` |
| 3 | A table of current sources in `Circuit` | 89 decks; `ibmpg4t` has 265,944. A library model sees time zero only, so a moving one has no way in | small: right-hand side only |
| 4 | Published columns chosen by the caller (`.save`) | Every unknown is kept at every step: 13 MB a step on `ibmpg6` | small |
| 5 | AC magnitude and phase per source | Today one voltage source at phase zero | small |
| 6 | Terminals on a source's current (F, H, K) | An instance binds to nodes only | medium |

E and G work today through the library's models, but as nonlinear devices. The front end uses them and says so.

## 5. The design

Usage first:

```zig
var deck = try netlist.read(gpa, io, &pool, path, .{});   // files to columns; a refusal names file and line
defer deck.deinit();
for (0..deck.runCount()) |row| {                          // 1, or one per .step, .alter and .temp row
    var job = try deck.build(gpa, &pool, row, machine);   // a Circuit and its Session
    defer job.deinit();
    // advise.ask and run.run, as docs/EXTENDING.md shows
    try deck.write(io, row, &report);                     // the user's names, .save, .meas, the file
}
```

| Stage | In to out | How |
|---|---|---|
| 1. Load | paths to bytes | Each file once, 64 bytes of padding, never copied, folded or pasted. The deck is a list of ranges (file, first card, last card); a `.lib` section is one range |
| 2. Index | bytes to word offsets and card starts | 64 bytes at a time as bit masks. Comments and `+` disappear in the masks, so a continued line is joined for nothing |
| 3. Columns | cards to one table a kind | Fixed node counts by letter. Literal numbers are read here; anything else keeps its card and word for stage 5 |
| 4. Names | 16-byte keys to `u32` | A name of up to 15 bytes is its own key, a longer one a 120-bit hash. Its number is its rank of first appearance |
| 5. Expand | templates and instances to flat columns | A subcircuit is read **once**, with local node numbers. An instance is a base plus an offset: no text, no hash. Equal parameter lists are evaluated once |
| 6. Cards | model and geometry to batches | Only the `.model` a device names is parsed. Equal geometries share a card. `device.prepare` runs across the pool: it is most of the time |
| 7. Hand over | columns to `Builder`, cards to `Session` | Every value the builder asserts on is checked first, with a message. The text's memory is freed before the run |

**Sizes.** Word offsets 8 bytes a word (4 if the end can be found again as fast: to be timed), card starts 4, keys 16, node numbers 4, values 8. Text is worked in pieces
of 256 KB, so a piece and its offsets fit the 512 KB of L2. One arena for the deck.

**One code path.** Pieces and shards are counted from the input's size alone, never from the workers, so 1 and N workers give the same bytes. A small deck is one piece and one shard.

## 6. The techniques you asked for, each with its verdict

| Technique | Where | Verdict |
|---|---|---|
| Minimal data | parse only what is referenced; read a subcircuit once | the largest gain: 1,019 model cards become a handful |
| Data-oriented | one array a field, `u32` numbers, no tree, no string kept | yes |
| SIMD | finding words: 2 to 3 GB/s; names as 16-byte vectors | yes |
| Branchless | comments, continuations, offsets written eight at a time, new or known name as a select | yes. Next to try: sort a piece's cards by letter, so that `smult20`'s mix (1.5 GB/s) reads as fast as a grid (2.6) |
| Threads | text in pieces, names in shards, cards | text 3.1x on 4 cores at 175 MB. Names lose below about 10 MB, so small decks use one shard |
| Prefetch | the name table | **left out**: 7% faster to 10% slower. Shards that fit the cache did the job: 302 to 264 ms on one core, 107 on four |
| A graphics card | none | no: text is short, dependent work, and the whole of it is a fraction of one start of a driver |

## 7. Tests

Each is seen red first and names its oracle.

| What could be wrong | Oracle |
|---|---|
| The masks | a reader that takes one byte at a time (about 120 lines, tests only), on random and real decks, at each of the 64 alignments |
| A number | ngspice's `INPevaluate` rule by hand-made cases and ngspice's own echo; more than 15 digits too |
| **The engine is touched** | `research/vs-ngspice/compare.py` writes each circuit both as an ngspice deck and as our dump. Both must give the same `Circuit`, field by field, and a run with the same bytes |
| Meaning | the corpus: 1,097 decks whose answers come from other tools or closed forms. A file lists each deck as pass or as a named gap; a change either way fails until the file says so |
| Bad input | its 44 `invalid` decks; fuzzing: no panic, no engine assertion, no error outside the declared set, every one with file and line |
| Subcircuits, includes, bins | the same circuit written flat, pasted, split on `+`, in capitals, with comments between, renamed: equal circuits |
| Threads | 1, 2, 4 and 16 workers, and pieces of 64 bytes: the same bytes |
| Memory | every allocation failed in turn; nothing leaked |
| Real decks | CircuitSim90, the IBM grids and a sky130 inverter against ngspice's operating point (fetched, not stored); the decks branch `coverage` collects, in ngspice's own language |
| Speed | the lines of section 8, and a pair in `tests/codegen.zig` for the mask loop |

## 8. Steps

Each is one branch through the whole gate. Its lines are committed before its code.

| Step | Brings | Done when |
|---|---|---|
| 0 | The prototype and the text scan into `research/frontend/`; the lines below; the ideas tried into `docs/research/ideas.tsv` | `check.py` exits 0 |
| 1 | Flat decks: load, index, numbers, names, R C L V M D, `.model`, `.op .dc .tran .ac`, options, `.ic` | same circuit and bytes as the dump on every `compare.py` case; `logic_10k` read and built in at most 1% of its run on one core; `smult20` text stages at most 6 ms |
| 2 | `.param`, expressions, `.subckt`, `.include`, `.lib`, `.if`, bins, unused models never read, cards on the pool | a sky130 inverter agrees with ngspice; two sky130 transistors from call to circuit in at most 15 ms, files already in memory |
| 3 | Every analysis the engine has, `.save`, `.meas`, output, `.step`, `.alter`; the corpus | every deck has a verdict; the count that runs is measured and compared with 469 |
| 4 | Shards for names, HSPICE's rules | `ibmpg6` from text to columns in at most 200 ms on 4 cores (prototype: 150); smaller decks no slower |

All code is written in a worktree of its own (`spice-work/claude/work/cc-<name>`), never in the main folder, where merges run. Builds go through `busy.sh`, times through `timed.sh`.
Before step 3 counts a deck with bipolars, the engine's fault with them must be mended: the lead session reports an operating point given as complete at -330 kV (23 December, not checked here).

| File in `src/netlist/` | Code lines, at most |
|---|---|
| `root` (the calls of section 5), `refusal` | 200 |
| `load`, `index`, `number`, `name` | 700 |
| `card`, `source`, `model` | 700 |
| `expression`, `scope` (parameters, subcircuits, `.if`) | 750 |
| `session`, `measure`, `variant` | 650 |

After step 1 `circuit-core run` takes a deck as well as a dump. After step 3 the coverage work's Python reader (`fetched.py`) can go.

## 9. Left out, until a user's deck needs it

Spectre (one deck of 1,097). HSPICE's optimiser, `.mosra`, `.vec`, S-parameter and W-element fitting. `.control` scripts (skipped with a warning, as ESpice does). Expressions over lanes: once equal
parameter lists are evaluated once, too few are left. A cache of parsed files: 2.3 ms does not need one.

## 10. For the owner

1. **May the front end live in this repository**, as a module above everything? `README.md`, `HANDOFF.md` and `docs/EXTENDING.md` say "no netlist reader here"; the core would keep that rule. The other way is a repository of its own that pins this one.
2. **May the engine change for rows 1 to 4 of section 4?** They are small except the first, which is the one that matters for real kits.
