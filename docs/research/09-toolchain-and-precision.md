# Toolchain and precision

State: 2026-12-22. Reasoning per idea: [precision and toolchain](verdicts/09a-precision-and-toolchain.md), [host levers these notes also name](verdicts/09b-host-levers-in-these-notes.md). Card side: [08-gpu](08-gpu.md).

## The answer

1. **Zig 0.17.1, with Gompute pinned at abd75e4 and named only in `src/base/exec`.** Every kernel body is written once, generic over its lane type. Width 1 is the oracle, wider ones are SIMD, and the card runs width 1 ([r3 toolchain](sources/r3/toolchain/REPORT.md#2a-auto-vectorization-by-disassembly-releasefast-native-cpu)).
2. **Every answer is f64.** The published number is a Newton iterate, not the root, and the next step divides its error by the step size. An error of a millionth of the tolerance became 60 times the current tolerance one solve later ([espice 14](sources/espice/14-precision.md#what-this-repository-already-measured)).
3. **Narrow numbers have three legal places**: a preconditioner, where an f64 residual decides; a level of a statistical estimator, where a later level removes the bias; and the iteration that only answers "converged?". The first is built, the other two were never tested.
4. **Same bits everywhere** come from one body made of IEEE operations: no fused operation unless every target fuses, no table that differs, no atomic sum.
5. The narrow-precision discards were made for a kernel of 26,500 instructions. The straight-line kernel has 1,600 operations, so [ES-DS](verdicts/09a-precision-and-toolchain.md#es-ds-pairs-of-f32-for-f64-values-open-re-judge-fp64-poor-cards-only) needs a new verdict on FP64-poor cards. On the CPU and datacenter cards nothing changes: f32 is only twice as fast there.

## What to do

### Lanes and bits

- Write `fn body(comptime F: type, ...)` with `F.V` as `f64` or a vector, `select` in place of `if`, and no library call that runs one lane at a time ([R3-GEN](verdicts/09a-precision-and-toolchain.md#r3-gen-bodies-generic-over-the-lane-family-taken)). A concrete scalar loop stays scalar on 0.17.1 even with `noalias`: 0 packed instructions counted.
- Choose the width per kernel, by measurement. Width 8 over 4 gave 1.24x on arithmetic and lost where `log1p` was scalar. The table-free straight-line kernels take 86 ns at 8 and 100 at 4 ([R3-W8](verdicts/09a-precision-and-toolchain.md#r3-w8-width-8-as-the-default-discarded-as-a-default)).
- `std.simd.suggestVectorLength(f64)` says 4 on AVX-512 processors that prefer 256 bits. Do not rely on it.
- `exp` and `log`: IEEE operations only, no table ([R5-K5](verdicts/09a-precision-and-toolchain.md#r5-k5-table-free-exp-and-log-taken)). Gompute's device `exp` reads a 2,048-entry table ([r3 toolchain](sources/r3/toolchain/REPORT.md#2b-cuda-without-a-gpu)).
- Zig does not fuse `a*b+c`; the emitted PTX carries `mul.rn` and `add.rn`, and NVIDIA's assembler leaves them separate. Without `.rn` it fuses them (measured without a card, [r4 hardware2](sources/r4/hardware2/REPORT.md#0-bottom-line)).
- Sums that several threads feed are gathered per slot in a fixed order ([ES-RED](verdicts/08a-gpu-runtime-and-evaluation.md#es-red-pull-reduce-in-tape-order-on-the-card-taken)).
- NaN: compare as a class; produced payloads differ between x86 and NVIDIA ([decisions](../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6)).

### Card images

- PTX needs no card and no SDK: the example emits it in one command. Assembling it needs only `ptxas` from the PyPI wheel `nvidia-cuda-nvcc-cu12`. That gives register and instruction counts at build time ([R4-K4](verdicts/08c-gpu-placement.md#r4-k4-kernel-census-at-build-time-open)) and machine code to embed ([R4-SASS](verdicts/08c-gpu-placement.md#r4-sass-ship-machine-code-never-ptx-taken-needed-by-measurement)). Neither is wired into the build; it sets `.sass = false`.
- Derive launch arguments from the entry's signature ([R3-ARG](verdicts/09a-precision-and-toolchain.md#r3-arg-launch-arguments-derived-from-the-kernels-signature-taken), built).

### Build system traps on 0.17

- Call `b.dependOnDirectoryContents` for each globbed directory, or a new file is silently ignored. The call is not recursive.
- Each globbed file is its own module and imports the core by name.
- There is no `b.args`; files go through `b.graph.io`; `std.lang` replaced `std.builtin` types ([r3 toolchain](sources/r3/toolchain/REPORT.md#3-registry-on-the-017-build-system-registry-buildzig-67-lines)).
- Absolute paths in shared options and environments in run steps defeat the cache ([ES-BUILD](verdicts/09b-host-levers-in-these-notes.md#es-build-build-speed-fixes-discarded-nothing-to-fix-where-it-was-looked-for), unchecked here).

### Which numbers may be narrow

| Quantity | Role | Precision | Why |
|---|---|---|---|
| Unknowns, residual, charges and their history, time | answer | f64 | printed or differenced; f32 at a node of 1 uS errs by 60 `vntol` |
| Jacobian and factor on a step that produces the next point | steers | f64 | the published point moves within tolerance, then is divided by the step |
| Jacobian on the confirming iteration | verdict | f32 possible | the update is discarded ([ES-H2](verdicts/09a-precision-and-toolchain.md#es-h2-f32-lanes-on-the-confirming-iteration-only-discarded-es-g4-needs-no-such-guard), untested) |
| Linearisations for AC, noise, sensitivities | answer | f64 | printed |
| Factor of a mesh block used as a preconditioner | preconditioner | f32 | built in N2; needs a scaled condition estimate ([ES-H3](verdicts/09a-precision-and-toolchain.md#es-h3-a-condition-census-in-the-solver-taken-run-once-outside-the-core)) |
| First level of multilevel Monte Carlo | estimator | f32 possible | bias removed by a later level ([B4-f32](verdicts/09a-precision-and-toolchain.md#b4-f32-f32-as-an-estimator-level-discarded-with-r2-b4-it-works-what-it-speeds-does-not), untested) |

Source of the table: [espice 14](sources/espice/14-precision.md#1-which-numbers-are-the-answer), [round 2](sources/lead/RESEARCH-challengers-v2.md#f-architecture-hooks-changes-and-additions-to-round-1s-list).

## What we measured

| Quantity | Value | Basis |
|---|---|---|
| Vector over scalar body, width 4 | 1.70x junction, 1.96x 8-in 12-out body | prototype, [r3 toolchain](sources/r3/toolchain/REPORT.md#5-indicative-timing) |
| Width 4 equals width 1 | all of 4,194,304 elements, two bodies | prototype, [r3 toolchain](sources/r3/toolchain/REPORT.md#2a-auto-vectorization-by-disassembly-releasefast-native-cpu) |
| Table-free `exp`, `log` | 1.01 and 0.78 units in the last place at worst; widths 1, 2, 4, 8 equal | prototype, [r5 evaluation](sources/r5/evaluation/REPORT.md#2-candidates) |
| Our `exp` example, no fused operations | 2.2e-16 relative; PTX with no table and no `fma`; 30 registers | here, [card_entry.zig](examples/card_entry.zig) |
| f64 divide; square root; reciprocal on a card | 22 to 23 instructions, 8 FP64 slots; 26 to 30, 8; 16 to 17, 5 | counted, [r4 for-gpu](sources/r4/hardware2/FOR_GPU.md#3-static-facts-you-can-rely-on-measured-here-with-ptxas-sm_80--sm_89--sm_90) |
| Pair of f32 | 45 to 47 bits; 9 operations a product, 20 a sum | published bounds; toy in [round 2](sources/lead/RESEARCH-challengers-v2.md#a3-delta-anchored-device-contract-stands-on-h1-only-as-a-tolerance-class-kernel-dead-on-h0-and-h2-one-part-is-promoted-b8) |
| Change since an f64 anchor, in f32 | error 7.5e-12 A against 5.6e-10 for plain f32 | toy, [round 2](sources/lead/RESEARCH-challengers-v2.md#a3-delta-anchored-device-contract-stands-on-h1-only-as-a-tolerance-class-kernel-dead-on-h0-and-h2-one-part-is-promoted-b8) |
| f32 factor with refinement, CPU | 2 to 32% slower on every circuit | ESpice-measured, [espice 14](sources/espice/14-precision.md#the-ceiling-and-what-was-measured) |
| f32 derivatives on every iteration | 2 of 616 circuits lost in one form, 4 in another | ESpice-measured, [espice 14](sources/espice/14-precision.md#what-this-repository-already-measured) |
| f32 for early iterates | 38 against 76 ns | prototype, [r5 evaluation](sources/r5/evaluation/REPORT.md#2-candidates) |
| INT8 products per f64 product | 15 to 20 by residues, 36 to 66 by slices | prototype, [round 2](sources/lead/RESEARCH-challengers-v2.md#b3-exact-product-dense-fronts-on-tensor-cores-new-the-owners-narrow-format-lead-applied) |
| Emulated f64 product, order 4,000 | 4.9x native on an L4, 0.24x on an A100, 0.28x on an H100 | measured on cards, [r4 gpu](sources/r4/gpu/REPORT.md#t9-dense-matrix-product-gflops-2n3-over-median-time-of-5) |
| Gompute's tests on 0.17.1 | 75 of 83 pass, 7 skipped, 1 fails against the host's `log10f` | [r3 toolchain](sources/r3/toolchain/REPORT.md#1-gompute-abd75e4-on-zig-0171-zig-build-test) |
| ESpice's solver and VerA's library on 0.17.1 | 287 files compile unchanged; tests linked, not run | [r3 toolchain](sources/r3/toolchain/REPORT.md#4-back-port-cost), [r3 audit](sources/lead/round3-AUDIT.md#e-287-unchanged-files-compile-on-zig-0171-with-zero-errors) |

## Closed, and why

- Pairs of f16 for f32, the owner's first question: 22 bits against 24, and a range without `gmin` ([ES-F16](verdicts/09a-precision-and-toolchain.md#es-f16-pairs-of-f16-for-f32-discarded)).
- Three f32 words, or f64's exact bits from f32 words: one misrounding in about 8,192 operations ([ES-TS](verdicts/09a-precision-and-toolchain.md#es-ts-triples-of-f32-or-exact-f64-from-f32-words-discarded)).
- f64 in the integer pipe: 30 instructions an operation, 2x at most ([ES-I64](verdicts/09a-precision-and-toolchain.md#es-i64-f64-in-the-integer-pipe-discarded)).
- f32 derivatives on every iteration: accuracy, not speed ([ES-G4](verdicts/09a-precision-and-toolchain.md#es-g4-f32-derivative-lanes-on-fp64-poor-cards-open-safe-with-ce-publish-small-on-a-datacenter-card)).
- f32 factor of the whole matrix: slower, and singular at `gmin` nodes ([ES-LUF32](verdicts/09a-precision-and-toolchain.md#es-luf32-f32-factor-with-an-f64-residual-whole-jacobian-discarded)).
- f32 step control: 1.07x at most, and every printed time changes ([ES-LTE32](verdicts/09a-precision-and-toolchain.md#es-lte32-step-control-in-f32-discarded)).
- f32 early iterates: a third of the smaller part of the bill ([R5-F32](verdicts/09a-precision-and-toolchain.md#r5-f32-f32-for-early-newton-iterates-discarded)).
- FP8 carriers, complex exact products, compressed Krylov bases, adaptive block Jacobi: too many products, blocks too small, or no share of the time ([R2-FP8](verdicts/09a-precision-and-toolchain.md#r2-fp8-fp8-or-fp4-tensor-carriers-discarded), [R2-CPLX](verdicts/09a-precision-and-toolchain.md#r2-cplx-complex-products-by-residues-discarded), [R2-CBG](verdicts/09a-precision-and-toolchain.md#r2-cbg-compressed-krylov-basis-frsz2-discarded), [R2-ABJ](verdicts/09a-precision-and-toolchain.md#r2-abj-adaptive-precision-block-jacobi-discarded)).
- Separate `exp` bodies per processor class: replaced by table-free ones ([ES-N4](verdicts/09b-host-levers-in-these-notes.md#es-n4-fma-bodies-of-exp-log-and-pow-per-cpu-class-discarded-replaced)).
- Confirming on an old factor: ruled out by the owner ([ES-C2](verdicts/06c-linear-solver-reuse-solve-sweeps.md#es-c2-confirming-solve-on-the-held-factor-values-only-last-iteration-r5-s7-open-re-judge)).

## Open

- **The bit census** ([ES-H1](verdicts/09a-precision-and-toolchain.md#es-h1-the-bit-census-taken-run-it-decides-four-ideas)): one host build that rounds to k bits and runs the corpus. It decides [ES-H2](verdicts/09a-precision-and-toolchain.md#es-h2-f32-lanes-on-the-confirming-iteration-only-discarded-es-g4-needs-no-such-guard), [ES-DS](verdicts/09a-precision-and-toolchain.md#es-ds-pairs-of-f32-for-f64-values-open-re-judge-fp64-poor-cards-only) and [ES-G4](verdicts/09a-precision-and-toolchain.md#es-g4-f32-derivative-lanes-on-fp64-poor-cards-open-safe-with-ce-publish-small-on-a-datacenter-card) together. Named as the first step in the longest precision study we have, never run.
- **No condition number of any of our matrices is known** ([ES-H3](verdicts/09a-precision-and-toolchain.md#es-h3-a-condition-census-in-the-solver-taken-run-once-outside-the-core)), though the f32 preconditioner's guard rests on one.
- **f32 as the first Monte Carlo level** ([B4-f32](verdicts/09a-precision-and-toolchain.md#b4-f32-f32-as-an-estimator-level-discarded-with-r2-b4-it-works-what-it-speeds-does-not)). It was filed as a card idea; on the CPU it doubles the lanes for 87% of the samples.
- **Fused operations in the factor's tiles** ([ES-N2](verdicts/06a-linear-solver-factor.md#es-n2-fused-multiply-add-in-the-lu-kernels-discarded)). Rejected for breaking equality with the card, which would fuse as well.
- Exact products for tall, narrow updates of rank 24 to 741: nobody has timed that shape ([B3](verdicts/09a-precision-and-toolchain.md#b3-exact-product-fronts-on-tensor-cores-open)).
- Charge changes instead of charge subtraction: more accurate for nothing but an interface change; only nanocoulomb charges need it ([B8](verdicts/02b-assembly-and-reductions.md#r2-b8-charge-change-since-the-last-accepted-point-open)).
- The delta-anchored f32 evaluation on production models ([A3](verdicts/10b-device-evaluation-math.md#r1-a3-delta-anchored-evaluation-in-f32-discarded)).
- Whether table-free functions with fused operations give the same bits on a card ([R5-K5](verdicts/09a-precision-and-toolchain.md#r5-k5-table-free-exp-and-log-taken)).
- One by-value argument block: never launched ([R3-T1](verdicts/08a-gpu-runtime-and-evaluation.md#r3-t1-one-by-value-argument-block-per-kernel-open)).
- Zig 0.18: untested; the compiler exists on a mirror that round 4 used ([R3-Z18](verdicts/09a-precision-and-toolchain.md#r3-z18-move-to-zig-018-open)).
- Contradiction, settled: `espice 05` prices f32 derivative lanes with 80% of the work in derivatives, `espice 14` with 63%, and the straight-line kernel has 51%. Use the last.
- Contradiction, open: ESpice counts the f32 factor's guard as an accuracy number of our own; the brief allows it when derived from the user's tolerances ([brief](sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it), [r3 audit](sources/lead/round3-AUDIT.md#f-the-owners-ruling-against-an-accuracy-number-of-the-simulators-own)). The f32 mesh factor ships under that reading.

- Seven behaviours of the pinned Gompute that fail without an error: [R3-GTRAP](verdicts/09a-precision-and-toolchain.md#r3-gtrap-gompute-behaviours-that-fail-without-an-error-taken) (added by the check, 2026-12-22).

## Where it lives in the code

| Module | Holds | State |
|---|---|---|
| `src/base/core/lanes.zig` | lane family, `laneIndex` | built |
| `src/base/exec/root.zig` `math` | Gompute's functions with equal bits on host and card | built; to be joined by the table-free ones, PLAN 1A |
| `tests/codegen.zig`, `tools/asm_probe.py` | packed code stays packed | built for a few bodies |
| `tests/gpu_oracle.zig` | host and card bits | built |
| `build.zig` `addKernelImages` | PTX for `sm_75`, HSACO for `gfx1100`, no machine code | built |
| `src/solver/linear/torn_krylov/` | the f32 mesh factor | built, pinned only |
| Exact-product front | a named known gap | missing |

Examples: [exact products](examples/precision_exact_product.py), [pairs and changes](examples/precision_double_word.py), [f32 on the confirming iteration](examples/precision_f32_confirm.py), [one body, all targets](examples/card_entry.zig).

## References

| Source | Supplies | Status |
|---|---|---|
| Joldes, Muller, Popescu, TOMS 2017, [hal-01351529](https://hal.science/hal-01351529v3) | pair arithmetic: counts and proven bounds | read by espice 14 |
| Fabiano, Muller, Picot, IEEE TC 2019, [hal-01869009](https://hal.science/hal-01869009) | triple words | read |
| Higham, Mary, Acta Numerica 2022 | Newton with an inexact Jacobian: rate against limiting accuracy | read |
| Carson, Higham, SISC 2018, [eprint](https://eprints.maths.manchester.ac.uk/2562/) | f32 factors refine up to a condition of 1e8 | read, re-checked by the r3 audit |
| Zounon et al., PeerJ CS 2022 | sparse f32 factors rarely reach 2x; subnormals | read |
| Ozaki, Uchino, Imamura, arXiv:2504.08009 | exact products by residues | read |
| Ootomo, Ozaki, Yokota, arXiv:2306.11975 | exact products by slices | read in part |
| Mukunoki, arXiv:2508.00441 | FP8 carriers | read |
| Martínek, Carson, Scheichl, arXiv:2503.05533 | loose arithmetic on coarse Monte Carlo levels | abstract |
| Sibidanov, Zimmermann, Glondu, [CORE-MATH](https://hal.science/hal-03721525v3) | correctly rounded functions | read in part |
| Dekker 1971; Knuth's sum | error-free transformations | not read, cited through others |

Full lists: [espice 14](sources/espice/14-precision.md#references), [round 2](sources/lead/RESEARCH-challengers-v2.md#h-sources), [r3 toolchain](sources/r3/toolchain/REPORT.md#sources).
