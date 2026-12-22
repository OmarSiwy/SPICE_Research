# Round 5, `evaluation`: the cost of one transistor evaluation

**Answer.** BSIM4 can be evaluated in 78 to 87 ns instead of VerA's 900 to 1,050 (ngspice's C: about 580, stamps included), with all partials, at the accuracy VerA has today. The way there is not a cheaper dual number: it is to compile the model to one straight-line, branch-free vector kernel per *shape* of card. Every number below was measured on this host (Sapphire Rapids, one worker, best of many passes, under the lock) unless marked. Nothing has run inside the core yet.

The prototype reads VerA's own generated Zig, so it is the same model, equation for equation: with the source's order of operations its values equal VerA's bit for bit (Python, 400 points a card; partials within 5e-16).

## 1. Where the nanoseconds go

**One BSIM4 evaluation (currents, charges, all partials), n card, a bias plane that mixes every region:**

| Step | ns | What changed |
|---|---|---|
| VerA through the library entry, width 1 (today) | 900 to 1,050 | 142 output columns |
| VerA `evalQ` alone, 4 merged lanes, width 1 | 660 | no staging |
| The same with the card a compile-time constant | 660 | **nothing**: strict floating point folds no `x*0`, and the flags predict well |
| VerA's batch at width 8, all points in one region | 267 | the ceiling of sorted batches |
| VerA's batch at width 8, unsorted | 1,003 | the lead protocol reruns |
| Straight-line kernel, source arithmetic (3 lanes, `x*0` and `x*1` folded, vector `exp`/`log`) | 137 | no branch, no rerun, no sorting |
| + one reciprocal per divisor, constants folded together | 94 | 143 divides become 66 |
| + partials by vertex elimination instead of forward lanes | **78** | 1,916 operations become 1,592 |
| DC: currents and conductances only | **51** | ngspice also skips charges at DC; the core does not |

**Operations of one evaluation:**

| | values | with partials | div | exp, log, sqrt |
|---|---|---|---|---|
| VerA, executed (r4) | 1,384 | + 4,857 lane operations | 169 to 383 | 23, 12, 33 |
| ngspice C, executed instructions (callgrind, 61,900 evaluations) | | 5,013 + about 1,350 in libm: 720 mul, 715 add, 1,997 floating-point moves and logic | 206 | 18.6, 7.7, 17.7 |
| Kernel: flags known, source order | 1,228 | 2,508 | 196 | 27, 10, 20 |
| Kernel: flags and 0/±1 pattern known | 779 | 1,592 | 66 | 14, 8, 15 |
| Kernel: every card value known | 751 | 1,515 | 66 | 12, 8, 15 |

- **Bias-independent work is not the problem.** VerA's `setup` already hoists it: 39 of 1,228 value operations (3%) are recomputed. What is wasted is arithmetic on zeros and ones: 177 of the 383 setup reals are 0 or ±1 on both cards, and folding them removes a third of the work.
- **Knowing the card's values beyond that buys 5%.** So a kernel needs the flags and the 0/±1 pattern; the rest is a table of 288 constants. The n and p cards share one shape.
- **Price of the kernel's 76.5 ns by substitution:** divides 15.7, `exp` 9.4, `sqrt` 8.7, `log` 6.6, arithmetic, selects and memory 39.5. That last figure is about the floor. llvm-mca puts it at 1,531 cycles for eight on Sapphire Rapids (observed: 616 ns) and 1,346 on Zen 4.
- **Whole device stage** (gather by index, ngspice's `fetlim`/`limvds`/`pnjlim` branch-free, kernel, shift to the iterate, 24 stores): 86 to 97 ns a transistor from 8 up; 694 ns a call for 1 to 8. Everything but the kernel is 8 to 9 ns.

**Other cards and models, same reader:**

| Model | VerA, ns | Kernel, ns | Worst difference |
|---|---|---|---|
| PSP103 defaults, L = 100 nm | 1,450 to 1,477 (r4) | 164; values 111 | 5e-8 on 8% of points' conductances; VerA itself is off by 2e-8 there (60 digits) |
| BSIM4, PTM 45 nm HP: gate leakage, GIDL, gate and body resistance, 7 free nodes | 1,033 | 136 | 3e-14 |

## 2. Candidates

| Idea | Source | Class | Cases it moves | Effect | Verdict |
|---|---|---|---|---|---|
| **K1. Straight-line kernel per shape** | here; if-conversion is textbook | rounding (tolerance) | all but the mesh | 900+ to 78-87 ns | **build** |
| **K2. Constants per lane**: n, p and any cards of a shape in one vector | here | same bits as K1 | small batches, P4 waves | 78.8 against 78.0 ns: free | **build**, with K1 |
| **K3. Partials by greedy vertex elimination** | [2605.24280](https://arxiv.org/pdf/2605.24280): forward costs 1.63x the optimum on average, greedy Markowitz 1.12x | rounding | all | 94 to 78 ns; PSP103 4,479 to 3,322 operations | **build**, with K1 |
| **K4. DC kernel without charges** | ngspice `ChargeComputationNeeded` | same as K1 | `op_*`, `dc_*` | 78 to 51 ns | **build**, with K1 |
| **K5. Table-free vector `exp`, `log`** (Zig, IEEE and FMA only) | fdlibm's `log`; Taylor `exp` | rounding | all | 1.01 and 0.78 ulp worst seen; widths 1, 2, 4, 8 equal **bit for bit**; Zig's kernel takes 86, 100, 194 and 418 ns a transistor at widths 8, 4, 2, 1, and 57 at DC | **build**, with K1 |
| **K6. Run-time code generator for unseen shapes** | here | as K1 | cards outside the built shapes | a one-pass linear scan gives 83 ns against gcc's 77 | **build if** shapes built ahead miss real cards |
| Flags only, no 0/±1 pattern | here | as K1 | as K1 | 107 ns | **build** as the ahead-of-time tier |
| `G + αC` formed in the kernel | here | rounding | transients | kernel +3 ns, outputs 24 to 15 | **build if** assembly still shows after K1 |
| Sorted batches of VerA's family (W11) | r4 | bitwise | | on `cc-vera`, three runs: 0.75-0.84x (spread points) and 0.87-1.01x (logic) at width 4, 0.91-1.24x at width 8; the plan assumed 0.45x. Chunks of 57 leave 22-69% of points alone | **closed** by K1 |
| Card as a compile-time constant in VerA's code | here | bitwise | | 0% | **closed** |
| Reverse mode | here | rounding | | 2,136 operations against 1,845 forward, 1,515 eliminated | **closed** |
| Approximate reciprocal plus Newton for divides and roots | here | rounding | | 80 against 75 ns, 92 against 73 | **closed** on this CPU |
| Values only while the factor is kept | r3 P3 | tolerance | | 61 against 78 ns: at most 22% | **closed** |
| f32 for early iterates | A3, 14-precision | approximate path | | 38 ns at 16 lanes; at most about a third of an evaluation bill that is already the smaller part | **closed** |
| Bypass, per-device freezing | r4: 15-32% hits | tolerance | | a hit saves under 80 ns, and one live lane keeps its vector | **closed** for K1 devices |
| Tables | rounds 1 to 4 | approximate | | 24 outputs from 8 corners are 192 loads; K1 is 368 instructions a transistor (argued) | stays **closed** |

**What others do.** OSDI's `setup_model` and `setup_instance` hold what does not depend on the bias, and `eval` takes one instance ([OSDI 0.3](https://openvaf.semimod.de/osdi/osdi_v0p3.pdf)). Xyce/ADMS asks the author to mark such code by hand ([guide](https://xyce.sandia.gov/?p=121)). OpenVAF reports being 6% slower than ngspice's hand-written BSIMSOI ([performance](https://openvaf.semimod.de/docs/details/performance/)). IBM's MCAST generated design-specific models: up to 10x on evaluation ([abstract](https://research.ibm.com/publications/design-adaptive-device-modeling-in-model-compiler-for-efficient-and-accurate-circuit-simulation), not the paper). I found no published SIMD if-converted BSIM4.

**Patent to know about.** Cadence's [US 7,574,342](https://patents.google.com/patent/US7574342), filed 2005-10-21: converting an HDL model with a parameter value inserted, and saving the result. Google lists it as expired, which it calls an assumption; I could not confirm the term adjustment. K1 keeps card values as data, but its shapes do insert flags. Not legal advice.

## 3. K1 to K5: how to build it

**In VerA** (new back end beside `src/codegen/device/codegen/`, from the SSA IR rather than from text as my prototype does):

1. Fix the flags of the shape; drop dead arms. Loops run on constants only.
2. If-convert: a bias-dependent branch becomes both arms and a select on every value it defines. No arm may trap; a dead arm's NaN is dropped by the select.
3. Leaves are the branch voltages against the source node, not the node voltages: 3 for a collapsed MOSFET. The source's column and row are minus the sums of the others.
4. Hash-cons, fold constants, `x*0`, `x*1`, `x+0`, merge constant chains, turn `a/b` into `a*(1/b)` with `1/b` shared. Constant-only operations go to a set-up program that fills table `K` per card.
5. Partials: local partials as edge weights, eliminate vertices in greedy Markowitz order, hash-consing the products. A select's edge is `c ? w : 0`, kept outermost so a dead arm's NaN never reaches a sum. `ddx` reads come from forward mode on the same graph.
6. Emit `Kernel(W)`: `line(K, in, out, i)` with `@Vector(W, f64)`, `@mulAdd` and K5's `exp` and `log`, once for transients (I, Q, G, C) and once for DC (I, G).

Reference: `dag.py`, `model.py`, `emitzig.py` (about 700 lines), with `gen/kernel.zig` as its output. Zig compiles a kernel in about 2.5 s; code is 23 KB for transients, 13 KB for DC, so it fits a 32 KB instruction cache alone, and n and p must share it.

**In the core:**

- `src/vera/abi.zig`, `evaluate.zig`: entries `lineW8/W4/W2/W1`, the shape's identity, and the set-up program. `kernel/library.zig` picks the entry.
- `src/device/assembly/stage.zig`: 24 columns instead of 142 (3 I, 3 Q, 9 G, 9 C). Add the 5 site charges, values only, because the truncation test reads sites.
- `src/device/assembly/run.zig`: one loop per block of 8: gather, limit, `line`, shift, store. Batch by shape, not by card; `K` broadcast where a block holds one card, a per-lane table (18 KB) where it mixes.
- `src/operating_point/waves.zig`: a wave of one n and one p is one width-2 DC call, 269 ns, not two calls.
- The path latches stay with the host: `q = pq + (t - pb) r` (r4's M1). Noise, state and limits' seeds stay on VerA's code.

**Oracle.** (a) Every width equal to width 1, bit for bit. (b) Against VerA's `evalQ`: currents, charges and conductances within 1e-9 of the row group's largest, on rails, ties at `vds = 0`, and ±4 V. (c) Where capacitances differ more, 60-digit evaluation decides (`truth.py`). Measured so far on 2,048 hard points: no NaN; currents 1e-13, charges 1e-11, conductances 5e-14; capacitances differ by over 1e-6 at 56 points and by at most 5e-3. On 300 of the n card's ±4 V points judged with 60 digits, VerA's worst is 5e-3 and the kernel's 4e-5; at 14 of them the kernel is the worse one.

**Admission.** The card's flags equal a built shape's and its pattern contains that shape's zeros and ones; else the flags-only kernel; else VerA's path as today.

**Kill lines.** On an EPYC 9654 core (VerA: 1,111 ns), over 111 ns at the better width kills "10x": `modal/bsim4_kernel.c`, commands in its header; it also times one iterate of 100 to 10,000 transistors on spinning threads. In the core: `tran_chain_100`'s evaluate region above 10 ms on one worker (66.8 today), or any transient whose accepted grid leaves ngspice's.

**What could still be wrong.** Newton paths may differ in the last bits; I argue they will not matter at 1e-13, but ran no circuit. Foundry cards may need many shapes: I had two bench cards and one PTM card.

## 4. The 13 cases

Region split of `research/multicore/runs/run-2` (EPYC 9654), against ngspice OpenMP at 16 threads. Device stage at 100 ns (transient) and 75 ns (DC), above what I measured here. A P4 wave costs 830 ns, 500 of it today's cost around a call. Assembly is taken as 0.25x for 24 columns instead of 142 (**argued**). "Planned" is FIDELITY's fixes; its evaluation is taken at 0.9x, as measured for sorted batches, on 10 to 14 threads. "Today's pool" pays the measured fork and join; "spinning" pays 1 to 2 us (argued). Ratios in brackets; `effect.py`.

| Case | ngspice, ms | Core today, 16w | K1 alone, 1 worker | Planned, no K1 | Planned + K1, today's pool | Planned + K1, spinning |
|---|---|---|---|---|---|---|
| `op_chain_100` | 2.1 | 2.31 (0.9) | 1.06 (2.0) | 0.84 (2.5) | 0.60 (**3.5**) | 0.58 (**3.7**) |
| `op_chain_1k` | 33.6 | 21.3 (1.6) | 10.9 (**3.1**) | 8.1 (**4.1**) | 5.5 (**6.2**) | 5.4 (**6.2**) |
| `op_chain_10k` | 998 | 190 (**5.2**) | 105 (**9.5**) | 77 (**12.9**) | 50 (**19.8**) | 50 (**19.9**) |
| `tran_chain_100` | 28.7 | 83.9 (0.3) | 21.0 (1.4) | 13.9 (2.1) | 14.3 (2.0) | 9.9 (2.9) |
| `tran_chain_1k` | 247 | 567 (0.4) | 207 (1.2) | 108 (2.3) | 87 (2.8) | 76 (**3.2**) |
| `tran_chain_10k` | 4,012 | 2,772 (1.4) | 2,268 (1.8) | 1,198 (**3.3**) | 780 (**5.1**) | 768 (**5.2**) |
| `tran_post_200` | 93.6 | 220 (0.4) | 68 (1.4) | 48 (1.9) | 46 (2.0) | 39 (2.4) |
| `tran_post_2k` | 1,562 | 1,060 (1.5) | 666 (2.3) | 277 (**5.6**) | 231 (**6.8**) | 221 (**7.1**) |
| `dc_sweep_64` | 11.2 | 56.2 (0.2) | 10.9 (1.0) | 3.7 (**3.0**) | 1.4 (**8.3**) | 1.4 (**8.3**) |
| `dc_sweep_1024` | 103 | 467 (0.2) | 234 (0.4) | 41 (2.5) | 18 (**5.6**) | 18 (**5.6**) |
| `ac_cs_1001` | 2.3 | 0.87 (2.6) | 0.50 (**4.5**) | 0.18 (**12.6**) | 0.16 (**14**) | 0.16 (**14**) |
| `ac_amp_100` | 24.2 | 15.0 (1.6) | 21.3 (1.1) | 6.0 (**4.0**) | 5.2 (**4.7**) | 5.2 (**4.7**) |
| `op_mesh_1k` | 173 | 494 (0.4) | 458 (0.4) | 20.7 (**8.4**) | 18.8 (**9.2**) | 18.4 (**9.4**) |

- With K1 and everything planned, 10 of 13 reach 3x on today's pool and 11 on a spinning one.
- **`tran_chain_100` and `tran_post_200` stay short, and evaluation no longer explains it.** Their evaluation falls to 6 and 9.7 ms on one worker; what remains is 8.3 ms of assembly, convergence test and time no region claims (5.7 ms of it), and on `tran_post_200` thin factor, solve and step passes.
- 100 transistors are 8 to 10 us an iterate on one core. Threads cannot help there until a fork and join costs about 1 us.

## 5. Not settled

- **Zen 4 time.** Only llvm-mca (12% fewer cycles than here) and the conservative 100 ns. The `modal/` file settles it.
- **How many shapes real libraries need,** and so whether K6 is needed. The generator is a Python prototype; its passes take about 40 ms there, so well under a millisecond compiled is argued, not measured.
- **The kernel inside the core:** iteration counts, step grid, assembly at 24 columns.
- **Models with bias-dependent loops** cannot be if-converted this way. BSIM4 and PSP103 have none; the other models were not checked.
- PSP103 used default parameters; no foundry card was available.

**Scripts and logs** (here): `dag.py`, `model.py` (reader, derivatives, counts), `shapes.py`, `emit2.py` with `bench2.c`, `emitzig.py` with `benchz.zig`, `jit.py`, `refold.py`, `path.c`, `budget.c`, `psp*.py`, `general.py` (PTM), `truth.py`, `hard.py`, `hardc.py`, `ladder.zig`, `ngcount.py`, `f32.py`, `effect.py`; `logs/`. Binaries were deleted; `zb.sh` rebuilds the Zig dumpers. `pip` installed `mpmath`; a mistyped command also downloaded an unrelated PyPI wheel (`nothing`), which was not installed and is deleted.
