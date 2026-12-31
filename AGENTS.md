# Agents

Two rules decide everything below: **every test names its oracle**, and
**a change is done only when the gate commands pass by exit code**.
`docs/EXTENDING.md` says where a new thing goes, what it must define and what
must not change; `docs/ARCHITECTURE.md` holds the detail; read them instead of
reading another owner's code. `docs/research/INDEX.md` holds every idea tried
and why it was taken or discarded: search it before proposing one.

## Build and test

On NixOS `nix develop` gives every tool named here; `flake.nix` says the
rest (the CUDA shell, ngspice, the decks). Elsewhere: `pip install
ziglang==0.17.1`. `zig` below is `python3 -m ziglang`.

**Share one cache.** Every worktree of a clone, and every agent, builds into
the same one, so that the models, VerA and whatever two branches have in common are
compiled once (`nix develop` sets it; by hand):

```sh
export ZIG_LOCAL_CACHE_DIR=$(git rev-parse --path-format=absolute --git-common-dir)/../.zig-cache
```

**While you edit: seconds, nothing optimized.** Never run the whole of
`test` to see one thing.

| You want | Run | Takes (16 cores, warm) |
|---|---|---|
| Does it compile, everywhere, research programs too | `zig build` (that is `check`), or `zig build check --watch -fincremental` left running | 4 s; 0.6 s |
| One module's tests | `zig build test-sparse_lu` (`zig build -l` lists them) | 2 s |
| The tests of one feature | `zig build test-suites -Dtest-filter=replay.` : any part of `<file>.test.<name>`, repeatable | 6 s after an edit, 1 s for another filter |
| Everything before a commit | `zig build test` | 28 s after a core edit, 1 s with none |

A filter is an argument of the run, so a new one compiles nothing. A
filtered run prints the name and milliseconds of each test it ran; if it
prints none, it ran none.

**When you time: ReleaseFast, one program at a time.** A program costs 100 s
of LLVM on one core, so build the one you need. The models come from the cache.

| You want | Run |
|---|---|
| A timing program of `research/` | `zig build vs-driver -Doptimize=ReleaseFast --prefix <folder>` (`build/modules.zon`, `.drivers`); `-Dprobe` for time by region |
| The command line, the netlist reader's (`circuit-spice`), the bench, the calibration, the hot-path program: one compilation for the five | `zig build programs` |
| The bench's cases | `zig build bench -- <case>...` |

**The gate**, before a merge; GitHub runs the first four on `check/<branch>`. One build at a time, judged by exit code:

```sh
python3 -m ziglang build test                         || exit 1
python3 -m ziglang build test -Dprobe                 || exit 1
python3 -m ziglang build test -Doptimize=ReleaseFast  || exit 1
python3 -m ziglang build bench                        || exit 1
python3 -m ziglang build hotpath                      || exit 1
python3 tools/check_style.py src tests bench tools build build.zig || exit 1
```

- **A release is the same code at ReleaseFast** with the same model
  library: no second link path, no flag of its own (docs/DECISIONS.md ML11).
- `cmd | tail` swallows the exit code; use `exit "${PIPESTATUS[0]}"`.
- A new test is seen red before it is trusted green. It goes into a suite
  under `tests/` (a line in `build/modules.zon`) unless it needs a private
  name: every module with tests of its own is one more binary to link.
- Nothing may make the models compile again but a model, VerA or the target.
  A build step that depends on the core must not be an input of one.
- `build.zig` stays minimal: what can be data is a line of `build/modules.zon`.
- `build hotpath` holds today's known fails in
  `tools/hotpath/known.txt`. The list only shrinks: take out what you
  fix; `-- report` prints every check (docs/DECISIONS.md HG1 to HG4).
- Commit as you go with short factual messages. Never rewrite history.

## Performance

The owner's rules for every change to a hot path, in the order to try them.
A change names the rule it serves and shows the clock before and after:
paired runs on one core and on several, same bytes, or the added error.

1. **Minimal data.** The fastest byte is the one not read. Ask what an
   inner loop reads and drop what it does not use: narrower types, hot apart
   from cold, columns (SoA), one array a field, no pointer where an index
   does. Fit the working set of a loop in L1, of a phase in L2; say its size
   in bytes. Only when the data cannot fit and the order of reads defeats the
   hardware's own prefetcher, prefetch, and keep it only if the clock says so.
2. **Minimal code.** Less code is faster and easier to read. Delete before
   you add; no second path, option or layer without a second case today.
3. **No branch on data** in a loop: sort or split the work so the branch
   goes, else a select, else a mask.
4. **SIMD always.** Bodies are generic over the lane family; a loop that
   stays scalar needs its reason in a comment. Look at the assembly.
5. **What is independent runs in parallel** (the owner, 28 December 2026).
   The items of a loop that do not need one another go to lanes, then to
   cores, then, where they are thousands, to a card; so do whole runs: sweep
   points, corners, Monte Carlo, the tries of a search, frequencies,
   right-hand sides. A serial loop over independent items needs its reason in
   a comment, with the number: its work is less than handing it out costs (a
   meeting is about 1 us, so meet rarely). Where a method waits for its last
   step, look for one that does more work in fewer rounds, and judge both by
   the time to the answer. Work is cut by owner so that a worker reads what it
   wrote; no two workers write one line. Same bytes at every worker count.
   Cores share an L3 in groups: say what crosses one.
6. **The right allocator.** One arena a lifetime, sized before it is used,
   planes on 64 bytes, huge pages for what is large; none in a step.
7. **The card.** Judge every idea on a GPU too: work is cheap there,
   dependence and launches dear. A gaming card (an RTX 3070 here) compares two
   versions of a kernel; it does not price an H100.

Lessons that cost us: counts mislead, rank by the clock; time only on a
quiet machine, in pairs, pinned to cores of one L3. An accuracy claim needs
many kinds of circuit, always (`research/kinds/circuits.tsv` names them: rings
and a resonator among them), and pairs of runs where the time grid moves
(`research/campaign/matrix/paired.py`).

## The method

Binding on every change. It is ESpice's `AGENTS.md`, "The method", restated
for this repository.

### Code

- Answer the six data questions before code. One array per field (SoA), the
  narrowest width the stated range allows, typed `u32` handles with a
  sentinel (`core.Handle`), hot and cold data split, tables sized once from a
  named capacity (`core.Table`), a comptime size assertion on every hot struct.
- One spine per pipeline: ifs up, fors down. Dispatch per batch, never per
  element. A seam needs a second case today and sits on the cheapest rung
  that works: concrete, free function, table, closed enum with exhaustive
  switch, comptime. No speculative abstraction, no dead code, no
  commented-out code, no TODO without a named known-gap test.
- Kernel bodies are generic over the lane family (`core.lanes.Lanes(T, W)`),
  because a concrete scalar loop does not vectorize on Zig 0.17.1. Branches
  are deleted, then made branchless, then vectorized. No allocation in a hot
  path. The width-1 instantiation is the scalar oracle of every wider one,
  bitwise.
- An abstraction on a hot path carries a pair in `tests/codegen.zig`;
  `tools/asm_probe.py` must report FOLDED, IDENTICAL, EQUIVALENT or NEGATIVE.
- APIs start from the caller's code. The caller owns memory and flow. An
  operating error returns to the caller that can decide; a bug hits an
  assertion. Two or more assertions per non-trivial function and a bound on
  every loop.
- Only `src/base/exec/` names Gompute. Only the spine opens a probe region, once
  per batch.
- Files stay under 500 code lines. Every file opens with a `//!` header (in
  to out, what it cites, Contents). Every `pub` item has a doc comment that
  carries a fact its signature cannot. No em dashes, no decorative comments.
  Names are full words.

### Testing

- The oracle is named in a comment on every test and never recomputes the
  answer the way the code does.
- A stubbed body is never a skip. Its test is a named known gap that is
  expected to fail, so an unexpected pass fails the run until the marker goes.
- Determinism is a test: 1 thread and N threads give the same bytes, and
  probe counts are identical for 1 and N threads.
- A file that does not meet a registry contract must fail to compile with the
  message naming the file and the declaration; `tests/compile_fail/` holds
  the cases.

### Builds

- A build is a cache keyed on its declared inputs: every producing step has
  an output argument, every checking step an exit-code check, every file read
  at run time is declared.
- Every dependency is pinned by commit and content hash in `build.zig.zon`
  (Gompute, docs/DECISIONS.md V1). VerA, which writes the production models,
  is a program beside `build.zig`, `core-models`, pinned in `flake.nix`: `nix
  develop` links it there (ML18, ML19).

## Skills

The owner's standards. Read each `SKILL.md` before writing the code it
governs.

| Skill | Use it for here |
|---|---|
| `dod/data-oriented-design` | Every table: the six questions, SoA, widths, handles |
| `dod/zig` | Zig idioms and the zero-cost probe (written for 0.17.0; deviations for 0.17.1 are in `docs/DECISIONS.md`) |
| `dod/assertions` | Contracts, capacities, loop bounds |
| `dod/simd-loops`, `dod/branchless` | Kernel bodies over the lane family |
| `engineering/codebase-clean-code` | Owners, the spine, seams and their rungs |
| `engineering/api-design` | Every `pub` function: usage code first |
| `engineering/code-style` | File order, 500 code lines, `tools/check_style.py` |
| `engineering/doc-comments` | Every `pub` item and every file header |
| `engineering/test-plan`, `engineering/tdd` | Oracles, tiers, red before green |
| `productivity/ponytail` | How little code |
| `hardware/spice-engine` | Stamps, solvers, Newton, step control |
| `hardware/gpu-kernel-optimization` | Device and solver kernels on a card |

## Adding things

- An analysis or a bench case is one new file in `src/analysis/` or
  `bench/`. `build.zig` globs the directory; nothing else is edited. The contract each file meets is in
  `src/analysis/registry/`.
- A module, a suite under `tests/`, a program under `research/` or a compile-fail case is one entry in
  `build/modules.zon`, placed below everything it imports. `build.zig` is
  not edited for it.
- Anything else you need from another owner's directory is a line in
  `docs/REQUESTS.md`, never an edit to their file.
- Every borrow from ESpice, VerA, Gompute or the research scripts is a row in
  `docs/PROVENANCE.md`.
- What `docs/BLOCKED_OPTIMIZATIONS.md` lists is not built, in no form, without the owner's word: read it before you
  begin an optimization.
- A new optimization brings its row in `docs/OPTIMIZATIONS.md`, with its place, its number and the guard that
  fails when it is lost, in the same branch.
- Every idea tried, better or worse, is a row of `docs/research/ideas.tsv` with its verdict for CPU and card in
  `paths.tsv` and its reasoning in `verdicts/`, before the branch is offered; `python3 docs/research/check.py` exits 0.
  Once it is built, the same merge brings its row under "Built from these paths" in `docs/research/INDEX.md`: promised, came, dropped or learnt.
- A production model is a `.va` file in `models/`, chosen with `-Dmodels`
  (docs/DECISIONS.md M2): a copy, corrected where it differs from the C of
  ngspice it was written from (M13; the owner's yes, 24 December 2026). Its
  currents and charges are C's, its partials their slopes. A change is as
  small as it can be, named at the head of the file and in
  `docs/PROVENANCE.md`, and held by a test against ngspice that was red
  before; a file's licence stays as it is. VerA writes it as LLVM IR
  (`docs/MODEL_COMPILER.md`), compiled once per model, at `-O3`, into
  `libvera_models.a`, which every build links (ML1, ML11, ML19). The core reaches a
  model only through the ABI (`src/device/model/abi.zig`) and
  `src/device/model/library.zig`, and compiles nothing per model; never edit
  the generated text. Its operating-point fixtures come from ngspice
  through OSDI: `python3 -I tests/fixtures/models/generate.py NGSPICE VERA
  ZIG` rewrites `tests/fixtures/models.zon` and the decks beside the script;
  its transient fixture is a deck of `tests/fixtures/ngspice_transient.py`.
