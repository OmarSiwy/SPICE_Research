# Round 3, lane `toolchain`: build-order step 1, compiled

**Everything below was compiled on this machine.** Zig 0.17.1 came from PyPI (`ziglang==0.17.1`, installed with `pip install --target` into the workspace; binary `round3/toolchain/zig017/ziglang/zig`, `zig version` prints `0.17.1`). Zig 0.17.0 (`ziglang==0.17.0.post0`) was installed beside it for one comparison. **Zig 0.18.0-dev was not obtainable** (step 7), so nothing here is measured on 0.18.

Machine: 2 cores, Intel Xeon @ 2.30 GHz with AVX-512, glibc 2.39, no GPU. Labels: *measured here* unless stated.

## Verdict

The 0.17.1 decision is workable as written, and cheaper than the brief says.

| Brief's claim | Result |
|---|---|
| Gompute abd75e4 builds on 0.17.1 | Confirmed. One test fails, identically on 0.17.0; it compares against the host libm |
| A concrete scalar loop is not auto-vectorized on 0.17; a generic vector body is SIMD | Confirmed by disassembly |
| `emitKernels` produces PTX without a GPU; f64 `g.math.exp` compiles into it | Confirmed |
| A comptime wrapper can derive launch arguments from the kernel signature | Confirmed, 61 lines |
| `build.zig` can glob a directory and generate the registry | Confirmed, with one 0.17-specific trap |
| ESpice `lanes.zig` "uses 0.18's `@Int`, so back-port it" | Refuted. `@Int` is a 0.17.1 builtin; the file compiles unchanged |
| "VerA output and ESpice code target 0.18-dev and will not compile unchanged" | Refuted for everything sampled: 0 errors in 287 files, about 105,600 lines |

## 1. Gompute abd75e4 on Zig 0.17.1 (`zig build test`)

Exit 1. `Build Summary: 20/22 steps succeeded (1 failed); 75/83 tests passed (7 skipped, 1 failed)`. Wall 1 min 42 s.

The single failure, verbatim:

```
error: 'device.math.test.f32 exp, log, log2 and log10 match libm to 1 ulp' failed:
         f32 vs libm:
           expf      1200015 pts, worst 0.000 ulp at 0x0.0p0
           logf      1200015 pts, worst 0.000 ulp at 0x0.0p0
           log2f     1200015 pts, worst 0.000 ulp at 0x0.0p0
           log10f    1200015 pts, worst 2.000 ulp at 0x1.2dd712p-1
       gompute/src/device/math.zig:2038:13: in report
                   try std.testing.expect(d.worst <= bound);
```

- The test compares Gompute's `softLog10f` with the host libm loaded by `dlsym`, with a bound of 1 ulp.
- On **Zig 0.17.0 the same test fails with the same numbers** (same point, same 2.000 ulp; 75/83 passed, 7 skipped). So it is not a 0.17.1 regression. It depends on the host libm (glibc 2.39 here). Why the owner's machine passes is *argued*: a newer glibc with a correctly rounded `log10f`; not verified.
- Every code-generation check passes on 0.17.1: the CPU assembly comparison (`gompute-codegen-check`), the NVPTX probe and the AMDGCN probe.
- A core that depends on Gompute does not run Gompute's tests, so this does not make the core's `zig build test` red.

Extra, not asked: **Gompute main** (c88f108, v1.0.0, declares 0.18.0-dev.349) also builds on 0.17.1. 38/42 steps, 56/63 tests pass, 7 skipped, 0 test failures. The two failing steps are both AMD-only: the 0.17.1 compiler crashes (`signal SEGV`) compiling `tests/no_contract.zig` for `amdgcn-amdhsa gfx1100`, and one assembly check expects `v_permlanex16_b32`.

## 2. The spike (`spike/`, depends on the Gompute copy)

One element function per kernel, `fn body(comptime F: type, …)`, with `F = Lane(W)`: `F.V` is `f64` at W = 1 and `@Vector(W, f64)` otherwise. Bridge to Gompute's `anytype` bodies: `lanes.Of(@TypeOf(x))`.

### 2a. Auto-vectorization, by disassembly (ReleaseFast, native CPU)

| Function | Instructions | Packed `pd` | Scalar `sd` | Note |
|---|---|---|---|---|
| `hand_scalar_axpb` (`out[i] = a[i]*b[i] + c`, `noalias`) | 49 | 0 | 20 | unrolled ×4, `vmulsd`/`vaddsd` only |
| `hand_vector_axpb` | 58 | 4 | 21 | `vmulpd ymm`, `vaddpd ymm`; scalar tail |
| `g.Kernel(concrete zip, .cpu)` axpb | 49 | 0 | 20 | same counts as the hand scalar loop |
| `g.Kernel(generic zip, .cpu)` axpb | 75 | 4 | 21 | same packed loop |
| `hand_scalar_diode` / spec concrete | 48 / 48 | 2 / 2 | 17 / 17 | calls `softExp` |
| `hand_vector_diode` / spec generic | 203 / 203 | 64 / 64 | 38 / 38 | identical counts |

- **Confirmed:** the trivially vectorizable concrete loop stays scalar on 0.17.1 even with `noalias`. The generic vector body is SIMD. Gompute's spec layer compiles to the hand-written loop in both cases.
- **Lane width is 4, not 8, on this AVX-512 CPU.** `std.simd.suggestVectorLength(f64)` returns 4 because LLVM marks the CPU `prefer_256_bit` (`lib/std/simd.zig:19-20`). An explicit `Lane(8)` does use `zmm`.
- No function contains an FMA instruction. Zig does not contract `a*b+c`. The PTX likewise has `mul.rn.f64` and `add.rn.f64` and no `fma`.
- **Width 1 is a usable oracle.** Over 4,194,304 elements the width-4 result is byte-identical to width 1 for the diode body (f64 `exp`) and for all 12 outputs of the 8-in/12-out body (`exp`, `log1p`, `sqrt`, division). `g.Kernel(generic, .cpu)` is byte-identical too.
- **f64 `g.math.log1p` is not SIMD.** The width-4 device body calls `softLog1p` four times per iteration. `exp` has an inline packed path plus per-lane `softExp` calls.

### 2b. CUDA without a GPU

`emitKernels` with `.cuda = .{ .gpu = .{ .name = "sm_89" }, .sass = false }` and `.hip = .{ .gpu = .{ .name = "gfx1100" } }`.

- **PTX is produced:** `.version 7.8`, `.target sm_89`, 1,229 lines, 49 kB, 7 entries (`raw_diode`, `diode_zip_scalar`, `diode_zip`, `axpb_zip_scalar`, `axpb_zip`, `raw_mos_block`, `raw_mos`). Copy: `spike_kernels_sm89.ptx`. An HSACO (29,160 bytes) is produced too.
- **f64 `g.math.exp` compiles into it**, inline and table-driven (`exp_tab[2048]`), with no external call. `raw_diode` and the spec-layer `diode_zip` have the same instruction histogram (22 `add.rn.f64`, 16 `mul.rn.f64`, 1 `div.rn.f64`, 1 `min.f64`).
- Device objects compile in 93 ms (NVPTX) and 218 ms (AMDGCN); the host executable in 19 s.
- At run time `AutoKernel(diode_zip)` selected `.cpu`, and `RawKernel(…, .cuda).init(0)` returned `error.InitFailed`. No crash.

### 2c. Device-evaluation-shaped kernel: 8 input and 12 output buffers

Two forms of the same body, both emitted:

| Form | Kernel signature | PTX parameters | Host side |
|---|---|---|---|
| c1, explicit | 20 × `g.GlobalPtr(f64)`, `len: u64`, 4 × `f64` | 25 `.param` | a `[25]*anyopaque` array |
| c2, block | one `extern struct { in: [8]u64, out: [12]u64, len: u64, p: P }` by value | `.param .align 8 .b8 raw_mos_block_param_0[200]` | one pointer |

- c1 and c2 have identical instruction histograms (60 `mul.rn.f64`, 46 `add.rn.f64`, 10 `div.rn.f64`, 8 `ld.global`, 12 `st.global`, 25 `ld.param`). The block costs nothing in the generated code.
- c2 is produced by a comptime function `Entry(NI, NO, P, body)`. One generic entry serves every element function of shape `fn(comptime F, [NI]F.V, P) [NO]F.V`; nothing per kernel is written by hand.
- Not run. Whether the driver accepts a 200-byte by-value argument through Gompute's `launch` is *argued* (CUDA C++ kernels take structs by value). Confidence: medium-high. Settling measurement: launch `raw_mos_block` on any CUDA card and compare with the width-1 host columns.

### 2d. Typed launch (`spike/src/exec.zig`, 61 lines)

`Launch(name, backend, kernel_fn, block)` reads `@typeInfo(@TypeOf(kernel_fn)).@"fn".param_types`, maps `[*]T` to `*Col(Buffer, T)` and scalars to themselves, builds the argument tuple with `@Tuple`, and fills Gompute's `[]Arg`. It works because the kernel root is also compiled for the host, where `g.GlobalPtr(T)` is `[*]T` and unused bodies are not analysed.

Mismatches are compile errors, verbatim:

```
src/main.zig:243:42: error: expected type '*exec.Col(runtime.cuda.Buffer,f64)', found '*exec.Col(runtime.cuda.Buffer,f32)'
src/main.zig:243:31: error: missing tuple field with index 6
```

Limits: `g.GlobalPtr` has no const form, so inputs and outputs are not distinguished by type; the block size must be the same comptime constant in `globalIdX` and in the launch.

## 3. Registry on the 0.17 build system (`registry/`, `build.zig` 67 lines)

`build.zig` lists `src/analysis/*.zig`, sorts the names, writes `registry.zig` (enum, table, one `contract.conform(...)` per file) with `addWriteFiles`, and adds each analysis file as a named module. Proven:

- Two conforming files build and run. A third, copied in with `build.zig` untouched, appears in the enum.
- A file without `run` fails the build:
  `src/contract.zig:20:13: error: src/analysis/noise.zig: missing declaration `pub fn run(x: f64) f64``
- A wrong signature fails with:
  `error: src/analysis/noise.zig: declaration `run` has type `fn (f32) f32`, expected `pub fn run(x: f64) f64``

**The trap.** 0.17 caches the configure phase. Without `b.dependOnDirectoryContents(b.path("src/analysis"))` a new file was **silently ignored**: the registry kept three entries after a fourth file was added. With the call it is picked up. The call is not recursive.

Build-system and std differences met (all in 0.17.1's `lib/std`):

| Area | 0.17.1 |
|---|---|
| Process model | configure and make are separate (`lib/compiler/configurer.zig`, `lib/compiler/Maker`); configure output is cached |
| Configure dependencies | `b.dependOnDirectoryContents`, `dependOnDirectoryMetadata`, `dependOnFileContents`, `dependOnFileMetadata` |
| File access in `build.zig` | through `std.Io`: `b.graph.io`, `b.root.root_dir.handle.openDir(io, …, .{ .iterate = true })`, `it.next(io)`, `dir.close(io)` |
| `b.args` | gone: `error: no field named 'args' in struct 'Build'` |
| `std.builtin` types | under `std.lang` (`std.lang.Optimize`, `std.lang.CallingConvention`), as Gompute's `build.zig` uses |
| Run-step arguments | `addFileArg2`, `addOutputFileArg2(…, .{ .prefix = … })`; `b.findProgram(.{ .names = … })`; `b.runFallible` (seen in Gompute's `build.zig`) |
| `build.zig.zon` | `.name` is an enum literal; `.fingerprint` is required and a wrong one is an error that prints the right value |
| Containers and writers | `std.ArrayList` is unmanaged (`.empty`, `append(allocator, x)`); `std.Io.Writer.Allocating` |
| Type info | `.@"fn".param_types` is `[]const ?type`; `.@"enum".field_names`; builtins `@Int @Tuple @Struct @Fn @Pointer @Union @Enum @EnumLiteral` exist |
| Entry point and time | `pub fn main(init: std.process.Init)`; `std.time` has constants only, clocks are `std.Io.Clock` / `Timestamp.now(io, clock)` |

Design consequence: the generated file lives in the cache, so it cannot import source files by relative path. Each analysis file is its own module and must import the core by module name.

## 4. Back-port cost

Method: `zig test --test-no-exec` on 0.17.1, so every test block is analysed, code-generated and linked. **The test binaries were not executed**, in keeping with the read-only rule. "Compiles" is measured; "passes its tests" is not.

| Source (unchanged) | Files / lines | Errors on 0.17.1 |
|---|---|---|
| ESpice main `src/solver/lane/lanes.zig` | 1 / 183 | 0 |
| ESpice main `sparse_lu.zig` and `lu_replay.zig` with their closure (`lu_factor`, `lu_panel`, `lu_census`, `order`, `subtree`, `amd`, `order_ws`, all of `src/core`) | 33 / 9,981 | 0 |
| The same ten solver files under `std.testing.refAllDecls` | | 0 |
| ESpice `src/core/root.zig` as its own test root | | 0 |
| VerA `lib/contract.zig` with `lib/contract/` | 27 / 7,509 | 0 |
| All of VerA `lib/`: `base`, `diag`, `kernels`, `frontend`, `sim`, `osdi_dyn` | 254 / 95,588 | 0 |

- **Error categories: none.** No builtin, no std API and no language construct in these files is missing from 0.17.1.
- **Effort for these files: copy them.** First act after copying: run each file's tests on 0.17.1.
- **VerA-generated device.** VerA's build gives a generated analog device one import, `contract` (`build/devices.zig:58`); a digital one also gets `sim` (`:106`). Both compile on 0.17.1. Neither tree contains a generated device and VerA was not run, so the generated text itself is untested. Confidence that it compiles unchanged: medium-high. Settling check: generate one device with VerA and `zig test` it against `lib/contract.zig` on 0.17.1. Nothing is known to need changing.
- **Not tested:** the VerA compiler (`src/`), the rest of ESpice, and both `build.zig` files.
- **The real cost is speed, not compilation.** Code written on 0.18-dev may rely on the loop vectorizer. On 0.17.1 it compiles and is scalar (section 2a). Every ported hot loop needs an audit.

## 5. Indicative timing

n = 4,194,304 elements, best of 4, ns per element. Shared two-core VM; indicative only.

| Body | 1 thread | 2 threads |
|---|---|---|
| `axpb`, scalar | 1.958 | 1.164 |
| `axpb`, width 4 | 1.571 | 1.100 |
| diode (f64 `exp`), scalar | 5.134 | 2.654 |
| diode, width 4 | 3.011 | 1.664 |
| diode, width 8 | 2.649 | 1.439 |
| diode, `g.Kernel(concrete, .cpu)` | 5.117 | 2.649 |
| diode, `g.Kernel(generic, .cpu)` | 3.166 | 1.700 |
| 8-in/12-out body, scalar | 36.007 | 18.138 |
| 8-in/12-out body, width 4 | 18.345 | 9.310 |
| 8-in/12-out body, width 8 | 20.481 | 10.368 |

- Vector against scalar: diode 1.70× (width 4) and 1.94× (width 8); device body 1.96× (width 4) and 1.76× (width 8); `axpb` 1.25×, memory-bound.
- Two threads against one: 1.93× to 1.99× on the compute-bound bodies.
- Width 8 wins on one body and loses on the other. Width belongs in the machine file, per kernel.

## 6. Zig 0.18.0-dev

Not obtainable. PyPI has no 0.18 pre-release (`pip index versions ziglang --pre` lists 0.17.1 as newest). GitHub API access to `ziglang/zig` is not enabled in this session, and ziglang.org is not reachable from the shell. Steps 2 and 5 were therefore not repeated on 0.18-dev. The statement that 0.18's vectorizer makes a plain loop as fast as the spec layer is unverified here.

## 7. Candidates

**T1. Generated device entry with one argument block** (section 2c).
- Idea: `Entry(NI, NO, P, body)` emits the raw kernel; the argument is one `extern struct` of column addresses, length and parameters. The host launch and the CPU loop come from the same `body`.
- Wins: H1 and H2 equally; it is plumbing. It removes the per-kernel signature, the only place a launch can disagree with a kernel.
- Breaks: columns of mixed element type need a typed block; total argument size is bounded by the driver (unverified figure, not opened).
- Class: exact. ESpice verdict: none found; not a performance lever.
- Needs: device contract exposes fixed input and output column counts per model.
- Prior art: Gompute's own spec layer flattens `Params` the same way.
- Kill experiment: one launch of `raw_mos_block` on a CUDA card that fails to load or returns different bytes.
- Evidence: PTX measured here; GPU behaviour argued.

**T2. Lane-exact SIMD f64 `log1p`** (and `expm1`, `tanh`).
- Idea: a packed body for `log1p` in the core or in Gompute's `g.math`, bit-identical to the scalar body.
- Wins: H0. The width-4 device body gained only 1.96×, with four `softLog1p` calls per iteration.
- Breaks: lane exactness must be kept, or the width-1 oracle is lost.
- Class: exact if lane-exact, otherwise rounding. ESpice verdict: not checked.
- Kill experiment: replace `log1p` in `mosEval` with a packed version and time it; under 1.2× gain kills it.
- Evidence: call count measured here; gain not measured.

## Experiments

| Script or command | Measures | Key numbers | Run time |
|---|---|---|---|
| `zig build test` in `gompute/` on 0.17.1 (`gompute-test-0171.log`) | Gompute abd75e4 on the chosen toolchain | 75/83 pass, 7 skipped, 1 failed (`log10f` 2.000 ulp against host libm) | 1 min 42 s |
| the same on 0.17.0 (`gompute-test-0170.log`) | whether the failure is a 0.17.1 regression | identical result | 1 min 55 s |
| `zig build test` in `gompute-main/` on 0.17.1 (`gompute-main-test-0171.log`) | Gompute main on 0.17.1 | 56/63 pass, 0 test failures; 2 AMD-only steps fail | 23 s |
| `spike/`: `zig build -Doptimize=ReleaseFast` | spec layer, raw kernels, PTX and HSACO emission | 11/11 steps; PTX 1,229 lines, 7 entries | 21 s |
| `objdump` of `spike` (`spike_017.dis`) | packed against scalar instructions per loop | scalar loop 0 packed; vector loop `ymm` | under 1 s |
| `spike/zig-out/bin/spike 4194304 4` (`spike_run_n4M.log`) | oracle identity and timing | table in section 5; all identity checks true | 3.6 s |
| `zig build -Dbad-launch=true` (`bad_launch.log`) | launch mismatch is a compile error | two messages in section 2d | 3 s |
| `registry/`: `zig build run`, add and remove files (`registry_bad.log`) | generated registry and conformance check | messages in section 3; stale without `dependOnDirectoryContents` | about 10 s in all |
| `zig test --test-no-exec` on copies in `backport/` (`backport_*_0171.log`) | compile errors of ESpice and VerA sources on 0.17.1 | 0 errors in every unit | about 3 min in all |

## Sources

Opened this session:
- Zig 0.17.1 standard library and compiler support files in the installed wheel: `lib/std/Build.zig`, `lib/std/simd.zig`, `lib/std/zig/BuiltinFn.zig`, `lib/std/Io.zig`, `lib/std/process.zig`, `lib/compiler/`.
- Gompute at abd75e4: `README.md`, `build.zig`, `skill/gompute/SKILL.md`, `docs/build.md`, `src/root.zig`, `src/device.zig`, `src/host/raw.zig`, `src/host/kernel.zig`, `src/core/spec.zig`, `src/core/interface.zig`, `src/device/math.zig`, `examples/`.
- ESpice main and VerA files listed in section 4; VerA `build/common.zig`, `build/devices.zig`.
- Linuxiac, "Zig 0.17 Programming Language Lands With Reworked Build System", https://linuxiac.com/zig-0-17-programming-language-lands-with-reworked-build-system/ (published, dated 4 October 2026): configure and build-graph execution are separate processes in 0.17; LLVM 22.1.8.

Seen in search results but not read: zeli.app and byteiota pages on Zig 0.17; ziglang.org devlog 2026.

Not verified: the Zig 0.17.0 and 0.17.1 release notes; that `ptxas` or the driver JIT leaves `mul.rn`/`add.rn` unfused; the CUDA limit on kernel argument bytes; which glibc version makes Gompute's `log10f` test pass.
