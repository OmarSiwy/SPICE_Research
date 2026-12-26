# The output layer and the result boundary

`src/output/` writes plots to files and prints `.meas` listings. It began as a copy of ESpice's (`main` at 9578555, docs/PROVENANCE.md); since 26 December 2026 it holds what a deck can reach and nothing else (docs/DECISIONS.md O10). What is left keeps ESpice's bytes and, for `.meas`, ngspice's and C's digits: a change of a digit is a fault.

It reads an analysis only through plain data in `core`. That data is the result boundary: fill it and every writer below works on your analysis.

## What an analysis fills

One type, `core.Result` (`src/core/result.zig`): `plotname`, `varnames`, `is_complex`, `npoints`, `data`.

- `data` is point-major: `npoints * varnames.len` samples, and a complex variable takes two adjacent f64s (real, imaginary). A length that disagrees with the shape is refused (`error.DataLengthMismatch`) before a byte is written.
- Column 0 is the scale: `time`, `frequency`, or the swept name. PSF writes it as the sweep, and every `.meas` pass reads it as x.
- Names carry meaning. The raw writers type a variable from its name (`time`, `frequency`, `i(...)` or `...#branch` is a current, anything else a voltage), `.meas` cards find vectors by label (`v(out)`, `i(v1)`), and Touchstone and CITI need `frequency` followed by `S(m,n)` columns.
- Every slice is borrowed. The analysis (or whoever owns its arena) keeps the result alive until `write` or `Session.publish` returns.

A `.meas` card is a `core.Measure` (`src/core/measure_card.zig`, with `MeasureAnalysis`, `MeasureClause`, `MeasureFunc`, `MeasureOp`, `MeasureRef`): it measures a `.tran`, an `.ac` or a `.dc`. The netlist reader makes them (`src/frontend/measure.zig`).

## Writers

Every writer is `encode(w: *std.Io.Writer, plot)` behind one entry, `output.write(io, path, format, plot)`, which validates, encodes and replaces the file atomically. A `Plot` is a deck title over a `Result`, and for Touchstone the ports' impedances.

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

Touchstone and CITI hold port parameters alone: `circuit-spice` gives them the whole matrix of every `.sp`, whatever the deck saves (`frontend/ports.zig`, `Network`), and ends with `NotSParameterData` where a deck has no `.sp`.

Plots: `output.Session` delivers several plots to one selection in publish order. Formats that hold many plots go into one replacement file renamed once at `finish`, its last call; the others write plot 0 to `path` and plot `n` to `path.<n + 1>`.

Measures: `output.printMeasures` prints a deck's `.meas` cards over a result in ngspice's format, `output.measureValues` returns the values alone. The functions: TRIG/TARG, FIND, WHEN, AVG, MIN, MAX, MIN_AT, MAX_AT, PP, RMS, INTEG, DERIV and PARAM.

## Usage

```zig
const result: core.Result = .{ .plotname = "Operating Point", .varnames = names, .is_complex = false, .npoints = 1, .data = values };
try output.write(io, path, format, .{ .title = title, .result = result });
```

For several plots in one file:

```zig
var session: output.Session = try .init(gpa, .{ .format = .binary, .path = path });
defer session.deinit();
try session.publish(io, plot); // once per plot, in order
try session.finish(io);
```

## Build wiring

Three modules, each an entry of `build/modules.zon`: `core`, `measure` (root `src/output/measure/root.zig`, imports `core`) and `output` (root `src/output/root.zig`, imports `core` and `measure`). `run` and `frontend` import `output`.

`src/core/boundary.zig` re-exports the ten names the layer reads, and `src/core/root.zig` aliases them.

`measure` links libc because one of its tests checks number formatting against C's `snprintf`. The library code calls no libc function.

`zig build test-output test-measure` runs the layer's own tests; the round trip in `tests/output_round_trip.zig` writes a real and a complex table as CSV and as a binary raw file, and reads both back by independent readers.

## Where the layer differs from the house rules

`tools/check_style.py` does not read it. Its tests have no `// ---- tests ----` line above them, four helpers above the tests are the tests' alone, and most tests state their expected values without naming the oracle. Comments cite ESpice's issues (`#28`, `#61`, `#179`). The binary raw writer writes native-endian samples and a fixed date. `fsdb.zig` and `sst2.zig` are structure-only stand-ins for closed vendor formats, marked `ponytail:` in their headers. The tests of `write.zig` write to `/dev/null` and under `.zig-cache/tmp` from the working directory, so they assume a POSIX host and `zig build test` run from the repository root.
