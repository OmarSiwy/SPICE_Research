# Round 4, lane `models`: production compact models through VerA on Zig 0.17.1

Machine: 2-core Intel Xeon at 2.30 GHz with AVX-512, shared with six other agents. Zig 0.17.1 from `pip install ziglang==0.17.1`. VerA 0.23.0, copied without `.git` to `round4/models/vera`. Models copied from `repos/espice/models/` (ESpice main).

Labels: **M** measured here, **Em** ESpice-measured, **Vd** VerA's docs, **A** argued. Every timing is CPU time (`CLOCK_PROCESS_CPUTIME_ID`), best of five, ReleaseFast, native CPU, and is indicative: the machine was loaded. Counts are exact.

## 1. Answers in one place

| Question | Answer | Label |
|---|---|---|
| Does VerA build with Zig 0.17.1? | Yes, unchanged. No patch to the build script, the compiler or `lib/` | M |
| Do generated devices compile on 0.17.1 against the contract? | Yes: diode, mos1, bsim4va, psp103, zero errors, in ReleaseFast with value, dual, wrapper and batch families | M |
| Values-only against dual evaluation (brief: 0.37 assumed) | 0.57 to 0.62 on BSIM4, 0.54 to 0.65 on PSP103, by time. 0.22 by operation count | M |
| Does BSIM4 declare `batch_ok`? | No. `ddx()` is the blocker, and the only one | M |
| Lead protocol (brief: 1.8 to 3.5 runs unsorted, 1.06 to 1.30 sorted at width 4) | 2.7 to 3.7 unsorted, 1.00 to 1.10 sorted at width 4, 1.01 to 1.23 at width 8, on a `ddx`-free BSIM4 | M |
| Share in `exp`, `log`, `pow` (ESpice: 9 to 26%) | 15% of a dual `evalQ`, 24% of a values-only one. No `pow` runs per evaluation on this card | M |
| Share in divisions (ESpice: 18%) | At least 16 to 19% of a dual `evalQ`; 22 to 28% of a values-only one | M |
| `evalQ` against `eval` plus `q` | 1.67 to 1.72 times cheaper on BSIM4, 2.05 to 2.08 on PSP103 | M |
| P2 key on BSIM4 | The ten path latches must leave the key and the five charge values must be re-read per instance, or P2 misses on 65 to 86% of equal-voltage pairs after two steps | M |

All BSIM4 and PSP103 numbers are for one card each: the model's defaults with L = 100 nm and W = 1 um (BSIM4: Id 1.38 mA at 1.8 V, 0.37 nA off). A second BSIM4 card (card 3: `rdsmod`, `rgatemod`, `rbodymod`, `igcmod`, `igbmod` set to 1) is quoted where it was run. No foundry card was used.

## 2. VerA on Zig 0.17.1

`build.zig.zon` declares `minimum_zig_version = "0.18.0-dev.349+d924f83bf"`. Zig 0.17.1 does not enforce it for the root package. [M]

| Step | Result on 0.17.1 | Time |
|---|---|---|
| `zig build -h` (compiles `build.zig` and `build/*.zig`) | exit 0, every step listed | 88 s, first use of the toolchain |
| `zig build install` (debug): `vera`, `libvera-vpi.a`, `share/vera/contract.zig` | exit 0, 0 errors | 20.5 s |
| `vera --version` | `vera 0.23.0` | |
| `vera --emit-zig` on diode, mos1, bsim4va, psp103 | exit 0; 1,977 / 2,695 / 23,968 / 23,896 lines | 0.08 / 0.09 / 1.8 / 2.2 s |
| `vera --check` on the four (type-check against the contract with `validate`) | exit 0 | 0.2 to 3.7 s |
| `vera --emit-exe` and `--emit-osdi` on the diode | testbench built and runs; `diode.osdi` written | |
| `zig build test-contract test-base test-kernels test-ir test-analog test-frontend test-device` | all seven compile, run and pass | 51 s and about 60 s |
| `zig build test-elab` | does not compile: two `@embedFile` fixtures live in the `tests/conformance` submodule, which this checkout does not have | |

Notes.

- The build script already allows for both toolchains. `build.zig:26`: "Not standardOptimizeOption: it returns Optimize on 0.17 and ?Optimize on 0.18". So the port size for the build scripts and the compiler is zero lines. [M]
- `test-device` fails one test (`CompilerGone`) when no `zig` is on `PATH`; with the pip binary's directory on `PATH` it passes. That is the environment, not the toolchain. [M]
- Zig 0.17.1 accepts both `-OReleaseFast` and the `-Ofast` / `-Odebug` spellings VerA's driver passes. [M]
- The test steps ran on my instrumented copy (three `std.debug.print` lines, `instrumentation.patch`); the first build and all code generation except the pin trace used the unmodified copy.
- Not tried: a ReleaseFast build of the compiler (the debug binary compiles BSIM4 in 1.8 s), `test-prove`, `test-zigbuild`, `test-verilog`, `test-exe`, `test-vera`, `test-sim`, `test-digital`, `test-vpi`, `test-cli`, `test-unit`, `suite`, `fuzz`, `conformance`, `--emit-so` (it needs a `--dyn` module).

This corrects the brief's item 5 under "Toolchain": "The VerA compiler, generated devices, both build scripts ... are untested" becomes tested for VerA's build script, compiler and four generated devices. ESpice's own build script was outside this lane.

## 3. Generated devices on 0.17.1

A host of about 900 lines (`bench.zig`) imports the device as a module, as `docs/host/minimal-host.md` does, and instantiates `eval`, `q`, `evalQ`, `updateState`, `stateCtl`, `collapse` and `contract.region`.

| Device | Build | CPU time | Errors from generated code |
|---|---|---|---|
| diode | Debug, every measurement | 1 s | 0 |
| mos1 | ReleaseFast, every measurement | 41 s | 0 |
| bsim4va | ReleaseFast: 2 families x 3 entry points, state hooks | 37 s | 0 |
| bsim4va | ReleaseFast: counting family and 8 wrapper instantiations | 44 s | 0 |
| bsim4va, `ddx` zeroed | ReleaseFast: `region`, four batch families, two scalar | 57 s | 0 |
| psp103 | ReleaseFast: timing and counting | 60 s | 0 |

The two compile errors met were in my host (a variable named `i2`, and a recursive `inline fn`). The open question in the brief is closed: generated devices compile on 0.17.1. [M]

Sizes: BSIM4 has 18 unknowns (4 ports, 7 internal nodes, 7 branch flows; the collapse map has 14 entries set on the default card and 8 on card 3), 11 with derivative lanes, 5 charge sites; `Model` is 11,144 bytes (it holds the card, the instance geometry and 487 cached setup reals), `Instance` 144 bytes. PSP103: 19 unknowns, 12 with lanes, 11 charge sites, `Model` 11,656 bytes, `Instance` 24 bytes. [M]

## 4. Measurements

Bias sets, 2,048 points each: **random** (all four terminals uniform in 0 to 1.8 V), **sweep** (Vgs in 64 steps by Vds in 32 steps, source and bulk at 0, through cutoff, linear and saturation; in grid order and shuffled), **logic** (85% at rail combinations with 20 mV jitter, 15% random). These are synthetic; no netlist produced them.

### 4.1 Values-only against dual

`Val` is `RefFamily` with no lanes; `Dual` is `RefFamily(f64, iota)`, one lane per unknown that has one.

| Model, card | Entry | Values, ns | Dual, ns | Ratio |
|---|---|---|---|---|
| BSIM4, card 1 | `eval` | 366 to 391 | 595 to 635 | 0.605 to 0.616 |
| BSIM4, card 1 | `evalQ` | 438 to 465 | 765 to 786 | 0.573 to 0.592 |
| BSIM4, card 3 | `eval` | 415 to 436 | 687 to 715 | 0.604 to 0.614 |
| BSIM4, card 3 | `evalQ` | 493 to 521 | 815 to 863 | 0.596 to 0.604 |
| PSP103 | `eval` | 878 to 928 | 1,561 to 1,619 | 0.54 to 0.58 |
| PSP103 | `evalQ` | 922 to 948 | 1,450 to 1,477 | 0.63 to 0.65 |

Ranges are over the three bias sets. [M]

The brief's 0.37 is ESpice's flop ratio (4,231 of 11,382). By my operation count the ratio is lower still: a BSIM4 `evalQ` executes 1,384 family operations on values and 4,857 lane operations, so values are 0.22 of the total. By time it is 0.57 to 0.62, because the lanes are packed (3.5 lanes per operation on average, one SIMD instruction) while the value half carries every divide and transcendental. [M]

Effect on round 3's P3: its report prices P3 at 0.69 to 0.79 of predictor-Newton for rho = 0.37 and at 0.81 to 0.93 for rho = 0.62. The measured rho for BSIM4 and PSP103 on a CPU is 0.54 to 0.65, so the 0.81 to 0.93 column applies. On a GPU, where lanes are not packed, the flop ratio is the better guide [A, low confidence; the settling measurement is one BSIM4 kernel at both families on a card].

### 4.2 Vector width

Neither production model declares `batch_ok` as shipped. An instrumented build of VerA's code generator traces the first pinned lane in both to `call_operator.zig:235`, the `ddx` operator. `bsim4va.va` has 9 `ddx(` call sites and `psp103.va` 52 occurrences. The other two conditions of `batchOk` are clear for both (no per-timepoint cache, no status latch). With BSIM4's `ddx` calls replaced by `0.0`, the device declares `batch_ok`, `batch_lead` and `batch_inst`. [M] This agrees with ESpice's census (`12-math-and-contract.md`: a `ddx()` in `core` denies 31 of 88 models). VerA's `docs/host/batching.md` still lists bsim4va and psp103 as batch-measured; for the models ESpice ships, that page is out of date.

The width measurements below therefore use the `ddx`-free BSIM4. It is not the shipped model: `Gm`, `Gds`, `Gmb`, `cgg` and the Vds = 0 guard read zero. I did not compare its residuals with the shipped model's.

I wrote a batch family with the lead protocol in two forms: values only (VerA's testbench family, generalised to width W) and with derivative lanes. Scalar baselines on the same binary: 442 to 458 ns values, 768 to 788 ns dual, per `evalQ`.

| Order | Family | W = 4, ns per point | W = 4 speed-up | W = 8, ns per point | W = 8 speed-up |
|---|---|---|---|---|---|
| Sorted by signature | values | 162 to 192 | 2.39 to 2.74 | 179 to 243 | 1.89 to 2.47 |
| Sorted by signature | dual | 345 to 412 | 1.91 to 2.25 | 300 to 397 | 1.98 to 2.59 |
| As given | values | 476 to 753 | 0.61 to 0.93 | 713 to 1,418 | 0.32 to 0.62 |
| As given | dual | 1,019 to 1,438 | 0.55 to 0.76 | 1,180 to 2,188 | 0.36 to 0.66 |

Ranges over random, shuffled sweep and logic. [M]

- Width 8 buys nothing over width 4 on this AVX-512 CPU for the values family and little for the dual one. The binary does use 512-bit registers. VerA's docs say the same of AVX2.
- Every value of every batch checked (64 batches per row, divergent ones included) is bit-equal to the scalar family's. My dual batch family's lanes are not bit-equal to `RefFamily`'s (it has no fused multiply-add); a production family would copy `RefFamily`'s lane arithmetic.
- mos1, which declares `batch_ok` as shipped, behaves alike: 1.3 to 1.8 (values) and 2.2 to 2.4 (dual) sorted at width 4, 0.35 to 0.68 unsorted. Those mos1 timings were taken on the wall clock before I switched to CPU time and are noisier.

### 4.3 Data dependence and the lead protocol

`contract.region` hashes every decision `eval` takes into 16 bits. On the `ddx`-free BSIM4, card 1:

| Set | Distinct signatures in 2,048 points | Largest three shares |
|---|---|---|
| random | 69 | 10.4%, 10.4%, 9.6% |
| sweep | 7 | 42%, 24%, 14% |
| logic | 15 | 24%, 19%, 12.5% |

mos1 gives 63, 7 and 14. [M]

Runs per batch, counted by the protocol itself (it equals the number of distinct signatures in the batch in every case):

| Set | W = 4 as given | W = 4 sorted | W = 8 as given | W = 8 sorted | W = 16 sorted |
|---|---|---|---|---|---|
| random | 3.66 | 1.096 | 6.46 | 1.230 | 1.48 |
| sweep, shuffled | 2.70 | 1.004 | 3.75 | 1.012 | 1.02 |
| sweep, grid order | 1.33 | 1.004 | 1.67 | 1.012 | 1.02 |
| logic | 3.28 | 1.020 | 5.32 | 1.051 | 1.11 |

VerA's ranges (1.8 to 3.5 unsorted, 1.06 to 1.30 sorted at width 4, on generated decks) hold in kind on a production model. Sorting here is by the exact signature of the same point, which is the best case; a host that buckets on the previous iterate's signature will do worse by an amount I did not measure. Break-even is about 2.1 to 2.8 runs per batch at width 4 (speed-up times runs in the sorted rows; the dual family sits at the low end). [M]

A standalone `region` call costs 365 to 431 ns, which is 0.82 to 0.94 of a values-only `evalQ` (VerA quotes 0.25 to 0.74 for other models). On BSIM4 the signature must come from the batched call's own `LeadState`, never from a separate call. [M]

### 4.4 Where an evaluation goes

A counting family wraps `RefFamily` and counts each primitive. Counts per BSIM4 `evalQ`, card 1; the three sets agree within 0.5%:

| Primitive | Per call | Primitive | Per call |
|---|---|---|---|
| `scale` | 278 | `sel` | 50 |
| `addC` | 241 | `sqrt` | 33 |
| `mul` | 174 | `lt`, `le` | 27, 11 |
| `div` | 169 | `exp` | 23.1 to 23.3 |
| `add` | 136 | `log` | 11.5 to 11.9 |
| `sub` | 120 | `pow` | 0 |
| `neg` | 111 | total | 1,384 (4,857 lane operations) |

These are the operations the source path executes; the optimizer removes those a given entry point does not need. Hardware divides: 169 in the values family, 383 in the dual one, because `RefFamily.div` computes `1/b` and `a/b` separately and `log` and `sqrt` each add a reciprocal for their lane. PSP103: 2,222 to 2,286 operations, 8,136 to 8,390 lane operations, 24 to 25 `exp`, 18 to 19 `log`, 7 `pow`, 69 to 71 `sqrt`, 143 to 149 `div` (381 to 395 hardware divides in the dual family). [M]

Cost in place: a wrapper family runs one extra call beside each original, on a perturbed argument so it cannot be merged. The wrapper alone costs nothing (790.5 against 788.5 ns).

| Extra work per `evalQ` | Added to dual (770 to 789 ns) | Share | Added to values (444 to 469 ns) | Share |
|---|---|---|---|---|
| 35 `exp` and `log` | 117 to 122 ns | 15% | 108 to 112 ns | 24% |
| 169 divides | 123 to 147 ns | 16 to 19% | 104 to 124 ns | 22 to 28% |
| 33 square roots | -13 to +9 ns | none seen | | |

Two sets (random, logic). [M] The transcendental share sits inside ESpice's 9 to 26%. The divide figure for the dual family is a floor: it prices 169 added divides, and the dual family runs 383; ESpice's 18% of samples sits at that floor. The extra divide runs beside the original and can share a packed instruction with it, so even the values figure may be low. A profiler would settle it; none was usable here.

Isolated calls in a dependent chain (2.2 ns of harness included): `exp` 13.7 ns, `log` 14.9 ns, divide 5.4 ns, `sqrt` 6.4 ns, `pow` 28 to 67 ns and unstable. [M]

### 4.5 `evalQ` against `eval` and `q`

In the generated source `eval`, `q` and `evalQ` each inline the same `core`; they differ only in what they return.

| Model | `eval` dual | `q` dual | `evalQ` dual | (`eval` + `q`) / `evalQ` | `q` values / `evalQ` dual |
|---|---|---|---|---|---|
| BSIM4, card 1 | 595 to 635 | 678 to 716 | 765 to 786 | 1.67 to 1.72 | 0.55 to 0.57 |
| BSIM4, card 3 | 687 to 715 | 683 to 717 | 815 to 863 | 1.66 to 1.68 | 0.54 to 0.55 |
| PSP103 | 1,561 to 1,619 | 1,413 to 1,441 | 1,450 to 1,477 | 2.05 to 2.08 | 0.58 to 0.61 |

Times in ns. [M]

A charge-only pass is nearly a whole evaluation: on BSIM4 `q` is 0.83 to 0.93 of `evalQ` in the dual family and 0.90 to 0.96 in the values family (both cards). ESpice's note that `q` keeps 34% of the values-only core is a code-size figure; by time it keeps 90 to 96%. So ESpice's finding that the charge core runs up to three times per accepted step is expensive on a production model: each redundant pass costs 0.55 (values) to 0.9 (dual) of a full `evalQ`. The generated file's own comment, "at half the cost", measures 0.58 to 0.60 for BSIM4 and 0.48 to 0.49 for PSP103. [M]

### 4.6 P2 (evaluate each distinct state once) on BSIM4

BSIM4's `Instance` has 18 fields: `mfactor`, `bound_step`, `discontinuity_order`, five `pb__k` and five `pq__k` path latches, and five held values (`qgmb`, `qgmid`, `qgb`, `VxNVt`, `T12`). `core` reads all fifteen latches and held values.

Experiment 1, which fields reach which output. Perturb one field, compare a dual `evalQ` bit for bit at 2,048 random and 2,048 logic points, on three cards:

| Field | Residual value | Jacobian lane | Charge value | Charge lane |
|---|---|---|---|---|
| each of the ten latches | 0 points | 0 | 2,048 of 2,048 | 0 |
| each of the five held values, `mfactor` | 0 | 0 | 0 | 0 |

This confirms by measurement what ESpice read from the source: the latches reach only the charge values. The held values were inert on these three cards; ESpice's reading says a card with other flags reads `VxNVt`, so they stay in the key. [M]

Experiment 2, do two instances at the same voltages have the same bytes. 512 pairs; each pair commits one different point and then the same point, in transient:

| Card | Pairs whose `Instance` bytes differ | `pb` equal | `pq` equal, per latch | Next `evalQ`: charge values differ | Residual, Jacobian, charge lanes differ |
|---|---|---|---|---|---|
| 1 and 2 | 442 of 512 (86%) | 512 | 306 to 434 | 393 (77%) | 0 |
| 3 | 334 of 512 (65%) | 512 | 318 to 512 | 267 (52%) | 0 |

`pq` accumulates `(t - pb) * r` at each commit, so two histories that end at the same point leave it different in the last bits. [M]

Consequences for P2 on BSIM4:

1. A key over the whole `Instance` fails in transient. This is the mechanism behind ESpice's 3% bypass hit rate on BSIM4, "whose instance bytes move every step".
2. The key is the `Model` row, the unknowns `eval` reads (four distinct voltages when the internal nodes collapse) and the held values. The latches leave it. Residuals, the Jacobian and the charge Jacobian are then shared exactly.
3. The five charge values are per instance. Three ways to supply them:
   - a values-only `q` per instance: 0.54 to 0.57 of a dual `evalQ`, so a hit saves at most 43 to 46% and P2's gain per instance is capped near 1.8 on BSIM4 in transient, where the toy model saved the whole evaluation;
   - candidate **M1** below: the device returns the charge before the latch, and the host applies the latch;
   - share the representative's charge: mathematically equal, different in the last bits, so a rounding-class change.
4. In a DC solve no charge is read and P2 behaves as on the toy.
5. PSP103 has no latch and no held value (`Instance` is the three host fields), so its key is the `Model` row and the unknowns. The latch problem is BSIM4's and mos1's (12 `pb`, 6 `pq`), not every model's.

## 5. Candidates

Three small ones, all requests to VerA or the family; none changes the win table by itself.

**M1. Latch-free charge output.** `evalQ` returns, per charge site, the value before the latch (`t`) and the setup constant `r`, or the device publishes ESpice's proposed `field_use` plus a `q0` entry; the host computes `pq + (t - pb) * r` per instance (five multiply-adds). Wins on H0, H1, H2 wherever P2 or bypass hits: it removes the 0.55 `evalQ` re-read. Class: exact, provided the host uses the same operation order. Breaks: a model whose latch arithmetic is not that affine form. ESpice's prior verdict: finding 25 and the `field_use` request in `12-math-and-contract.md`, open. Needs: VerA. Prior art: ESpice N3 (one charge evaluation per accepted step). Kill experiment: host-applied latch against the device's `q`, bit for bit, on the 2,048-point sets after random commit histories; any mismatch kills the exact claim. Evidence: the 0.55 and the field table are measured; the entry point is not built.

**M2. `ddx` as a per-point primitive.** VerA renders `ddx` as `S.con(a.ddxAt(u))`, one scalar per call, which pins lanes. A family primitive that returns the lane as an `Of(0)` value per point would let BSIM4, PSP103 and the other 29 models ESpice counted declare `batch_ok`. Wins on H0: 1.9 to 2.7 per point at width 4 once batches are sorted (measured on the `ddx`-free BSIM4), nothing unsorted. Class: exact. Breaks: when sorting cannot keep runs per batch under about 2.1. ESpice's verdict: its lane evaluation "stopped at one model" for this reason. Needs: VerA code generation and one family primitive. Kill experiment: the batch differential check of VerA's testbench on the real bsim4va with the primitive; then runs per batch on a real transient with previous-iterate bucketing. Evidence: measured on a variant, not on the shipped model.

**M3. One divide per `div` in the lanes.** `RefFamily.div` spends two hardware divides: `a/b` for the value and `1/b` for the lanes. The value needs its own divide to stay exact, so the only saving is a cheaper reciprocal for the lanes, and that changes lane bits. Class: rounding, Jacobian only; values stay exact. Ceiling: the divide share, 16 to 19% of a dual `evalQ`. ESpice's verdict: M2 (`divC`, reciprocals of setup constants) covers the constant-divisor part. Kill experiment: time a family whose lane reciprocal is an approximate reciprocal plus one refinement step; a gain under 5% of a dual `evalQ` kills it. Evidence: share measured, change not built. I would register it as a hook only.

## 6. What I could not do, and what would unblock it

| Not done | Why | Unblocks it |
|---|---|---|
| Batch the shipped BSIM4 and PSP103 | `ddx()` denies `batch_ok` | M2 in VerA, or a model source without `ddx` |
| A foundry card (sky130, PTM) | cards need a SPICE-card reader that maps names and `given` bits onto `Model`; ESpice has one, a minimal host does not | linking ESpice's card reader, or a card pre-lowered to a `Model` literal |
| Real bias distributions and previous-iterate bucketing | no simulator host around the device in this lane | the same host inside a transient loop on one deck |
| Profile by instruction | no `perf` in the container | one `perf record` of `bin/bsim4va_time` |
| AVX2-only build to compare with VerA's notes | time | rebuild with `-mcpu=x86_64_v3` |
| `jac_f32` lanes, GPU kernels of BSIM4 | time; no GPU | emit with `--jac-f32`; PTX emission needs no card |
| VerA's remaining test steps | time; `tests/conformance` submodule absent | check out the submodule, run `zig build test` |
| VerA's measurement notes (`specification/measurements/batched-*.md`) | not in this checkout | the VerA repository at the commit the docs cite |

## Experiments

All under `round4/models/`.

| File | What it does | Key numbers | Run time |
|---|---|---|---|
| `log_01_build_help.txt`, `log_02_build_debug.txt` | VerA's build script and compiler on 0.17.1 | exit 0, 0 errors | 88 s, 20.5 s |
| `log_03_emit_*.txt`, `log_04_check_*.txt` | `--emit-zig`, `--check` on four models | exit 0 | under 4 s each |
| `instrumentation.patch`, `log_06_pin_*.txt`, `log_07_*` | traces the first pinned lane; `ddx`-free variant | `ddx` at `call_operator.zig:235`; `batch_ok` appears without it | 23 s rebuild |
| `bench.zig`, `cfg_*.zig`, `build_host.sh` | the measuring host; one configuration per build | | builds 37 to 60 s CPU |
| `out_bsim4va_time.txt` (`bsim4va`, `cfg_time`) | sections 4.1, 4.5, 4.6 | 0.57 to 0.62; 1.67 to 1.72; 442 of 512 | 18 s CPU |
| `out_bsim4va_cd.txt` (`cfg_cd`) | section 4.4 | 1,384 operations; 15%; 16 to 19% | 20 s CPU |
| `out_bsim4va_noddx_batch.txt` (`cfg_batch`) | sections 4.2, 4.3 | 69 / 7 / 15 signatures; 1.00 to 1.10 runs; 1.9 to 2.7 | 15 s CPU |
| `out_psp103_tc.txt` (`cfg_tc`) | PSP103 timing and counts | 0.54 to 0.65; 2.05 to 2.08 | 18 s CPU |
| `out_mos1_all.txt` (`cfg_all`) | mos1, everything, wall clock | 63 signatures; 1.3 to 2.4 sorted | 40 s |
| `log_14_*`, `log_16_tests.txt`, `log_17_tests_path.txt` | `--emit-exe`, `--emit-osdi`, seven test steps | pass; `test-elab` blocked by the submodule | about 2 min |

The first `out_bsim4va_time.txt` run mapped two internal bulk nodes to the wrong terminal and timed on the wall clock; it was overwritten after the fix and none of its numbers are quoted.

## Sources

Opened this session:

- VerA 0.23.0 tree: `build.zig`, `build.zig.zon`, `docs/host/{minimal-host,families,batching}.md`, `docs/examples/host/host.zig`, `lib/contract/{family,lead,rows,sim_state,gm}.zig` (parts), `src/codegen/device/codegen/{file,call,call_operator,status}.zig` and `float/lanes.zig` (parts), `src/codegen/exe/text/body.zig.txt` (the testbench batch family), `src/zigbuild/check.zig`.
- ESpice development: `docs/perf_research/12-math-and-contract.md` (lines 40 to 56, 452 to 472, 915 to 980), and grep hits in `06-open-issues.md`, `09-after-the-levers.md`, `README.md` for the three-pass charge core.
- `circuit-core-build-prompt.md` (grep), `round3/audit/AUDIT.md` section 5, `round3/prelayout/REPORT.md` lines 91 to 102 (the rho = 0.37 and 0.62 columns).

Seen but not read: VerA's `TESTING.md`, `CHANGELOG.md`, `docs/host/{state,device,tables,linking}.md` beyond grep hits; ESpice `per-step-speed.md`.

Not verified: VerA's measurement notes cited by `docs/host/batching.md` (absent from this checkout); ESpice's 9 to 26% and 18% figures are taken from the brief, not re-opened. No web source was used.
