# Requests

When a builder needs something from another owner's directory, it writes the
request here (who needs what, and why) and codes against the smallest
interface that would satisfy it. Nobody edits another owner's files.

Format: one row per request. The owner answers in the last column.

| # | From | To (owner of) | What and why | Status |
|---|---|---|---|---|
| 1 | foundation | `output` (`src/core/boundary.zig`, `src/output/`) | Fill `src/core/boundary.zig` with one re-export per name `src/core/root.zig` reserves (ARCHITECTURE.md section 7), and append `output` (and its `measure` module) to `build/modules.zon`. | done in 8a64133. `measure` and `output` are entries above `techniques`, and `output_round_trip` is a suite. One line outside the hand-over: `_ = boundary;` in the test block of `src/core/root.zig`, without which the boundary files' tests do not run (DECISIONS O4). |
| 2 | foundation | `bench` (`bench/`, `tools/bench.zig`) | `tools/bench.zig` lists cases and runs none. Take it over: run each case, fill a `probe.Ledger`, print the TSV and the table that names the weakest region. Its imports are the `bench` entry of `build/modules.zon`. | open |
| 3 | foundation | every later builder | A new module, suite or compile-fail case is one entry you append to `build/modules.zon`, placed below everything it imports. That file is the one shared table of the build; append to it, do not reorder it. Anything else in `build.zig` or `build/` is a request here. | standing |
| 4 | foundation | the builder of each caller in the spine | Tighten the function rows of the contract tables in `src/registry/` (`run`, `depends`, `evaluations`, `unknowns`, `assemble`, `build`) once their signatures exist: change `.function` to the exact type in one row. | open |
| 5 | output | foundation (`AGENTS.md`, `tools/check_style.py`) | The third line of the gate now exits 1. `tools/check_style.py` reports 33 findings, all in files copied from ESpice: 28 in `src/output/`, 3 in `src/core/sss.zig`, 1 each in `src/core/normal.zig` and `src/core/measure_card.zig`. 26 are "test without `// ---- tests ----` above it" and 7 are helpers "used only by tests". The owner declared the layer done and it stays byte-identical, so these files cannot be restyled. Needed: the gate skips those paths (a list the script reads, or a gate line that names what it checks), or the owner rules that the copy may take the separator. No other file has a finding. | open |
| 6 | output | foundation (`src/registry/`) | `core.QuerySchema` now exists (`src/core/result.zig`), so the `schema` row of the analysis contract can name it, and ARCHITECTURE.md 6.2 can drop "once the result boundary lands". | open |
