# Circuit-solver core: research digest, plan and build brief

You are building the core of a new SPICE-class circuit simulator in Zig. This brief carries the research already done, the decisions already taken, the architecture, and the build order. Read it once in full. Sections 2 and 3 exist so you do not rediscover or re-argue what is settled.

## 1. Goal and ground rules

**Deliver** a clean, compiling skeleton of the solver core only, plus the docs that justify it. No SPICE/netlist reader: input is an in-memory circuit description built through an API.

The five properties, in the owner's words: (1) data-oriented, (2) minimal logic, (3) maximum-performance core, (4) drop-in analyses and techniques, with solvers swappable only within a purpose, (5) use every FLOP the hardware has: SIMD, threads and all cores on CPU, plus the GPU, (6) a bench on the side with known cases, each of which can be run to name the weakest region of the simulator for that case (4.11).

**Rules of work**

- Never read a repository in the main context. Send a subagent and take back a digest (findings, paths, branch names, short snippets only where exact code matters). Use subagents freely for research and implementation.
- Reuse before inventing. ESpice holds working solvers, kernels and a large body of measured research; its code is not the cleanest, so port the ideas into a better structure. Record every borrow as file, branch and commit in docs/PROVENANCE.md.
- Follow the house method written in ESpice's `AGENTS.md` ("The method"). The parts that bind here: answer the data questions before code, one array per field, typed `u32` handles, hot/cold split; a seam names what varies and sits on the cheapest rung that works; dispatch per batch, never per element; branches are deleted, then made branchless, then vectorized along a lane axis; an oracle is named before the code it checks; files stay under 500 code lines. The skills that file lists (data-oriented-design, codebase-clean-code, api-design, code-style, doc-comments, ponytail, simd-loops, branchless, assertions, test-plan, tdd, zig, spice-engine, gpu-kernel-optimization) are the owner's standards: load them first. If they are not installed, read them from the `skills/` folder of https://github.com/OmarSiwy/NixOSConfig.
- **The output layer is already written.** Copy ESpice `main:src/output/` (commit 9578555) into `src/output/` unchanged; the owner wrote it to be independent of the engine. It reads results through `core.Result`, the query schema and the measure types, so take those definitions from ESpice `main:src/core/` as the result boundary of this core instead of designing a new one.
- Do not stop for approval. Where a decision could go either way, take the default in section 6, and log it with the alternative in docs/DECISIONS.md.

## 2. What is already known

### 2.0 How far to trust it

Four research rounds and two independent audits stand behind this section.

| File | Holds |
|---|---|
| `RESEARCH-challengers.md` | Round 1: candidates A1–A14 against the incumbent |
| `RESEARCH-challengers-v2.md` | Round 2: critique, candidates B1–B8, precision survey, lower bounds |
| `round3/<lane>/REPORT.md` and `DELTA.md` | Round 3, nine lanes: `toolchain`, `netlists`, `formulations`, `prelayout`, `timescales`, `hardware`, `crossfield`, `literature`, `sources`. Candidate prefixes T, N, F, P, S, H, X, L |
| `round3/audit/AUDIT.md` | An independent rerun of every round-3 script, 26 citation checks, and the reconciled state this section follows. Where it and a report disagree, the audit is right |
| `round4/<lane>/REPORT.md` and `DELTA.md` | Round 4, nine lanes: `models` (BSIM4 and PSP103 through VerA on Zig 0.17.1), `oracle` (BSIM4 decks on ngspice 45.2, with `fixtures.json`), `bigdesigns` (six designs to 795k unknowns, real power grids), `dynamics` (nonlinear multirate, a PLL), `crossfield2`, `references`, `hardware2` (static kernel counts, server CPUs), `gpu` (stand-in kernels on rented cards), `gpu2` (ESpice itself on a card). Prefixes M, O, G, D, Y, K, U |
| `round4/audit/AUDIT.md` | The second audit: reruns, the stand-in GPU logs checked against the claims, 25 citations re-opened, and a list of what not to adopt. This section follows it. It does not cover `gpu2` |

Evidence labels used below: **measured** (counts on toy circuits, on a synthetic matrix family, or on real extracted structure), **measured on a card** (round 4, stand-in kernels), **ESpice-measured**, **ESpice-model** (its A100 predictions; its own held-out error is up to 30% of a deck wall), **published**, **argued**.

What exists: counts; one compiled toolchain spike; real sky130 extracted structure to 795k unknowns with synthetic device values; a counting method that reproduces ESpice's own recorded factor sizes within −3% to +18%; ngspice wall-time splits with BSIM4 on generated decks; VerA and its generated BSIM4 and PSP103 devices built and timed on Zig 0.17.1 (one default card each); and the first GPU numbers. **Round 4 ran stand-in CUDA kernels on a rented A100, H100 and L4, and then ESpice itself (its `development` branch, CUDA kernels for 9 of its 88 models) on A100s and one H100: about 41 GPU-minutes in all, against unidentified cloud cores whose speed varied by up to 1.45× between containers. Section 2.6 gives the numbers and what is still open. The ESpice runs came after the second audit; their headline numbers were checked against the raw logs only.** What does not exist: production-model Jacobians on an extracted design (so every torn-Krylov iteration count is on synthetic values), any wall time for the candidates, a measured server host.

### 2.1 The formulation and analysis collection (`circuit-sim-by-hand/`)

Your own research, and the source of truth for the catalogue.

| File | Use it for |
|---|---|
| `README.md` | The analysis-by-formulation matrix (N native, E extra work, X not practical), maturity labels, limits of the numbers |
| `00-shared-example.md` | The shared circuit and its variants (§5), five custom models, the device contract f, q, g, c, S (§2), requirement codes R1–R11 (§6), reference results (§4) |
| `formulations/01…12`, `analyses/01…13` | One technique or analysis each, with strengths, weaknesses and a worked example. Each analysis opens with the R-codes it needs |
| `complexity/01-cpu-and-gpu-complexity.md` | Cost formulas in the symbols N, m, z, z_LU, I, T_s, S, N_f, P, M, p, and the GPU principles |
| `scripts/` | The Python behind every number |

Limits to carry forward: no GPU was available; the transistor models are static; of the 46 marks † (cited from memory), 39 are now confirmed against an index, 1 is corrected (Pelgrom 1989 is pp. 1433–1439), 4 rest on a secondary bibliography, 1 on its title and 1 is unreachable; none was read in full (`round4/references/REPORT.md` holds the corrected bibliography). The PNOISE figure in A09 is now confirmed by two further in-house routes (20.9988 nV/√Hz against 20.9989–20.9991 by sideband injection, and a Monte Carlo ratio of 1.0144 ± 0.0014 against 1.0122), though not against another simulator.

Round 3 tested the alternatives and confirmed the collection's conclusion: **charge/flux MNA (F03) is the only technique to register.** Sparse tableau costs 4.7–6.0× the factor work with 800× worse conditioning, the loop form 3.4×, and MONA lowers the index as claimed but buys no speed (measured).

### 2.2 ESpice (https://github.com/Scouren/ESpice)

A working simulator by the same owner: Zig 0.18.0-dev.349, device models from VerA, kernels through Gompute. Three branches matter.

| Branch | Holds |
|---|---|
| `main` (9578555) | The shipped engine, about 132k lines under `src/`: `src/solver/` (Gilbert–Peierls sparse LU with frozen-pattern replay, BBD, GMRES, GCRO-DR, JFNK, lane LU), `src/device/` (per-type SoA batches, device and lane kernels), `src/analysis/` (every analysis, the session scheduler, `gpu/`) |
| `development` (a5364cd) | Not a superset of `main`: about 206k lines, a different front end, and solver files that differ. It holds the research: `docs/perf_research/` (19 notes; start at its README), `dev/research/` (6 notes), `dev/wip/` (5 unmerged patch series), `dev/digital-bridge/`, and `TODO.md` whose Part B answers the mixed-signal and post-layout questions with counts. Also TR-BDF2, nonlinear matex, TICER, nested dissection, stale-LU GMRES, the placement price and machine file, and `src/core/design.zig` with `src/core/plan.zig`, the circuit-input contract to start the in-memory API from |
| `dev/integration` (6ff136e) | `src/device/points.zig` (W instances per call), `src/solver/kernels/lane_lu.zig`, the first `calibrate` |

**Read first, by subagent:** `development:docs/perf_research/README.md`, `07-prior-work.md`, `08-placement.md`, `11-lever-gate.md`, `16-gpu-parity.md`, `18-lever-verdicts.md`; `development:TODO.md` Part B; `development:dev/research/per-step-speed.md`; `main:TESTING.md` and `AGENTS.md`. `round3/sources/REPORT.md` has a porting map from each part of section 4 to the ESpice files that implement the closest thing.

**Measured facts to design around** (RTX 4060 Laptop and i9-14900HX unless stated; counts, not wall time, where the source says so):

| Fact | Source |
|---|---|
| The 4060 has about a third of the P-cores' FP64 rate. A GPU thread runs one device instance about 120× slower than a CPU core, so a model type with under about 100 instances stays on the CPU | `perf_research/README.md`, `docs/using/gpu.md` |
| Fixed costs: about 40 µs per device evaluation round trip, 1.3–1.5 ms per device LU call, bus about 11–13 GB/s, driver start about 311 ms, first JIT of a large model image 15 s to 1,001 s | `per-step-speed.md`, `08-placement.md` |
| Placement by measured wall, against 8 laptop P-cores: tiny decks CPU; 1k–2k-instance decks tie; 10k-transistor post-layout wins only when the LU also moves (up to 1.89×); transient lanes lose at 1,024 points (0.51×) and win at 8,192 (1.54×). Lane cost is affine: a 2.54 s floor plus 0.844 ms per lane against 1.78 ms per point on the CPU, so the crossover is near 2,700 lanes. OP, AC, PSS and HB lanes lose (0.27–0.39×) | `08-placement.md` §2 |
| Device-LU bar, as source constants: n ≥ 10,000 and (F ≥ 50M multiply-adds, or F/n ≥ 500 with F ≥ 5M). Host LU runs 0.4–0.8 ns per multiply-add | `08-placement.md`, `per-step-speed.md` |
| Post-layout with dense fill: the host LU is at least 50–76% of wall. The operating point is 23–44% of wall on three 10k decks | `per-step-speed.md` §2, `perf_research/README.md` |
| The same split on ngspice 45.2 with KLU (generated decks, one BSIM4 card, 2 ps step cap). Pre-layout: device evaluation is 83–88% of the transient at 1k transistors and 77–81% at 10k. Post-layout: the LU bound holds for thick decks only (factor 62% on SRAM 10k, 41–56% at 1k); on thin decks (chain, ring) factor plus solve is 20–23% and 21–29% goes to restamping extracted R and C every iteration. Operating point: 26–30% on a 10k chain (193 iterations, gmin stepping) | measured, `round4/oracle` |
| CPU evaluation threads: 3.3× on BSIM4 and 1.8× on PSP103 at 8 threads, nothing on cheap models. The cap at 8 lanes is a constant; a code comment says flat or worse past 8 on this hybrid CPU, and it was not measured under the current engine. At 8 lanes the stamp reduce is 18% of cycles plus 11% spin | `per-step-speed.md`, `04-levers-cpu.md`, `09-after-the-levers.md` |
| Bypass hit rate: 3% on BSIM4 whose instance bytes move every step, 85% on a CMOS chain. ngspice's tolerance-keyed BSIM4 bypass skips 15–32% of evaluations and buys 8–15% of pre-layout transient time at 0–15% more iterations | `per-step-speed.md`; measured, `round4/oracle` |
| `exp`, `log`, `pow` are 9–26% of one thread; step bookkeeping is 16–20% of a transient outside the Newton phases | `perf_research/README.md` |
| Mixed-signal: a Verilog flip-flop cost 15% more Newton iterations than its analog twin; with two VerA patches, 8% fewer. Rejections per waking crossing fell from 7.00 to 1.00 | `TODO.md` Part B §4.1, `dev/digital-bridge/README.md` |
| TR-BDF2: 165 accepted steps against the trapezoid's 583 on a 52-edge pulse, with no order drop or step cut after a breakpoint, but not at matched accuracy: its 165 steps came with 3.8 mV of error, and ngspice's trapezoid and Gear both take 584 points and 1,168 iterations at 1.94 mV on that deck. It refuses stateful devices today | `TODO.md` Part B; measured, `round4/oracle` |
| TICER RC reduction: 1,004 rows to 128 on a ladder; a mesh reduces little. Nested dissection: 9.87e9 to 4.10e9 flops on a 3D grid. Block low-rank on 2D RC Schur blocks: 0.13–0.20 of dense flops and 0.19–0.26 of bytes, with 8–11 GMRES iterations; barely anything on 3D. On two real transistor-level factors the measured ranks give 0.60 and 0.74 of dense flops at 1e-4, 0.90 and 0.96 at 1e-8 | `TODO.md` Part B; measured ranks, `round4/crossfield2` |
| Multirate: the fast set is 0.005–2.9% of rows; 24.5× fewer unknown-solves on a two-timescale deck; fails its oracle on an RC ladder | `dev/research/multirate.md` |

**Why events are slow** (ESpice's own answer): locating the event (reject, land on it), restarting the integrator (order drops to 1, next step cut to a tenth), and one global timestep that makes every unknown pay for one node's event.

**Closed there, with measurements. Do not re-propose without meeting the stated reopen condition.**

- From `07-prior-work.md`: chord Newton; stale-LU GMRES and Anderson (reopens when the factor costs more than about 10 solves; that bar is met on real post-layout structure, where a factor costs 93–555 solves on six designs above 70k unknowns); quadratic predictor; partial refactor (the redo reach holds 99% of flops); BTF on post-layout (one strongly connected component); level-structure nested dissection (116× fill; a multilevel partitioner reopens it, and section 2.5 uses one); f32 host factor with refinement (lost 2–32%); JFNK as default; nonlinear elimination of internal nodes; CUDA graph capture of the evaluation chain (under 0.5%); speculative retry lanes; dense LU for small n (2–4× slower than sparse replay); a confirming solve on the held factor (C2, rejected by the owner); solve and update at lane scale (C5); exact latency for the charge and limit passes (N6).
- From `TODO.md` Part B: one LU across two GPUs; the stale-LU GMRES knob on every circuit measured; the one-solve linear tier as built (unsound). That last item does not close ESpice's exact lever C3, one confirm per factor on linear circuits.

**Three rules from ESpice that shape the new core**

- *Lever classes.* Every alternative path declares one class against the reference path: **exact** (same operations, same order; bitwise oracle), **rounding** (one summation order changes), **tolerance** (moves within Newton or LTE tolerance), **mode** (changes the published iterate, the acceptance test or the time grid; needs its own oracle).
- *The published-iterate rule.* ESpice's corpus encodes ngspice's iterates and time grid, which is why parareal, waveform relaxation, Rosenbrock and TR-BDF2 were closed there as defaults: each is a mode. That constraint belongs to ESpice's oracle set, not to this core (decision 6.5).
- *No accuracy number of the simulator's own* (`11-lever-gate.md`). Accuracy is SPICE's own option set (`reltol`, `abstol`, `vntol`, `chgtol`, `trtol`, `gmin`, the pivot and iteration limits); a lever that is safe only under a new accuracy number does not ship. Several candidates below need such a number. Whether the rule carries over is decision 6.1, and it is the first one to settle.

### 2.3 Gompute (https://github.com/OmarSiwy/Gompute)

| Version | Zig | API |
|---|---|---|
| v1.4.0, commit abd75e4 (2026-10-23) | "0.17.0 exactly" per its README; builds on 0.17.1 (below) | Spec layer: `g.map`, `mapTo`, `zip`, `mapIndexed`, `reduce`, `sum/min/max`, `gather`, `scatter`, `Fused`; run with `g.Kernel(spec, .cpu \| .cuda \| .hip)` or `g.AutoKernel(spec)`. Also `g.RawKernel` for hand-written kernels, graphs, streams, pinned memory. `Context.info()` is in the source at this commit but undocumented there |
| main, renumbered v1.0.0 (c88f108) | 0.18.0-dev.349 | Raw kernels only. Commit b8a2213 removed the spec layer (its README calls it the generated kernel layer) because Zig 0.18's loop vectorizer made a plain CPU loop as fast |

Facts that decide the design (from `skill/gompute/SKILL.md` and `OVERHEAD.md` at abd75e4, and from the round-3 build):

- **A plain loop over a concrete body is scalar machine code on Zig 0.17.1; a body generic over a vector type is SIMD.** Confirmed by disassembly. Per ESpice's notes a loop that calls `g.math` does not vectorize on 0.18 either, so the lane family is needed on any toolchain.
- Kernels are one-dimensional. `zip` takes two inputs, so device evaluation (many inputs, many outputs) is a raw kernel on the GPU. Parameters cross by value; no pointers or slices.
- GPU `scatter` with duplicate indices is nondeterministic. A raw kernel's launch arguments are not checked against its signature; the spec layer's are typed.
- f64 runs at 1/64 of the f32 rate on consumer NVIDIA cards. Per the v1.0.0 changelog, HIP compiles and links but has never run on AMD hardware.
- `g.math` gives the same bits on CPU, GPU and at comptime; its vector forms run f64 `exp`, `log` and `pow` 1.7–2.6× faster per element than its scalar forms. f64 `log1p` runs one lane at a time on the CPU.
- Costs: first driver init 220–255 ms (0.29 ms after a background warm-up); `run()` 12.3 µs at n = 1,024 and 834 µs at 1M because it copies both ways every call; a bare launch plus sync 4.8 µs; about 1.5 µs per extra queued launch. The GPU wins only when data stays on the device.
- Gompute supplies SIMD and GPU. It has no thread pool: threads are the core's job.

### 2.4 VerA (https://github.com/Scouren/VerA)

Version 0.23.0, declared for Zig 0.18.0-dev.349. It compiles Verilog-A, Verilog-AMS and digital Verilog into a device that is **Zig source**, checked against one contract file (`lib/contract.zig`, documented in `docs/host/`).

- Required declarations: `U` (unknowns), `num_ports`, `Model`, `Instance`, and `eval(S, x, model, inst, sim)` returning one residual row per unknown. `q` returns one charge per `ddt` site; `evalQ` returns both from one pass.
- Every entry point is generic over a **scalar family** `S` chosen by the host: f64 or f32 derivative lanes, only the lanes each row needs, one point or a SIMD vector of points. Derivatives come from forward-mode differentiation through the same arithmetic, so the Jacobian cannot disagree with the residual.
- `Model`, `Instance` and `State` are plain structs the host lays out. `contract.validate` and `validateHost` turn a broken device or host into a compile error when the host opts in. The same file compiles for NVPTX and AMDGCN.
- State protocol: `updateState` at an accepted point (it may return `request_reject_at`), `stateCtl(.commit)` and `stateCtl(.revert)`, `nextBreakpoint`, `limit` with read and write masks, correlated noise generators.
- Batching many points per call: `batch_ok`, `batch_lead`, `batch_inst`. `batch_ok` is denied by any pinned lane, of which `ddx()` is one cause. A data-dependent branch goes through a **lead protocol**: the first unfinished point steers and a point that disagrees runs again. In netlist order that costs 1.8–3.5 runs per batch, slower than scalar; after sorting a batch by the model's region signature it costs 1.06–1.30 at width 4 (VerA's docs).
- **Digital presents the same interface.** A `.v` module becomes a contract device (`lib/sim/rt/device.zig`, `State.zig`). Inside, it runs its own event engine and discrete state; to the host its events are breakpoints and reject requests, and its digital-to-analog bridge stamps inside Newton. There is no second simulator to synchronise with.
- A `field_use` declaration (which instance fields reach the residual, the Jacobian, the charge) already exists on branch `field-use-limit-reads-134`.
- **Measured in round 4 on Zig 0.17.1** (one default card per model, synthetic bias sets, a loaded 2-core Xeon; ratios, not absolute times). The shipped `bsim4va` and `psp103` do not declare `batch_ok`; `ddx()` is the blocker. On a `ddx`-free BSIM4 variant the lead protocol costs 2.7–3.7 runs per batch unsorted and 1.00–1.10 sorted at width 4 (1.01–1.23 at width 8), which is 1.9–2.7× per point sorted and 0.3–0.9× unsorted. Values-only over dual evaluation by CPU time is 0.56–0.62 on BSIM4 and 0.67–0.72 on PSP103, not the 0.37 flop ratio earlier rounds assumed. `eval` plus `q` costs 1.64–1.72 (BSIM4) and 1.89–1.96 (PSP103) times one `evalQ`. BSIM4's `evalQ` is 1,384 operations with 35 `exp` or `log` and 169 divides (383 in the dual family). Its ten path latches reach only charge values.

### 2.5 The state of the research

**Hardware classes**

- **H0**: CPU only. The measured reference is one laptop; no server has been measured (decision 6.8). Server sockets list 0.46–1.6 TB/s of memory bandwidth, the order of an A100's, so a server host may change H2 cells; that is argued, not measured.
- **H1**: FP64-poor consumer GPU. f64 runs at 1/61 of the f32 rate on the RTX 4060 (ESpice-measured) and at 1/49 on an L4 (measured on a card).
- **H2**: full-rate-FP64 datacenter GPU. Measured FP64:FP32 is 1:1.99 on an A100 and 1:1.83 on an H100. The two differ by 1.5–1.9× on bytes and 3.4× on evaluation, so the machine file prices each card, not the class.

**The rule for H2** (confidence high, by roofline): full-rate FP64 does not make a kernel FP64-bound. A sparse factor's update does about 0.25 flop per byte against balance points of 2.3–5.1, and ESpice's A100 model has every recorded kernel bound by a chain of dependent steps or by bytes through index tables. On H2 flops are nearly free; depth and bytes are what cost. Round 4 confirmed it on cards with stand-in kernels: a saturated batched refactor and a 16,384-right-hand-side solve use 2–4% of the FP64 rate on an A100 and an H100. The one exception is device evaluation, which is arithmetic-bound (a BSIM4-sized stand-in). **Free lanes = single-call time / (F × price per pair-lane)**, where the price is bytes per pair over the card's stream rate (table 2.6). ESpice's single-call time on a datacenter card is still unknown, so its free-lane count is too.

**Win table.** Each cell: winner; evidence; confidence.

| Problem class | H0: CPU | H1: consumer GPU | H2: datacenter GPU |
|---|---|---|---|
| Pre-layout, single circuit | Incumbent; ESpice-measured, and evaluation is 77–88% of ngspice's transient; medium | Incumbent on the host; high | The host at 1k transistors (0.77–0.87×), the card at 10k (2.6–2.7×); ESpice on an A100 and an H100 against 8 host cores, one generated BSIM4 deck; measured on a card; low to medium |
| Pre-layout sweeps | Incumbent lanes; high | Transient lanes past about 2.7k–4.8k points against 8 laptop cores; medium | Transient lanes from about 1.6k points: 0.74–0.80× at 1,024 points and 2.3–2.6× at 8,192 (ESpice on an A100 and an H100, a 26-device BSIM4 deck, bytes equal to the CPU's); measured on a card; medium. The model's 3.1–4.1× is corrected: half the wall at 8,192 points is host-side lane set-up. OP, AC, PSS and HB lanes lose because the host binds; high |
| Cold operating point | Incumbent; P4 is a candidate; toy; low. The incumbent's real cost (ngspice, BSIM4 chains): 31, 82, 291–390 and 454–552 iterations at 50, 200, 1,000 and 10,000 stages, 1,511 at 200 stages with a mid-rail input | same | same |
| Post-layout, single run | Nested-dissection direct (0.38–0.55 of AMD's flops on six designs of 73k–795k unknowns); high. One candidate, N2: 6.8–17.5× on three logic designs, 2.9–12.8× on two memory arrays, 1.6–2.1× with half the gates switching; 17–42 iterations, 49–81 under stress; multiply-add counts with synthetic device values; low to medium | same, on the card above the LU bar; medium | Evaluation on the card with the LU on the host: 1.2–1.3× on `sram_bsim4_10k` (ESpice on an A100 and an H100, against 8 host cores). Moving the LU to the card adds nothing on the A100 (1.17×) and gives 1.61× on the H100; the model's 1.61–2.66× for this deck is corrected; measured on a card, one deck; low to medium. Stand-in kernels: one right-hand side is 9–30× slower than one core with a row schedule and 2.2–8.9× slower with inverted supernode blocks; the card passes one core at 4–64 right-hand sides |
| Post-layout corners and mismatch | Per lane; low | same | B2 is a candidate at 2.0–2.7×; low |
| Widely separated time scales | Incumbent; S4 is registered for autonomous circuits; medium. S1 with a stamp-based ledger (D1) saves 5.4–9.2× unknown-solves on three toys with an ideal rail, 0.5–2.5× in device evaluations once a resistive rail is shared, and misses its error bound on a sample-and-hold (4.2–5.2×); hook | Incumbent; high | Incumbent; high |
| Mixed-signal | B5; toy plus ESpice counts; medium. Not for oscillator-driven loops: on one behavioural PLL TR-BDF2 needs 1.6× the trapezoid's Newton iterations and plain transient miscounts cycle slips at reltol 1e-3; there S4 with phase events (D5) is the candidate; toy | B5 | B5 |
| Periodic and RF | Incumbent; medium | Incumbent; high | Incumbent; high |
| Ensemble moments | B4; toy; structure medium, magnitude low (590× at 400 mismatch parameters on one 120-unknown cascade, DC) | B4; low | B4; low |
| Ensemble tails | Importance sampling; published; medium | same | same |
| Noise at one instant | A6; toy; medium | A6 | A6 |
| Stationary noise | Incumbent; high | same | same |
| Parallel-in-time | Nothing | Nothing | Hooks only (B6, X6); low |

**Register these.** Each keeps a measured fallback to the incumbent and a kill experiment (in its report).

1. **Nested-dissection ordering for thick blocks** (exact class). It needs 0.38–0.55 of minimum degree's flops on six real designs above 70k unknowns.
2. **B5 step machine** (mode): TR-BDF2 chosen by cost, events located on the step's interpolant, and a defect audit. From 10 to 10,000 gates it took 2.0–3.7× fewer steps with zero event rejections (toy). The audit must carry its charge between slabs, or the error is 2.3–4.7× worse.
3. **A6 adjoint sampled noise** (analysis), with event records that carry what a jump needs on mixed-signal trajectories.
4. **B4 multilevel Monte Carlo on a shared factor** (estimator), with a point-set interface and an importance-sampling plug-in for tails. Its "1.68× above the floor" holds only for independent sampling with the linear control variate. Scrambled Sobol cut level-1 variance 15–53× at 64–1,024 lanes on a six-parameter toy (X4); keep independent sampling as the default until decision 6.7.
5. **One torn-Krylov solver, N2** (tolerance), not a default. Tear linear meshes into their own block, factor it in f32 as a preconditioner, lump coupling capacitors into the cell-block factor, refactor the rest, run flexible GMRES in f64 on the exact Jacobian, fall back to direct. B1 (the same without lumping) fails its own fill test on all six designs above 70k unknowns and is not registered. N2 misses round 3's 30-iteration kill line on the largest designs, so its kill test needs restating (decision 6.12).
6. **P1 and P2 bypass** (P2 exact at bit-equal keys). P1 admits the first Newton iterate, which is 33–43% of evaluations and never eligible today. P2 evaluates each distinct device state once: 13× fewer evaluations on an SRAM, 2.1× on an inverter chain, nothing on analog (toy model). On BSIM4 a whole-`Instance` key fails in transient (65–86% of equal-voltage pairs differ in bytes after two commits): key on the model row, the unknowns read and the held values, and re-read the per-instance charges, which costs 0.54–0.57 of a dual `evalQ` until VerA offers a latch-free charge output (4.4).
7. **P4 operating-point initialiser** (mode in its path, same acceptance test): solve strongly connected components in wave order, then ordinary Newton. 4–9 evaluations per instance where the continuation ladder took 92–1,531 or failed (toy model; the incumbent's limiting was a simplified port).
8. **S4 warped envelope** for autonomous circuits: 127 Newton iterations where the unwarped envelope took 6,281 on a VCO toy; a published method. Leave room for D5 (the envelope exposes its phase and crossing times, so a digital input can bind to that phase clock); it is a hook, on one behavioural PLL.
9. **Planner rule H1, the host-ceiling gate**: decided 9 of ESpice's 20 recorded decks, all correctly, with no card number.

**Post-layout: what real structure changed.** Round 2 measured a synthetic family. Rounds 3 and 4 measured six sky130 designs of 73k–795k unknowns from extracted SPEF and DEF (device values synthetic), one public ASIC matrix and two real SRAM power grids.

| Quantity | Synthetic family | Real structure, six designs of 73k–795k unknowns |
|---|---|---|
| Direct work per Newton iteration, in units of nnz(A) | 232–455 | 813–15,157 |
| Dependency depth under nested dissection | 291–517 columns | 1,103–6,852 columns, 120–1,209 fundamental supernodes |
| Widest front | 160–300 | 615–3,521 in order, with 67–98% of flops in columns at least 256 wide. Pivot blocks are narrower: at most 786 wide, and those at least 128 wide hold under 5% of the flops on two designs. The dense work is tall, narrow fronts |
| B1 against nested-dissection direct | 15–48× fewer multiply-adds | Fails its fill test on all six |

- The supply mesh is not what makes these designs thick: wire-interior pivots hold 59–82% of the flops.
- N3 (a one-way stage preconditioner) gave 28–62× on two designs of ten. It went past 40 iterations or did not converge in 26 of 28 draws on the memory arrays and on the designs above 500k unknowns, and with a lognormal spread on gm its largest block grows from 92 to 4,395 unknowns. It is a hook, not a winner.
- Published wall-clock gains for preconditioned Krylov on post-layout Jacobians are 3–18× against SPICE3-class baselines without factor replay; expect that range at most, not a count ratio.
- Two real SRAM power grids are thin at DC (F/n of 12 and 53) and 42× and 337× dearer to factor with their coupling capacitors. On the 76k-node grid the condition number is 1.2e9 raw and 1.8e6 after Jacobi scaling, an f32 factor needs 3–4 refinement steps, and the best of five multigrid set-ups costs 225 direct solves.
- Publicly reachable circuit matrices stop at 99k unknowns and are sparser in fill than these designs, which is the main external-validity caveat on this table.
- ESpice's rule (an iterative path pays when refactor flops over nnz(L+U) exceed about 2g + 4 for g iterations) predicted every win and loss measured.

**Depth.** Solve depth can be counted in supernodal levels instead of columns when each supernode's pivot block is inverted (F1, X1; rounding class). On three real matrices that is 7–9× fewer levels, with 120–408 levels per triangle remaining. Amalgamating pivot blocks goes further: blocks of at most 64 columns leave 25–126 levels at 20–46% more entries, and at most 256 columns leave 15–36 levels at 34–69% more (counts, six designs). On a card, inverted supernode blocks cut the time of a one-right-hand-side solve 2.2–8.8× on four factors (measured on a card, stand-in kernel). A different published technique, the partitioned inverse (L1; 12.4× over cuSPARSE on a V100 in its paper), has not been measured on a circuit matrix. Refactor depth is still open: a warm-started iterative inverse of one root front (F2, X2) is the only attempt.

**Narrow-precision representations** (f64 quantities carried in f32, f16, f8 or integers)

1. A lossless narrow form exists for one kernel shape: a large dense matrix product. The Ozaki schemes split each matrix into narrow integers or residues, multiply those exactly on INT8 tensor cores, and recombine. cuBLAS ships it for DGEMM. Measured here: 15–20 INT8 products per f64 product.
2. It pays as tensor-core rate over FP64 rate: about 16–18× on consumer RTX cards and 13× on a Blackwell workstation card (published); about 1.4× on a Hopper-generation system at order 16,000 (the Ozaki-II papers). Measured on cards with cuBLAS 13.0: emulated over native DGEMM is 0.04–0.39 on an A100 and 0.07–0.35 on an H100 at every order to 16,000, and 1.4×, 3.9× and 4.9× on an L4 at orders 1,000, 2,000 and 4,000.
3. In this workload only supernodal fronts have that shape. Real fronts are 615–3,521 in order, but their pivot blocks are narrow (table above): the work is rank-k updates with k of 24–741, a shape nobody has measured under emulation. Exact-product fronts (B3) are a hook for H1 only and dead on A100 and H100.
4. Device evaluation has no lossless narrow form. A pair of f32 carries about 45 bits at 9–31 operations per operation, against a budget of 2 on H0 and H2. ESpice's `14-precision.md` closed pairs of f16 and pairs and triples of f32; read it before reopening any of them.
5. An f32 factor used only as a preconditioner cost no extra iteration on six data sets. On a toy it stops being free near a condition number of 1e7 (11–15 iterations at 9e8–9e10); on a real grid the number that predicts it is the scaled condition number, not the raw one (decision 6.12). ESpice counts the guard such a path needs as an accuracy number of its own (decision 6.1).

**Hooks only, not registrations.** Design room for these; build none.

- Solvers: a factor that exposes three solve forms (replay, level schedule over inverted supernode blocks, inverse products: F1, X1, L1), with a width cap on amalgamated blocks (G1); front refresh across Newton iterations (F2, X2); chain-free preconditioners (F3, X3); nodal-companion form inside an inductive mesh block (F4); N3, and N3 with capacitor entries kept inside each one-way block (G2: one 795k design went from no convergence to 43 iterations); a growth-rate probe that classified 66 of 70 cases (G3); a device-free symmetric factor `G_wires + (2/h)C` as a constant preconditioner (Y5c: 16 GMRES iterations at 1 ps, 53 or none at 10 ps); block low-rank at 1e-2 as a preconditioner (Y1b); B2; B3 on H1; B7; shift plus deflation for ill-conditioned mesh blocks (L2); randomised Cholesky only as a fallback for irregular blocks.
- Time: B6 and a rational window solver (X6) for H2; S1 multirate in D1's form (the ledger comes from fast-device stamps, is leaky, and redoes a substep on overshoot; figures in the win table), with a rail shadow block (D2) for the sub-tolerance case only; phase events on the warped envelope (D5); oscillator starts and a slow-axis predictor under S4 (Y3b, Y3c); S2 digital lookahead (engine runs per event from 3.0–5.3 to 1; needs `min_response_delay` from VerA); time pipelining on idle cores.
- Newton: P3, a residual-confirmed step (0.81–0.93 of predictor-Newton's evaluation cost at the measured values-only ratio, with half the factors, on a toy; it has the shape of ESpice's rejected C2, so decision 6.2 comes first); deflation for further operating points (P5, X9); A7 for junctions only.
- Ensembles: surrogate control variates (X5), with a cut-HDMR surrogate under them (Y2c); a lane start-state predictor (X11).
- Circuit build: a structural index check (Y4: topological, with the signature method and its success check as fallback; correct on the shared example, the CV-loop and the LI-cutset, 39 ms at 152,974 unknowns; toy evidence and no controlled sources yet, so a hook and decision 6.12).
- Build: a kernel census from `ptxas` at build time (K4): instruction and FP64-slot counts per kernel without a card. An f64 divide is 22–23 machine instructions and 8 FP64-pipe slots; explicitly rounded multiply and add stay unfused.
- Device and precision: B8 charge change since commit; A3 delta-anchored f32 evaluation (H1 only); one by-value argument block per kernel (T1); a lane-exact packed f64 `log1p` (T2).

**Dead, by measurement.** A7 extended to MOS devices (fails 7 of 9 circuits). One-iterate accept (fires on at most 10% of steps). Linearly implicit single-solve steps (2.2× the error on logic). Three-dimensional tables for device evaluation (17 MB and 512 gathered bytes per output at reltol 1e-3). Sparse tableau, loop analysis and MONA as the core formulation. Flat tearing (17–1,128×) and port reduction (1.15×). Jacobi, FSAI and local-inverse replacements of one block's triangular solves (divergence, or 10–98 outer iterations against 4). Randomised Cholesky and tree sparsifiers on regular meshes (30–80 against 4). Equality saturation of device expressions (1%). Multirate with LTE-only acceptance (15–80× the error). Cycle-map envelope following on a converter. Also dead as expectations: B1's 15–48× and B2's 46× on extracted designs, and B6's 7–57×. **Dead in round 4:** B1 on extracted designs; hierarchical direct factors on real fronts (top-level rank is 46–60% of the block at 1e-4; two designs); reduced bases across mismatch (101 of 120 snapshot modes above 1e-2; one circuit); one-pass IMEX (40–80× the trapezoid's error) and fixed two-pass splitting on real structure (contraction 1.3 at 1 ps, 12.8 at 10 ps); DMD starts for driven shooting (no better than warm-up periods); LTE-only multirate on nonlinear toys (3.98× and 48.6× the error); exact products on A100 and H100; lane-major values in a batched refactor on a card (8–10× slower at saturation on an A100); lane width 8 as a default.

**Prior art, facts only.** Four patents sit close to registered ideas: US 7,555,416 (linear networks solved apart from nonlinear cells, in relaxation form) near the torn-Krylov solver; US 8,437,988 (event detection followed by a joint solve for the state and the crossing time) near B5's event location; US 6,518,742 (warped multi-time) near S4; US 6,577,992 (shared evaluation at identical states) near P2. On 2026-12-19 Google Patents displayed 7,555,416 as "Expired - Fee Related" (lapse dated 2017-06-30), 8,437,988 as "Active" (adjusted expiration 2031-12-10), and the other two as expired; the page calls its status an assumption, not a legal conclusion. Only independent claims were read, and the search was not a clearance search. B5 as registered has no joint solve for the crossing time; what it does when the check at a located event fails is decision 6.12. The owner has decided to proceed (decision 6.10).

### 2.6 GPU claims: what was measured on cards, and what is still a model

Round 4 measured in two steps. First, stand-in CUDA kernels (not ESpice's, not Gompute's) once each on a rented A100 80 GB, H100 and L4, about 19 GPU-minutes, against one unidentified cloud core; patterns were replicas of ESpice's decks with matching counts, plus one real ASIC matrix. A stand-in settles card constants and kernel shapes. Second, ESpice itself (`development` at a5364cd, built with CUDA in 2,058 s on 16 cores) on A100s and one H100, about 22 GPU-minutes, against the 8 cores of the same host. That settles ESpice's own times on those cards for the few decks run.

**Card constants and kernel shapes (stand-ins)**

| Claim | A100 / H100 / L4 | Status |
|---|---|---|
| FP64:FP32 | 1:1.99 / 1:1.83 / 1:49 | measured; RTX 4060 not run |
| Launch; with a spinning sync; with a blocking sync | 1.9–3.6; 7.1–8.0; 31–85 µs | measured. Never block per launch |
| Bus, pinned | 26 / 54–55 / 12–13 GB/s | measured |
| Stream copy; copy inside L2 | 1.66; 4.1–4.6 / 2.96; 6.4–7.4 / 0.24; 2.2 TB/s | measured; ESpice's 4.5 TB/s estimate for the A100 holds |
| Price of one multiply-subtract pair of one lane, 24-byte kernel | 11.3–12.3 / 5.9–6.7 / 69–76 ps | measured, lanes of one nonzero adjacent. Lane-major is 8–10× worse on the A100. ESpice's model row (1.78–3.92 ps) is for an 8-byte form, which was not run; the measured rates agree with its constants |
| One GPU thread against one core | LU replay chain 116–171×; device stand-in 22× / 13× / 50× | measured. "About 120×" holds for dependent chains, not for device bodies on H2 |
| Device break-even against one core | 29–44 / 19–31 / 90–111 instances | stand-in sized to BSIM4's operation mix; **refuted by the real model** (below) |
| Shared-factor solve at 16,384 right-hand sides | rows 1.6–1.8e11 / 2.3–2.9e11 pairs/s; with panels or inverted blocks 3.3–4.3e11 / 5.0–6.9e11 | measured; never FP64-bound; 1e12 was not reached |
| Exact products over native DGEMM | 0.04–0.39 / 0.07–0.35 / 1.4–4.9 | measured, cuBLAS 13.0 |
| Card and host refactor agree bit for bit | yes, on the stand-in | measured |
| Unfused multiply and add; f64 divide as 8 FP64 slots | at the assembler | measured without a card |
| Host-bound lanes (OP, AC, PSS, HB) lose on any card | | high, by argument |

**ESpice itself on the cards** (A100 / H100; ratios are CPU wall over GPU wall on one 8-core host)

| Claim | Measured | Verdict |
|---|---|---|
| Driver start; launch; bus | 194–370 ms; 5.5–9.5 µs; 24–27 and 55 GB/s | confirmed |
| Device-LU floor; one step of a thick chain | 1.25–2.0 ms; 2.0 / 1.6 µs (RTX 4060: 1.40) | floor confirmed; the 0.85–1.23 µs step corrected. It is latency-bound and follows the clock, so a datacenter card does not beat a 4060 here |
| Device LU call on `sram_bsim4_10k` | 11.9–12.1 / 9.5–9.6 ms; 8 host lanes 11.5 / 14.0 ms | break-even, not a win. ESpice's LU bar sits where the card equals 8 host lanes |
| Evaluation plus LU on that deck | 1.17× / 1.61×; with the LU on the host 1.25× / 1.33× | the model's 1.61–2.66× corrected; "1.5–4.5× on an A100" refuted for this deck |
| Transient lanes, a 26-device BSIM4 deck | 0.74× / 0.80× at 1,024 points; 2.31× / 2.58× at 8,192; crossover about 1,560 | the model's 3.1–4.1× corrected; bytes equal to the CPU's |
| BSIM4 lane kernel at 8,192 lanes | 4.4 / 3.2 ms a tick | the model's 0.8–1.6 ms corrected: one thread per lane walks 24 instances |
| Real BSIM4, one GPU thread against one core | 113× on an A100. Device time 106, 123, 125 and 357 µs at 1, 64, 1,024 and 16,384 instances against 0.91, 55.8, 901 and 14,496 µs on one core | "about 120×" confirmed for the real model. Break-even: 141 instances for BSIM4 and 97 for PSP103 against one core, about 800 against 8 host lanes |
| First image load; evaluation fixed cost | 3–9 ms with machine code embedded; 14.5 s (BSIM4) and 49.5 s (PSP103) from PTX; 24 µs | confirmed; ship compiled images, never PTX |
| ESpice's batched refactor, 1k SRAM | 130 ms at 4 lanes, 199 ms at 64; host 0.58 ms | a per-lane replay: no knee to 256 lanes and far slower than the host. Its free-lane count is not a card property |
| Not run | PSP103 and `logic_bsim4_10k` decks, ESpice's own lane decks, kernel traces, two cards, an RTX 4060-class card, HIP | open |

Stand-in properties, not card properties: the lane knee (120–480 on H2 with a slow single call), the cost of one level (16–57 µs), and the right-hand-side counts at which the solve form should change. Use them as the shape of a rule, and calibrate the numbers per kernel.

ESpice's model still deserves caution: 11 of its 20 recorded decks change verdict inside its own 30% error, and its host times are the laptop's. `round3/hardware/REPORT.md` §3 is the plan of ten measurements; round 4 covered items 1, 5 and 9 with stand-ins and items 2, 3, 4, 7 and 8 with ESpice on a few decks. Items 6 and 10 (its M0 tests, two cards) and the rest of its 20 recorded decks remain. Three lessons for this core: evaluation is where a datacenter card pays; a per-lane chain replay does not batch, so lanes must be the inner axis of every batched kernel (4.2); and host-side lane set-up must run on the pool.

## 3. Decisions taken

**Terms**

- **Technique**: a circuit formulation, i.e. how the equations are written (the files in `formulations/`).
- **Solver**: how the formulated equations are solved, grouped by purpose: linear, nonlinear, time integration, steady state.
- **Combination**: a technique plus the solvers used with it.
- **Analysis**: what the user asks for (op, ac, tran, noise, pss, …).
- **Lane**: one independent point of a batch (sweep point, Monte Carlo sample, frequency, time sample). ESpice's word.

`analyses/` mixes analyses with solvers: harmonic balance and shooting both compute periodic steady state; relaxation and exponential integrators both compute a transient. Sort each file into one or the other (decision 6.4).

**Incumbent combination.** Charge/flux MNA; Newton with junction limiting and ngspice-style acceptance; Gilbert–Peierls sparse LU with frozen-pattern replay, symbolic work once per topology; trapezoidal and Gear-2 with error-based step control; AC, noise and sensitivity as linear solves on the same G and C; shooting or harmonic balance for periodic steady state.

**Toolchain: Zig 0.17.1** (the owner's choice), now tested on a build:

1. `pip install ziglang==0.17.1` provides it. Gompute at abd75e4 passes 75 of 83 tests with 7 skipped and 1 failed; the failure is a 2-ulp `log10f` comparison with the host's libm and is the same on 0.17.0.
2. Every kernel body is written generic over the lane family, because a concrete scalar loop does not vectorize. Measured: width 4 against width 1 is 1.7–2.0× per element and byte-identical over 4.2 million elements; two threads add 1.93–1.99×. Lane width is a per-kernel entry in the machine file: width 8 over width 4 is 1.24× on plain arithmetic, 1.04× on an `exp` body and 0.81–0.91× on a body with a scalar `log1p` (AVX-512 Xeon).
3. PTX and HSACO are emitted without a GPU, with f64 `exp` inline. A typed launch derived from the kernel's signature works and takes about 60 lines.
4. The globbed registry works. `build.zig` must call `b.dependOnDirectoryContents` for each globbed directory, or a new file is silently ignored; each analysis file is a named module. Build API changes in 0.17: no `b.args`, file access through `b.graph.io`, `std.lang` in place of `std.builtin` types.
5. Porting: ESpice's solver core and VerA's `lib/` (287 files) compile unchanged on 0.17.1 as far as their tests reach. The tests were linked, not run, and generic code is checked only for the instantiations the tests make. VerA's build script and compiler build unchanged on 0.17.1, and its generated `bsim4va`, `psp103`, `mos1` and diode devices compile against the contract for the CPU. Untested: GPU emission of a production model, VerA's remaining test steps, ESpice's build script and the rest of ESpice. Port by copying, run each file's tests first, and audit ported hot loops for reliance on 0.18's vectorizer.
6. Every Gompute call lives in `src/exec/`. Later Gompute versions removed the spec layer, so the upgrade must be one directory.

## 4. Architecture

### 4.1 Layout

```
build.zig          globs src/analysis and src/technique, generates the registry
src/core/          ids, tables, sparsity pattern, numerics, lanes.zig
src/exec/          the only code that names Gompute: backends, buffers, typed launches, thread pool
src/kernel/        element functions generic over the lane family, plus their GPU wrappers
src/device/        contract.zig, per-model SoA batches, staging and assembly, models/ (five hand-written)
src/technique/     one file per formulation
src/solver/        linear/  nonlinear/  integrate/  steady/
src/analysis/      one file per analysis
src/estimate/      point sets, levels, control variates, importance sampling
src/events/        breakpoints, device state accept, commit and revert
src/sched/         query table, dependency DAG, ready set, lane gathering
src/plan/          features, machine file, cost model, place() and its explanation
src/output/        copied unchanged from ESpice main (raw, CSV, PSF, Touchstone, measures, plots)
src/probe/         the region enum and the per-region ledger (compiled out unless asked for)
bench/             one file per known case, globbed like analyses; the report that names the weakest region
tests/             fixtures generated from scripts/, oracles, compile-fail cases
docs/
```

### 4.2 Data

- **Circuit**: immutable after build. Node and unknown tables, one SoA batch per device model, linear elements in their own tables so their stamps are built once, the sparsity pattern, and the map from each matrix slot to the staged contributions it sums. Start the in-memory API from ESpice's `development:src/core/design.zig` and `plan.zig`.
- **Classes as index sets, not baked into the ordering**: every unknown tagged linear-only or device-touched; every large linear mesh identified as a block; coupling capacitors as their own element class; strongly connected components of the DC pattern; element lists per partition. The torn-Krylov solver, P4, multirate and RC reduction all cut along these.
- **Two value planes**: one that changes only with the step size (linear elements) and one that changes every iteration (devices).
- **State**: planes `x`, `rhs`, `g`, `c`, `q` with a lane axis. **Every value array a batched kernel walks stores the lanes of one entry adjacently** (`v[entry * W + lane]`): that is the form a SIMD lane load wants on the CPU, and on an A100 the other order (`v[lane * n + entry]`) cost 8–10× in a saturated batched refactor. Hide the index arithmetic behind one accessor in `core/lanes.zig` so the layout is one definition. Step, time, convergence mask, event time, discrete state and parameter set are all per lane.
- **Instance classes**: each instance has a class id and a representative index, so assembly reads device outputs through one indirection and identical states are evaluated once (P2).
- **Precision is a type parameter per kernel and per quantity role**, never one global float type. Three roles: *answer* (always f64), *preconditioner*, *estimator level*.
- **Queries**: one row per requested analysis; dependencies are edges between rows.

### 4.3 Kernels and the execution layer

- A kernel is one element function, `fn body(comptime F: type, …)`, where `F` is the lane family: `F.V` is `f64` at width 1 and `@Vector(W, f64)` otherwise, with `splat`, `select`, `cmp`, `any`, `all` and mask combinators. Port the surface from ESpice `main:src/solver/lane/lanes.zig`, which compiles unchanged on 0.17.1. **The width-1 instantiation is the scalar oracle of every wider one.**
- CPU: the exec layer runs the body at SIMD width across a thread pool. GPU: a raw kernel, one thread per element, at width 1.
- The exec layer generates each launch's argument list from the kernel's signature at comptime, because Gompute does not check a raw kernel's. Call sites look the same on both backends and contain no device setup, buffer transfer or stream handling.
- Keep bodies straight-line: `@select`, `@max`, `@min` in place of data-dependent branches. Where a model must branch, sort its batch by region signature first (2.4).
- **Assembly is pull-style and fixed-order.** Devices write staged contributions; each matrix slot then sums its own segment in a fixed order (ESpice `main:src/device/kernels.zig`, `ReduceKernel`). This is deterministic, needs no float atomics, and is the reason GPU `scatter` is not used. A staging cell is written and reduced by one worker; ESpice loses 18% of cycles moving staging lines between cores. The reference rule from ESpice stands: the host path is the oracle of every threaded and device kernel.

### 4.4 Device contract

- Start from VerA's contract, not from a blank page: generic `eval`, `q`, `evalQ` over a scalar family, plain `Model`, `Instance` and `State`, compile-time validation, the accept, commit and revert protocol, breakpoints, limiting masks, noise generators, the batching declarations. Keep it formulation-independent: the device reports its physics and each technique maps rows into its own unknowns.
- You are free to change it. Write each change as a request to VerA in docs/DEVICE_INTERFACE.md with the reason. ESpice's own request list is in `development:docs/perf_research/12-math-and-contract.md`. Judge every change by Casey Muratori's API criteria: granularity, redundancy, coupling, retention, flow control.
- **State protocol**: evaluation is pure with respect to committed state and to the iteration index, with a declared read set; `commit` runs only on an accepted step; `snapshot` and `restore` are array copies. Digital blocks use the same arrays.
- **Requests the registered candidates depend on** (decision 6.9): a residual-only entry point returning f and q, bit-consistent with the full evaluation; an instance-class id and the declared inputs that determine an evaluation; a structural DC Jacobian pattern per device; a mask separating gate-charge stamps from channel stamps; `min_response_delay` and an output-waveform descriptor for digital blocks; a zero-crossing function evaluable at an interpolated, uncommitted state. From round 4: a latch-free charge output (the value before the latch, plus its constant), which P2 needs on BSIM4; `ddx` as a per-point family primitive, so `bsim4va` and `psp103` can declare `batch_ok`; the region signature returned by the batched call itself (a separate call costs 0.82–0.94 of a values-only `evalQ`). None of the three is built.
- **Optional declarations to leave room for**: a Jacobian-vector kernel, parameter derivatives `df/dp` and `dq/dp`, noise as incidence plus `S(x)`, a load-line `limit` hook for junctions, `dq_since_commit` in f64 (B8), `eval_delta` against an f64 anchor.
- Linear and device stamps stay separable at assembly: linear elements are stamped once per step size, never per iteration (ngspice spends 21–29% of thin post-layout decks restamping them), and a device-free matrix must be available on its own for preconditioners.
- Hand-write the five models of `00-shared-example.md` against the contract as the first conforming devices.

### 4.5 Techniques, analyses, the registry and capabilities

- Adding an analysis or technique is one new file and nothing else. `build.zig` globs the directory, declares a dependency on its contents, and generates the enum and dispatch table (comptime cannot list files). A comptime check fails the build, naming the file and the missing declaration.
- Analysis contract: `name`, `Params`, result schema, `requires` (R-codes), `depends(params)` (the queries it needs first), `default_technique`, an estimate of evaluations for the planner, whether it forms lane batches, and `run`.
- Technique contract: `provides` (R-codes), its unknowns, and assembly of the system from device rows.
- R1–R11 span technique, solver and device model. Each declares what it provides. An unmet requirement between analysis, technique and solver is a compile error; one that depends on which devices a circuit holds is a refusal at circuit build, never a silent fallback. The declarations must reproduce the README matrix for charge/flux MNA.
- Register charge/flux MNA as the one technique, and the nine items listed in 2.5. Do not scaffold the rest of the catalogue or the hooks.
- An **estimator layer** sits above the analysis DAG for B4. Levels are first class (iteration budget, precision, fidelity). It needs point sets with replicates, a pilot run to size the levels, the linear surrogate from sensitivities, a telescoping combiner, and importance weights for tails.

### 4.6 Solvers

No universal contract. A purpose gets a small contract only where its members are interchangeable; a solver that fits none is called directly. Every solver declares its R-codes (R5 adjoint, R6 complex, R9 matrix-free) and its lever class. Keep symbolic work (ordering, pattern, pivot sequence, supernode table and level sets) apart from numeric work so it runs once per topology and is shared across lanes.

For the linear purpose the contract is an operator: apply `A`, apply `M⁻¹`, and report a condition and growth estimate. Direct LU is one implementation and GMRES or FGMRES another, with a mandatory fallback from iterative to direct on stagnation, growth or a bad estimate. Its cost model includes orthogonalisation.

- **Ordering is a planner choice per backend and per block**, with three objectives: fill, depth and front width. Use nested dissection on thick blocks.
- **Solve form is a property of a factor**: frozen-pattern replay, a level schedule over inverted supernode blocks, or inverse products. The last two are rounding-class. The planner also chooses it by right-hand-side count: one right-hand side stays on the host, and a card pays only with a batch of them (2.6).
- **Factor cache.** An exact factor is keyed by topology epoch, step size and block. A preconditioner factor carries its own precision and a condition test; refresh a mesh factor when the step size changes, which cost 0.15% of a full factor on real designs.
- **Ownership per block.** A block's factor is shared by all lanes or owned per lane. The multi-right-hand-side solve stores the lanes of one entry adjacently, so one loaded factor value feeds every lane.
- **Dense-front kernel** behind one interface with three implementations: native f64, f32, and exact-product on tensor cores (B3).
- **Operating-point initialiser** (P4) as a step before Newton, and a step-scale hook in Newton for deflation. Nodeset handling must cost O(nodesets): ngspice spends 37 of 39 s of one SRAM operating point there.
- **Trajectory store** for `G(t)`, `C(t)` and `S(t)`, or the checkpoints to rebuild them, with transposed solves (A6, transient sensitivities).

Sources to port, all in ESpice: `sparse_lu.zig` and `lu_replay.zig`, `bbd.zig`, `gmres.zig`, `gcrodr.zig`, `converger.zig`, and on `development` `nd.zig`, `tran/trbdf2.zig`, `tran/exprb.zig`.

### 4.7 The time loop, events and mixed-signal

- One step machine owns breakpoints and device state. Analog and digital devices share the contract; a digital block keeps its discrete state and reaches the solver through breakpoints, reject requests and its bridge stamps.
- Design the integrator contract so a stage point never commits device state and a rejected step restores it. That is exactly what stops TR-BDF2 from running mixed-signal circuits in ESpice.
- Keep the integrator separate from the time-grid policy. ngspice's grid is one policy among several.
- Every accepted step exposes a dense-output object built from its stage points. An event not known in advance is located as a root on it and checked by one device evaluation; an event known in advance is landed by clipping the step. Neither needs a rejection. Event location was 1.8–2.6% of attempts in the scale test; the restart after the event is the rest, and the boundary's cost grows with pins, not gates.
- A defect kernel (the ordinary residual kernel at an interpolated state and slope) feeds an audit value published with the result. It keeps a per-row charge ledger across slabs.
- The integrator is chosen by cost: TR-BDF2 when a step costs more than its solves, which the digital share predicts; the trapezoid otherwise (B5).
- Events carry a partition scope and each partition a step bound, so multirate (S1) can drop in.
- Keep a digital block's engine alive between steps. In ESpice, rebuilding it from a snapshot each active step costs 1.30× its run time even after the bridge patches.

### 4.8 Scheduler

Queries form a dependency DAG. Shared prerequisites (operating points, symbolic factorisations) run once; independent rows run in parallel. **The scheduler is where batches form**: it gathers ready rows of the same lane family and sparsity pattern into one lane batch (ESpice `main:src/analysis/session_sched.zig`). The plan can be printed without running it. One job and N jobs give the same bytes. ESpice's `15-design-sweeps.md` lists six rules that keep lanes independent; carry them.

### 4.9 Planner

- `place(machine file, problem features, accuracy, overrides) -> plan` is a **pure function**: no clock, no probe, no record of an earlier run. ESpice learned this the hard way (`08-placement.md`, Rule 1): a probe flipped verdicts with the core the thread landed on.
- **Two decisions, kept apart.** *What is computed* (the combination) depends only on the problem features and the accuracy contract. *Where and how it runs* (backend, lane width, threads, ordering, solve form, the precision of a preconditioner) depends on the machine file and must never change which combination runs. A machine-dependent choice moves a result by rounding or by less than the combination's own solve tolerance, and a wrong price costs time, never correctness.
- **Machine file**: written once per machine by an external calibration tool; you define the schema. Start from ESpice's (`development:src/analysis/machine.zig`): driver start, evaluation fixed cost, bus rates, FP64 ratio, per-model host and device microseconds at several instance counts, LU rows per F/n class, lane rows. Add, per card: L2 size and in-cache rate, stream rate, the price of one pair-lane per kernel form, the latency of one dependent chain step, wave width, tensor-core rates. There is no free-lane field: lanes are priced by the rule in 2.5, max(single-call time, W × F × price). Price an f64 divide or square root as 8 multiplies on H1. Add, per host: sockets, memory channels, NUMA nodes, thread-scaling rows for LU and evaluation, and the measured lane width per kernel. Price a card only against its own host.
- **Price from measured rows and the binding term, not from peak FLOPS.** ESpice leaves raw FLOP rates out of its price on purpose because they mis-price the LU. Record FLOPS for the plan's explanation; decide from the row that binds (FP64 pipe, cache, memory bandwidth, chain latency, host time).
- **Features**: the complexity file's symbols, plus the share of linear parasitic elements, the digital share (which sets the per-step overhead), duplicate-state fraction, LU flops F, F/n, nnz(L+U), critical-path depth, widest front and the share of F in wide fronts once known, and hints such as linear, stiff or oscillatory.
- **Rules to start from**: the host-ceiling gate first (if the host-only part of a query already exceeds the CPU time, no card can win). A GPU is chosen only when a batch dimension exists, the batch fits device memory, and the work outweighs launch, transfer and driver start (real BSIM4 needs 141 instances and PSP103 97 before an A100 beats one core, and about 800 before it beats 8 host lanes; calibrate per model). The device LU is rent-or-buy per pivot epoch. Lane families are decided by point count. An iterative path is chosen only when refactor flops over nnz(L+U) exceed about 2g + 4. On H2, price depth and bytes.
- The plan names technique, solvers, backend, lane width and thread count per query, with an estimated runtime and the reason for each choice. The user can pin any field. Each choice carries its class (exact, rounding, tolerance, mode, plus analysis and estimator for things that are not levers on one run), and the accuracy contract decides which classes may be chosen automatically (decisions 6.1 and 6.3).

### 4.10 Testability

A primary constraint. Every layer is testable alone, and every boundary is plain data that can be saved and replayed.

| What can go wrong | Oracle |
|---|---|
| Wrong number on the shared circuit | Fixtures generated from `scripts/`, never retyped; skip values the README marks unverified |
| A wide or GPU kernel differs from scalar | The width-1 instantiation, bitwise |
| A lane leaks into its neighbour | Each lane bitwise equal to its run alone, NaN lanes included |
| Wrong device derivative | Central finite difference at random voltages |
| Wrong Newton point with no crash | An independent KCL residual |
| Wrong linear solve | Scaled residual recomputed from A |
| Wrong integrator order | Observed order on RC and RLC |
| Dependence on names, order or scale | Metamorphic: rename, reorder, scale by k |
| Thread nondeterminism | 1 thread and N threads give the same bytes |
| Wrong placement | Table-driven cases, including ESpice's `placement.tsv`. It holds 13 decks, passes ties inside the margin, and has no post-layout, LU, lane or tiny deck, so add those cases by hand |
| A backend trusted before it is proven | An `oracle_passed` flag per backend and card; the planner never auto-places on a backend without it |
| A non-conforming analysis file | It must fail to compile, with the intended message; a new file must be picked up without touching `build.zig` |
| The event path | A clocked flip-flop into an RC against its analog twin; located events against landed ones |
| An iterative solve accepted wrongly | The direct solve of the same system, and the all-cells-switching case of `experiments/e4_rails.py`, which must trigger the fallback |
| A registered candidate drifting | A6 against the covariance recursion; B4 against plain Monte Carlo, which it must match without bias; B5 against the trapezoid at matched accuracy; P2 bitwise against evaluating every instance; P4's point against the unchanged acceptance test |
| Periodic noise | Sideband-injection lanes, as in `round3/timescales/s3_pnoise.py` |
| A production model in a circuit | `round4/oracle/fixtures.json`: ngspice 45.2 results for three decks, each with its own tolerance. At defaults ngspice is within 1–3 mV on them only because the decks cap the step at 2 ps (105 mV without the cap), and its 1e-6 option set aborts on the post-layout SRAM, so treat them as fixtures with a stated tolerance, never as a 1e-6 oracle |

A stubbed body is never a skip. Mark its test as a known gap that is expected to fail, so an unexpected pass fails the run until the marker is removed. See a new test go red before trusting it green. Write the strategy to docs/TESTING.md.

### 4.11 The bottleneck bench

The owner's sixth property: for each known kind of problem, one command says where this simulator is weakest. It must fall out of the architecture, not be bolted on, so the regions it reports are the architecture's own stages.

- **Regions are a closed enum**, one per stage of the spine and nothing finer: plan, symbolic (ordering and pattern), evaluate (device kernels), assemble (staging and the slot reduce), stamp-linear, factor, solve, converge (limiting, acceptance tests), step control, events (locate, restart, digital engines), commit and snapshot, transfer (host to device and back), launch and sync, schedule (DAG and lane gathering), output. Adding a region is a compile error at every site that must handle it. If a stage cannot be named by one region, the architecture is wrong there, not the bench.
- **One ledger, plain data**: per region and per query, SoA columns for calls, items (the stage's own unit: instances evaluated, slots reduced, multiply-add pairs, right-hand sides, steps, events, bytes) and nanoseconds, kept per worker and summed in a fixed order. Only the spine opens and closes a region, once per batch, never per element. Built with the probe off, every call site compiles to nothing; prove it with the zero-cost probe the method asks for.
- **Counts are deterministic and are tests**: calls and items are identical for 1 and N threads and across backends, so a count that moves is a regression caught without a timer. Time is reported, never asserted.
- **Known cases live in `bench/`, one file each, globbed like analyses.** A case declares its name, the win-table row it stands for, its size, a generator that builds the circuit through the public API, the analysis to run, and the region the research says should bind. Start with the rows of 2.5 at two sizes where size changes the answer: pre-layout single (small and 10k: evaluate, 77–88% on ngspice); pre-layout sweep (lanes); cold operating point on a deep chain (converge and Newton iterations); post-layout thin (chain or ring with extracted RC: stamp-linear and assemble); post-layout thick (SRAM-like: factor, 50–76%); mixed-signal (a clocked flip-flop into an RC: events); widely separated time scales (an oscillator with a slow envelope: step control); periodic steady state; an ensemble (schedule and solve); noise at one instant.
- **The report names the weakest region, and weakest is not the same as largest.** For each case print the regions sorted by share with calls, items and nanoseconds per item; then, for each region, its distance from its own ceiling: nanoseconds per item against the machine file's measured rate for that kernel on that backend, and against the planner's estimate for that query. The weakest region is the one that is both a large share and far from its ceiling; a region at its ceiling is a reason to change the algorithm, and a region far from it is a reason to fix the code. Also print unattributed time (wall minus the sum of regions): above a few percent, the accounting is the bug.
- **One command**: `zig build bench` runs every case; `zig build bench -Dcase=<name>` runs one; output is a TSV a script can diff between commits, plus the short human table. The same ledger feeds the planner's post-mortem (estimate against actual per region), so a wrong price is found by the case that exposes it.

## 5. Build order

Each step ends with `zig build test` green and a line in the final report.

1. **Toolchain spike.** Repeat what `round3/toolchain/` did: Zig 0.17.1 with Gompute at abd75e4, one generic kernel at width 1 and width N on the CPU, the same body emitted as PTX. Its `spike/` and `registry/` folders are working starting points.
2. **Core and execution layer.** Tables, lanes, the thread pool, typed launches, registry generation with its compile-fail test. Bring in `src/output/` from ESpice `main` unchanged, with the result, schema and measure types it reads, and get its own tests passing on 0.17.1.
3. **Devices.** The contract, the five models, the finite-difference test, the batched evaluation kernel.
4. **Technique.** Charge/flux MNA with pull assembly; G and C at the operating point match `00-shared-example.md` §4.
5. **The slice.** Newton with junction limiting and a minimal dense LU behind the linear contract: the DC operating point of the shared example matches §4, running through scheduler, planner, analysis, technique, solver and kernels, and its result is written through `src/output/`.
6. **Scheduler and planner.** The DAG, lane gathering, the pure `place()`, the machine-file schema, the host-ceiling gate, the placement replay test.
   **Bottleneck bench** (4.11), as soon as the slice exists: the region enum and ledger wired into the spine, the first cases that the slice can run, the report, and the count-determinism test. Each later step adds the cases it makes runnable.
7. **The registered items of 2.5.** Contracts and known-gap tests; each numerical body a stub naming the ESpice file or the experiment script to adapt.
8. **Kill experiments, where the environment allows.** Run the ones in the reports that need no GPU, and record each verdict in docs/RESEARCH.md. The most valuable one is the torn-Krylov kill test on a flattened real deck with production models. If a GPU can be rented (the owner has used Modal for this, sparingly), the first thing to run on it is the bitwise oracle of the slice's emitted kernels against the host, which sets `oracle_passed` for that card.

Write docs/ARCHITECTURE.md before step 2 and keep it current.

## 6. Open decisions (take the default, log it)

1. **Does "no accuracy number of the simulator's own" bind this core?** It gates the torn-Krylov solver, B4, tolerance-keyed bypass, and several hooks. Default, which the owner left to this brief: it binds the reference path. A registered item may carry a number only if it is derived from the user's SPICE tolerances, is logged in the plan, and has its own oracle.
2. **Is P3 admissible?** It is a held-factor confirm with a values-only residual, the shape ESpice rejected after corpus failures. Default: hook only.
3. **Which classes may the planner pick on its own?** Default: any registered item that meets the requested accuracy against its own oracle, and rounding-class solve forms on GPU backends. A `reference` setting restricts it to the incumbent with exact levers, for regression runs.
4. **Analysis or solver?** Default: periodic steady state is the analysis, with harmonic balance and shooting as solvers the planner chooses; relaxation, exponential integrators and multirate are transient solvers; envelope and Monte Carlo stay analyses. ESpice exposes `hb` and `matex` as analyses, so keep those names as pinned shorthands.
5. **Is ngspice parity an oracle here?** Default: no. The oracles are analytic results, the hand-verified numbers, and agreement between independent routes.
6. **Post-layout: register the torn-Krylov solver now or wait for a real kill test?** Default, which the owner left to this brief: register N2 as a non-default candidate behind the 2g + 4 rule.
7. **Ensemble defaults.** Default: independent sampling; scrambled Sobol with 8–16 replicates as an option; mean-shift importance sampling for tails.
8. **Reference host and cards.** Default: both the laptop and a server in the placement oracle once a server is measured (no server cell is adopted until then); price a datacenter card against its own host; L4-class cards count as H1; build HIP kernels but never auto-place on a card that has not passed the bitwise oracle.
9. **Requests to VerA** listed in 4.4. Default: write them up; hand-write what the five models need.
10. **Prior art** (2.5). Decided by the owner: proceed; the project is open-source and not monetised. Owner rule (2026-12-20): do not implement the approach of US 8,437,988; a located event is never handled by a joint solve for the state and the crossing time, in any analysis or fallback. Record the four patent numbers and their displayed status in docs/DECISIONS.md and repeat them in the final report. This brief records the decision and draws no legal conclusion.
11. **Smaller ones**: bypass key bit-equal (default) or tolerance; explicit kernel parameters (default) or one argument block; S1's leftover charge carried (default) or applied at slab end; whether to adopt ESpice's "nothing is CPU-only" and "no environment variable chooses" rules (default: yes).
12. **Raised by round 4.** Oracle policy: a tolerance per ngspice fixture, with analytic and converged references preferred (default). N2's kill line: a gain in time against the direct solve, not 30 iterations (default). P2's per-instance charges: re-read exactly (default) or shared as a rounding change. The f32 preconditioner guard: scaled condition number (default) or first-solve error. Y4: a stamp-class declaration in the device contract, built only as a hook (default). B5 when the check at a located event fails: reject and land on the event by clipping the step; a joint solve for the crossing time is ruled out by the owner (decision 10). Inverted supernode blocks as the default solve form on a card: yes where the batch is large enough (default), rounding class. An absolute floor for multirate classification, and whether rail-borne motion of quiet nodes may be ignored: leave to S1's hook. Replace the bench BSIM4 card before ranking bypass or multirate candidates: its decks are nearly idle (47–88% of nodes move under 1 mV). A device LU for datacenter cards: not before its chains are shortened (default), since today's call only equals 8 host lanes.

## 7. Done when

- `zig build` and `zig build test` pass on Zig 0.17.1.
- Contracts, registry, execution layer, scheduler and planner are real. The nine registered items of 2.5 are registered.
- The slice in step 5 passes on the CPU, writes its result through the copied `src/output/`, and its kernels build for the GPU.
- `zig build bench` runs the known cases the skeleton can execute and names the weakest region of each; cases that need a stubbed body are listed as known gaps, not skipped.
- docs/ holds ARCHITECTURE.md, DEVICE_INTERFACE.md, TESTING.md, BENCH.md (the cases, the regions and how to read the report), DECISIONS.md, PROVENANCE.md and RESEARCH.md (the research reports, extended by anything you verify or refute).
- The final report says what is real, what is stubbed, what could not be verified, which GPU measurements from 2.6 remain to be run, and which decisions most need the owner's review.
