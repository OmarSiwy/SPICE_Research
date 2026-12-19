# Requests

When a builder needs something from another owner's directory, it writes the
request here (who needs what, and why) and codes against the smallest
interface that would satisfy it. Nobody edits another owner's files.

Format: one row per request. The owner answers in the last column.

| # | From | To (owner of) | What and why | Status |
|---|---|---|---|---|
| 1 | foundation | `output` (`src/core/boundary.zig`, `src/output/`) | Fill `src/core/boundary.zig` with one re-export per name `src/core/root.zig` reserves (ARCHITECTURE.md section 7), and add `output` to `module_specs` in `build.zig` with the imports it needs. | open |
| 2 | foundation | `bench` (`bench/`, `tools/bench.zig`) | `tools/bench.zig` lists cases and runs none. Take it over: run each case, fill a `probe.Ledger`, print the TSV and the table that names the weakest region. | open |
| 3 | foundation | every later builder | A new module is one line in `module_specs` (`build.zig`), placed below everything it imports. `build.zig` is the foundation's file: ask here, with the line you need. | standing |
| 4 | foundation | the builder of each caller in the spine | Tighten the function rows of the contract tables in `src/registry/` (`run`, `depends`, `evaluations`, `unknowns`, `assemble`, `build`) once their signatures exist: change `.function` to the exact type in one row. | open |
