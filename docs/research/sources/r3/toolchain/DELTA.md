# DELTA, lane `toolchain`

Zig 0.17.1 from PyPI. 0.18.0-dev not obtainable. All *measured here* unless labelled.

## Facts to add or correct

- Gompute abd75e4 on 0.17.1: `zig build test` gives 75/83 passed, 7 skipped, 1 failed. The failure (`log10f` 2.000 ulp against the host libm, bound 1) is identical on 0.17.0. Host glibc 2.39 dependent, not a toolchain fault.
- §2.3 and §3: `@Int` exists in 0.17.1. ESpice `lanes.zig` compiles unchanged. Delete "it uses 0.18's `@Int`, so back-port it".
- Toolchain item 4, replace with: "ESpice main solver and core files (33 files, 9,981 lines) and all of VerA `lib/` (254 files, 95,588 lines) compile unchanged on 0.17.1; tests linked, not run. Port by copying, run each file's tests first, audit ported hot loops for reliance on 0.18's vectorizer. A generated device imports only `contract`, which compiles."
- Lane width: `suggestVectorLength(f64)` is 4 on AVX-512 Xeons (`prefer_256_bit`). Width 8 was 12% faster on the diode body and 12% slower on the 8-in/12-out body.
- f64 `g.math.log1p` runs one lane at a time on the CPU.
- Registry: `build.zig` must call `b.dependOnDirectoryContents` per globbed directory, or a new file is silently ignored. Each analysis file is a named module and imports the core by module name.
- 0.17 build API: no `b.args`; file access through `b.graph.io`; `std.lang` replaces `std.builtin` types.

## Win-table changes

None.

## New or changed hooks

- Machine file: lane width per kernel, measured.
- Exec layer: device entries may be generated from the element function with one by-value argument block (T1). PTX identical to the 25-parameter form.

## New open decisions

- Explicit kernel parameters or one argument block (T1).
- SIMD f64 `log1p`, lane-exact, in the core or upstream in Gompute (T2).
- Decision 1, reword: "0.17.1 costs almost nothing in compilation; the difference from 0.18-dev is the loop vectorizer and Gompute's spec layer."

## Confirmed

- Scalar concrete loop is not vectorized on 0.17.1; generic vector body is SIMD; Gompute's spec layer equals the hand loop (disassembly).
- PTX (sm_89) and HSACO emitted without a GPU; f64 `exp` is inline.
- Width 4 is byte-identical to width 1 over 4.2 million elements.
- Typed launch from the kernel signature: 61 lines; mismatches are compile errors.
- Two threads: 1.93× to 1.99× on compute-bound bodies.

## Refuted

- "VerA output and ESpice code will not compile unchanged", for everything sampled.
- That `lanes.zig` needs a back-port.

## Still unknown

- Whether the linked ESpice and VerA tests pass on 0.17.1.
- Whether VerA-generated text compiles on 0.17.1 (confidence medium-high).
- Whether a 200-byte by-value kernel argument launches. Settling test: one launch of `raw_mos_block` on a CUDA card.
- Anything on 0.18-dev, including the vectorizer claim.
