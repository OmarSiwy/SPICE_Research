# DELTA, lane `models`

One default card per model (L = 100 nm), synthetic bias sets, one loaded AVX-512 Xeon. All measured here.

## Facts to add or correct

1. **VerA on 0.17.1: builds unchanged.** Build script, compiler, install: 0 errors, no patch. Seven module test steps pass; `--emit-zig`, `--check`, `--emit-exe` work.
2. **Generated devices on 0.17.1: compile.** diode, mos1, bsim4va, psp103; ReleaseFast; 0 errors.
3. Replace the assumed 0.37: values-only over dual is **0.57 to 0.62** by time on BSIM4, 0.54 to 0.65 on PSP103; 0.22 by operation count.
4. Dual `evalQ`: BSIM4 0.77 to 0.86 us, PSP103 1.45 to 1.48 us.
5. 2.4: shipped bsim4va and psp103 lack `batch_ok`; `ddx()` is the only blocker. On a `ddx`-free BSIM4: 7 to 69 signatures per 2,048 points; runs per batch 2.7 to 3.7 unsorted, **1.00 to 1.10** sorted at width 4, 1.01 to 1.23 at width 8 (VerA: 1.8 to 3.5; 1.06 to 1.30); per point 1.9 to 2.7x sorted, 0.3 to 0.9x unsorted; width 8 no better than 4. A separate `region` call costs 0.82 to 0.94 of a values-only `evalQ`.
6. BSIM4 `evalQ`: 1,384 operations, 4,857 lane operations, 35 `exp` plus `log`, no `pow`, 169 divides (383 in the dual family). In place: transcendentals 15% (dual), 24% (values); divides at least 16 to 19%, and 22 to 28% (ESpice: 9 to 26%; 18%).
7. (`eval` + `q`) / `evalQ`: 1.67 to 1.72 on BSIM4, 2.05 to 2.08 on PSP103. A values-only `q` costs 0.90 to 0.96 of a values-only `evalQ`, not 34%.

## Win-table changes

Pre-layout H0: P3 at 0.81 to 0.93, not 0.69 to 0.79. P2 on BSIM4 in transient saves at most 43 to 46% per hit until M1 exists.

## New or changed hooks

- **M1** latch-free charge output from VerA (exact). **M2** `ddx` as a per-point primitive, unlocking `batch_ok` for BSIM4, PSP103 and 29 more. **M3** cheaper lane reciprocal (rounding, Jacobian only; ceiling 16 to 19%).

## New open decisions

- P2's charges: re-read per instance (exact) or shared (rounding).
- Add M1 and M2 to decision 6.13.

## Confirmed

- BSIM4's ten path latches reach only charge values (0 of 4,096 points change a residual or a lane; three cards).
- VerA's lead-protocol ranges; ESpice's transcendental and divide shares; `ddx` denies `batch_ok`.

## Refuted

- 0.37 as a CPU time ratio.
- A whole-`Instance` bit-equal key for P2: after two steps 65 to 86% of equal-voltage pairs differ in bytes.
- "VerA compiler, generated devices and its build script untested on 0.17.1".

## Still unknown

Foundry cards; real netlist bias; previous-iterate bucketing; AVX2; f32 lanes; GPU; batching the shipped models.
