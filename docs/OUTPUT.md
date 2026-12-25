# The output layer and the result boundary

`src/output/` is ESpice's output layer, copied from ESpice `main` at 9578555, less the device passes of `.meas`, which the owner had removed on 24 December 2026: nothing called them (docs/DECISIONS.md G9). What is left is ESpice's to the byte but for ten lines of comment (docs/PROVENANCE.md has the proof). The owner declared it done: do not edit it, rename its API or restyle it. If you need something it lacks, write the need in docs/REQUESTS.md.

It reads an analysis only through plain data in `core`. That data is the result boundary: fill it and every writer below works on your analysis.

## What an analysis fills

An analysis fills a `core.Result`, and a `core.QuerySchema` if it wants a format refused before it runs. The other two types are what those are made of.

| Type | File | What it is |
|---|---|---|
| `core.Result` | `src/core/result.zig` | The finished table. Required: `plotname`, `varnames`, `is_complex`, `npoints`, `data`. Optional, each with an empty default: `measured`, `tangents`, `emir`, `soa_count`. |
| `core.Schema` | `src/core/result.zig` | The column layout alone: `varnames`, `is_complex`, `npoints` (null when the point count is not known yet). The layer derives it from a plot (`Plot.schema()`) for its own checks; an analysis does not fill it. |
| `core.QuerySchema` | `src/core/result.zig` | What a query will publish, known before it runs: `kind`, `columns`, `portless`, and for a sweep whose rows can stream, `plotname` and `scale`. `output.validateQuery` takes it. |
| `core.query.Kind` | `src/core/query.zig` | The tag that says which analysis made a result. ESpice's 36 tags, in ESpice's order. |

The rules of the table, which the writers and the `.meas` evaluator rely on:

- `data` is point-major: `npoints * varnames.len` samples, and a complex variable takes two adjacent f64s (real, imaginary). A length that disagrees with the shape is refused (`error.DataLengthMismatch`) before a byte is written.
- Column 0 is the scale: `time`, `frequency`, or the swept name. PSF writes it as the sweep, and every `.meas` pass reads it as x.
- Names carry meaning. The raw writers type a variable from its name (`time`, `frequency`, `i(...)` or `...#branch` is a current, anything else a voltage), `.meas` cards find vectors by label (`v(out)`, `i(v1)`), and Touchstone and CITI need `frequency` followed by `S(m,n)` columns.
- Every slice is borrowed. The analysis (or whoever owns its arena) keeps the result alive until `write` or `Session.publish` returns.
- `Kind` is read in four places: Touchstone and CITI accept only `.sp`; a `.meas` card is evaluated over the results whose tag equals its `analysis`; the `.meas` passes tell the scales of `.tran`, `.tran_noise`, `.dc`, `.ac` and `.sp` apart and treat every other tag alike; a `.meas` listing prints a heading per tag. An analysis with no tag of its own appends one at the end of `Kind` (the values are ESpice's C ABI, so never reorder) and adds its arm to `Kind.transient`.

The measure types ride on the same boundary. `core.Measure` (with `MeasureClause`, `MeasureFunc`, `MeasureOp`, `MeasureRef`, `Check`) is one parsed `.meas` card; this core has no netlist reader, so a caller builds the cards in memory. `core.Measured` is what a card found while its run streamed, `core.Variants` names the sweep row a result came from, and `core.sss` holds the scaled-sigma estimate a listing prints.

## Writers

Every writer is `encode(w: *std.Io.Writer, plot)` behind one entry, `output.write(io, path, format, plot)`, which validates, encodes and replaces the file atomically. A `Plot` is a deck title over a `Result`.

| `output.Format` | Names `parseFormat` takes | File | Plots per file | Needs |
|---|---|---|---|---|
| `.binary` | `binary`, `raw` | ngspice raw, binary body (native-endian f64) | many | |
| `.ascii` | `ascii` | ngspice raw, text body | many | |
| `.print` | `print`, `text` | SPICE3 `.print` table | many | |
| `.csv` | `csv` | CSV (RFC 4180); a complex column becomes `_re` and `_im` | one | |
| `.psf` | `psf` | Cadence PSF ASCII | one | |
| `.touchstone` | `touchstone`, `snp`, `s2p` | Touchstone 1.0, or 2.0 when port impedances differ | one | complex, `frequency`, then a complete `S(m,n)` matrix |
| `.citi` | `citi`, `citifile` | CITIfile A.01.01 | one | complex, `frequency`, at least one `S(m,n)` |
| `.sst2` | `sst2`, `hspice` | HSPICE SST2-style records | one | at most 64 variables |
| `.fsdb` | `fsdb` | a minimal FSDB-style container, not Synopsys FSDB | one | u32 counts, u16 string lengths |

Plots: `output.Session` delivers several plots to one selection in publish order. Formats that hold many plots go into one replacement file renamed once at `finish`; the others write plot 0 to `path` and plot `n` to `path.<n + 1>`. It can also stream a binary raw plot's rows while the analysis runs (`beginStream`, `endStream`) and take sweep points from several threads (`beginSide`, `endSide`).

Measures: `output.printMeasures` prints a deck's `.meas` cards over a result in ngspice's format, `output.measureValues` and `measureOutcomes` return the values alone, `printMeasureStatistics` covers Monte Carlo trials, and `writeMeasureStatistics`, `writeSss`, `writeVariantJson` and `writeJsonNumber` write JSON. The `measure` module also exports `Stream` (cards measured row by row while a transient runs) and `passes` (the per-sample passes, std only, laid out for device lanes).

## Usage

```zig
const result: core.Result = .{ .plotname = "Operating Point", .varnames = names, .is_complex = false, .npoints = 1, .data = values };
try output.validateQuery(format, .{ .kind = .op, .columns = names.len, .portless = false }, title, names);
try output.write(io, path, format, .{ .title = title, .result = result });
```

The middle line is optional and belongs before the run: it refuses a format the result cannot take. For several plots in one file:

```zig
var session: output.Session = try .init(gpa, .{ .format = .binary, .path = path });
defer session.deinit();
try session.publish(io, plot); // once per plot, in order
try session.finish(io);
```

## Build wiring

Three modules, wired as ESpice wires them, each an entry of `build/modules.zon`: `core`, `measure` (root `src/output/measure/root.zig`, imports `core`) and `output` (root `src/output/root.zig`, imports `core` and `measure`). Import them by name. `measure` and `output` sit above `techniques`, `analyses` and `circuit_core` in that file, so any of those can import `output` by adding the name to its own entry; none does yet.

`src/core/boundary.zig` re-exports the sixteen names the layer reads, and `src/core/root.zig` aliases them. The files behind it (`result.zig`, `query.zig`, `measure_card.zig`, `variants.zig`, `sss.zig`, `normal.zig`) are ESpice's, three of them byte-identical and three cut or patched as docs/PROVENANCE.md lists line by line.

`measure` links libc because one of its tests checks number formatting against C's `snprintf`. The library code calls no libc function.

`zig build test` runs the layer's own 75 tests (50 in `output`, 25 in `measure`), the 14 tests of the boundary files inside the `core` test root, and the round trip in `tests/output_round_trip.zig`: a real and a complex table written as CSV and as a binary raw file, read back by independent readers and compared field by field.

## Where the copy differs from the house rules

The layer is ESpice's and stays as it is. These are known and are not defects to fix here:

- `tools/check_style.py` reports 33 findings, all in copied files: 26 files whose tests have no `// ---- tests ----` line above them, and 7 helpers above the tests that only tests call. 28 are in `src/output/`, 5 in `src/core/sss.zig`, `normal.zig` and `measure_card.zig`.
- Most of the 75 tests state their expected values without a comment that names the oracle.
- About 27 `pub` items have no doc comment of their own, most of them re-exports in `src/output/root.zig`, `plot.zig` and `measure/root.zig`.
- Comments cite ESpice issues and files that do not exist here: `#61`, `#179`, `#235`, `#237`, `#239`, `dev/research/lane-batched-simulation.md`, `solver/lane_device.zig`, `analysis/tran/emir.zig`, "performance TODO 06 6.8". In the boundary files, `Variants` names ESpice's `Tolerances.variant`, `Tuning.drop` and `collectParams`, `Kind` names the `Query` union, and `normal.zig` says `numerics.zig` re-exports it.
- `measure/passes.zig` says the build compiles it alone as `measure_scan` for a lane kernel. This build does not; nothing here runs `.meas` passes on a device.
- The binary raw writer writes native-endian samples and a fixed date. `fsdb.zig` and `sst2.zig` are structure-only stand-ins for closed vendor formats, marked `ponytail:` in their headers.
- The tests of `write.zig` write to `/dev/null` and under `.zig-cache/tmp` from the working directory, so they assume a POSIX host and `zig build test` run from the repository root.
