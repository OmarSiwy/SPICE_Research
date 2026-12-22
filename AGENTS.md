# Agents

Two rules decide everything below: **every test names its oracle**, and
**a change is done only when the gate commands pass by exit code**.
`docs/EXTENDING.md` says where a new thing goes, what it must define and what
must not change; `docs/ARCHITECTURE.md` holds the detail; read them instead of
reading another owner's code. `docs/research/INDEX.md` holds every idea tried
and why it was taken or discarded: search it before proposing one.

## The gate

Run from the repository root, one build at a time:

```sh
python3 -m ziglang build                              || exit 1
python3 -m ziglang build test                         || exit 1
python3 -m ziglang build test -Doptimize=ReleaseFast  || exit 1
python3 -m ziglang build test -Dprobe                 || exit 1
python3 -m ziglang build test-slow                    || exit 1
python3 -m ziglang build bench -Dprobe                || exit 1
python3 -m ziglang build hotpath                      || exit 1
python3 tools/check_style.py src tests bench tools build build.zig || exit 1
```

The release tier, before a release (docs/TESTING.md):

```sh
python3 -m ziglang build test-release -Drelease       || exit 1
python3 -m ziglang build bench -Drelease              || exit 1
python3 -I tools/model_cache.py                       || exit 1
```

- Gate on the exit code. `cmd | tail` swallows it; use `exit "${PIPESTATUS[0]}"`.
- A new test is seen red before it is trusted green.
- `build hotpath` holds today's known fails in
  `tools/hotpath/known.txt`. The list only shrinks: take out what you
  fix; `-- report` prints every check (docs/DECISIONS.md HG1 to HG4).
- Commit as you go with short factual messages. Never rewrite history.
- Edit loop: `python3 -m ziglang build check` type-checks every test root
  without running it.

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
- Only `src/exec/` names Gompute. Only the spine opens a probe region, once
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
  (Gompute, docs/DECISIONS.md V1; VerA, which generates the production
  models, M1).
- Machine limits here: 2 cores and 7 GB shared. One build at a time, no `-j`
  above 2.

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

- An analysis, a technique or a bench case is one new file in
  `src/analysis/`, `src/technique/` or `bench/`. `build.zig` globs the
  directory; nothing else is edited. The contract each file meets is in
  `src/registry/`.
- A module, a suite under `tests/` or a compile-fail case is one entry in
  `build/modules.zon`, placed below everything it imports. `build.zig` is
  not edited for it.
- Anything else you need from another owner's directory is a line in
  `docs/REQUESTS.md`, never an edit to their file.
- Every borrow from ESpice, VerA, Gompute or the research scripts is a row in
  `docs/PROVENANCE.md`.
- A production model is a `.va` file in `models/`, copied byte for byte,
  chosen with `-Dmodels` (docs/DECISIONS.md M2). Everything that names VerA
  is the model library's (`src/vera/`), compiled once per model,
  ReleaseFast, into `libvera_models.a` for every development build, and
  inline only for a release build (`-Drelease`; ML1). The core reaches a
  model only through the ABI (`src/vera/abi.zig`) and
  `src/device/vera_map.zig`, and compiles nothing per model; never edit
  the generated code. Its operating-point fixtures come from ngspice
  through OSDI: `python3 -I tests/fixtures/models/generate.py NGSPICE VERA
  ZIG` rewrites `tests/fixtures/models.zon` and the decks beside the script;
  its transient fixture is a deck of `tests/fixtures/ngspice_transient.py`.
- Build time (2 cores, the default models; docs/DECISIONS.md ML5): `zig build`
  cold 374 s (VerA's compiler 290 s of it, the four model objects about
  60 s, both once per cache); `zig build test` warm 2 to 7 s, 29 to 44 s after
  a core edit (medians 33 and 41 s of seven runs each, the second review,
  docs/REVIEW.md R28), none of it a model: the suites under `tests/` are one test binary per probe setting
  and each module's own unit tests one binary per module, because Zig
  collects `test` blocks only from a compilation's root module; the two
  checks a Debug build takes seconds to run are in `zig build test-slow`.
  `-Dtest-filter=<text>` (repeatable) runs the matching tests only.
  `test -Doptimize=ReleaseFast` cold about 17 min. `zig build check` is
  the edit loop; `zig build check --watch -fincremental` re-checks a
  small edit in 0.6 s here, after a first build of about 5 minutes that
  can meet the memory limit beside another build: run it alone. A second worktree can point `ZIG_LOCAL_CACHE_DIR` at
  this one's cache to skip VerA's compile; nothing else is shared.
