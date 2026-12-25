# GPU builder report (plan phase 6): the oracle on cards, the calibration tool, measured machine files

The code measured here left the core on 24 December 2026 (DECISIONS G9). To repeat a run, check out 106e4978.

Branch `gpu`, from `main` 3943b15, `main` merged at beb6b9c (the `perf`
landing). Cards rented on Modal (workspace `omarsiwy`, environment
`Claude`); every container is in `research/gpu/SPEND.md`. Decisions are
DECISIONS G1 to G8; requests 11, 18 and 25 are answered and 45 and 46
filed. Raw outputs of every run are in `research/gpu/runs/`; the scripts
that ran them in `research/gpu/modal/`.

## 1. In short

- Every CUDA entry the core exports (31) matched the host's width-1 run
  bit for bit on four card models: L4, A100 80GB PCIe, A100-SXM4-80GB and
  H100 80GB HBM3 (driver 620.70.10), in the ReleaseFast program, in two
  sessions per card type. Recorded per entry in section 2. The Debug
  program cannot start on Modal's sandboxes (G6).
- `zig build calibrate` measures this host and its first CUDA card and
  writes a machine file, each row with its evidence, repeats and spread
  (G3, G4). Four files are shipped beside round 4's examples:
  `tests/placement/machines/{l4,a100,h100}_calibrated.zon` (the cards set
  `oracle_passed`) and `host_xeon_2c_calibrated.zon` (this host, no card).
- On the L4, A100 and H100 files the planner keeps all 25 bench cases on
  the host (section 4): the hand-written models need 617 to 746 instances
  per launch to repay a card, and BSIM4, which would repay one, has no
  CUDA entry. No case ran on a card; had one been placed there, the spine
  would have refused it (`not_built`, request 45). Section 4 also sets the
  host's measured regions against this host's calibrated file.
- Production models on cards (item 5) does not fit this phase: nothing
  emits a production model's evaluation for a card, and round 4's cost of
  doing so is above this phase's build budget (section 5, request 46).

## 2. The bitwise oracle on cards

`tests/gpu_oracle.zig` (G1): one test per exported entry against the
host's width-1 run on one worker, bit for bit with a produced NaN equal as
a class, and a coverage test that fails when an exported entry has no
test. `zig build oracle` installs it as `gpu-oracle`; the cards ran the
program built on a Modal CPU sandbox (`-Doptimize=ReleaseFast`,
`-Dcpu=x86_64_v3`, `-Dmodels=diode`; G5).

Sessions: `l4-2`, `a100-1`, `h100-1` ran the programs of 4f49412; `l4-3`,
`a100-2`, `h100-2` those of 9d539f1. The kernels and the suite are the same
in both (9d539f1 changed only the calibration and a doc comment); the
hand-back commit changes neither. `l4-1` (c0d4a44) passed 24 entries and
then stopped on a bug of the suite's own download buffers in `gather`
(freed at the wrong alignment, a card-only path; seen red locally, fixed in
4f49412).

| Entry | L4 (`l4-2`, `l4-3`) | A100 80GB PCIe (`a100-1`) | A100-SXM4-80GB (`a100-2`) | H100 80GB HBM3 (`h100-1`, `h100-2`) |
|---|---|---|---|---|
| coverage: the suite covers exactly the exported entries | pass, pass | pass | pass | pass, pass |
| `sample_exponential` | pass, pass | pass | pass | pass, pass |
| `rt_linearize` | pass, pass | pass | pass | pass, pass |
| `rt_residual` | pass, pass | pass | pass | pass, pass |
| `lrs_linearize` | pass, pass | pass | pass | pass, pass |
| `lrs_residual` | pass, pass | pass | pass | pass, pass |
| `sql_linearize` | pass, pass | pass | pass | pass, pass |
| `sql_residual` | pass, pass | pass | pass | pass, pass |
| `cnl_linearize` | pass, pass | pass | pass | pass, pass |
| `cnl_residual` | pass, pass | pass | pass | pass, pass |
| `em1_linearize` | pass, pass | pass | pass | pass, pass |
| `em1_residual` | pass, pass | pass | pass | pass, pass |
| `cubic_linearize` | pass, pass | pass | pass | pass, pass |
| `cubic_residual` | pass, pass | pass | pass | pass, pass |
| `toggle_linearize` | pass, pass | pass | pass | pass, pass |
| `toggle_residual` | pass, pass | pass | pass | pass, pass |
| `nand_linearize` | pass, pass | pass | pass | pass, pass |
| `nand_residual` | pass, pass | pass | pass | pass, pass |
| `em1_limit` | pass, pass | pass | pass | pass, pass |
| `em1_shift` | pass, pass | pass | pass | pass, pass |
| `sql_limit` | pass, pass | pass | pass | pass, pass |
| `sql_shift` | pass, pass | pass | pass | pass, pass |
| `sum2` | pass, pass | pass | pass | pass, pass |
| `sum3` | pass, pass | pass | pass | pass, pass |
| `gather` | pass, pass | pass | pass | pass, pass |
| `reduce` | pass, pass | pass | pass | pass, pass |
| `lu_factor` (dense; a singular lane flagged as on the host) | pass, pass | pass | pass | pass, pass |
| `lu_solve` | pass, pass | pass | pass | pass, pass |
| `lu_replay` (sparse; a lane failing its pivot check flagged as on the host) | pass, pass | pass | pass | pass, pass |
| `lu_replay_solve` | pass, pass | pass | pass | pass, pass |
| `apply_matrix` | pass, pass | pass | pass | pass, pass |
| `newton_update` | pass, pass | pass | pass | pass, pass |
| Debug program | not run (G6) | not run | not run | not run |

Each program run took 0.9 to 1.4 s, the driver's JIT of the `sm_75` PTX
included. Each card model passed every entry, so each of the three
calibrated files sets `oracle_passed`; the two A100 form factors both pass,
the file is the SXM4's.

## 3. Calibration rows against round 4's

`zig build calibrate` (G3, G4). The cards' host is the Modal sandbox's (8
cores granted, 24 visible); round 4's files have no host. Round 4's figures
are its example files (`tests/placement/machines/a100.zon`, `h100.zon`) and,
for the L4, research round 4's report (`r4/gpu/REPORT.md`).

| Row | L4 | L4, round 4 | A100-SXM4 | A100, round 4 | H100 | H100, round 4 |
|---|---|---|---|---|---|---|
| FP32 per FP64 (driver, `published`) | 64 | 49 measured | 2 | 1.99 | 2 | 1.83 |
| Driver start, ms | 168 | none | 286 | absent | 351 | absent |
| Launch and wait, us | 7.36 | 7.1 to 8.0 (three cards) | 10.96 | 8.0 | 7.25 | 8.0 |
| Evaluation round trip, fixed, us | 7.86 | none | 11.1 | absent | 7.34 | absent |
| Bus, GB/s | 4.5 (pageable, slower way) | 12.3 to 13.2 pinned; pageable 4.4 to 16.1 | 6.7 | 26 pinned | 10.9 | 54 pinned |
| Stream, TB/s | 0.244 | 0.24 | 1.74 | 1.66 | 3.00 | 2.96 |
| Cache, TB/s | 1.59 | 2.2 | 1.59 | 4.1 | 2.24 | 6.4 |
| Chain step, us | 1.09 | none | 1.06 | absent | 0.84 | absent |
| Pair of one lane, 24-byte form, ps | 58.4 | 69 to 76 | 18.1 | 12.3 | 8.3 | 6.7 |
| Evaluation break-even, instances | 617 | 90 to 111 | 746 | 44 | 617 | 31 |

Where they disagree, and why:

- **Bus.** Round 4 measured pinned memory; the core copies from pageable
  memory (`exec.DeviceColumn`), so the row is pageable, the slower of the
  two directions, and the planner prices the core's own copies with it.
  The L4's and A100's values sit inside round 4's pageable range. The
  field's doc comment said "pinned" and now says what is measured.
- **Cache.** Ours is launch-bound: 200 queued launches of `sum2` over
  2^18 elements (6.3 MB, inside L2) take 2.8 to 4 us each, about a queued
  launch's own cost, so the rate is the launch rate times 6.3 MB. Round 4
  looped inside one kernel. The row is kept with its evidence; a kernel
  that loops over its range would measure the cache itself (section 7).
- **Pair price.** Ours is 1.2 to 1.5x round 4's on the A100 and H100 and
  0.8x on the L4. Ours is `lu_replay` on a nested-dissection grid of 4,096
  unknowns between 16,384 and 131,072 lanes (the core's own kernel, its own
  index tables); round 4's was a stand-in kernel streaming 16 to 24 bytes
  per pair. The core's kernel reads its tables per pair as well.
- **Break-even.** Ours is the smallest crossover of the core's
  hand-written models (`em1` binds on the L4 and H100, 617; `em1` on the
  A100, 746) against one core of the card's own host, kernels only (the
  planner adds the bus). Round 4's was a stand-in sized to BSIM4 (about
  0.8 us of host work per instance); the hand-written models cost 2 to 76
  ns per instance on the host, so the card's 7 to 11 us round trip needs
  ten times the instances. Per model at 1,048,576 instances the card is
  27 to 95x one host core on the L4, 59 to 129x on the A100 and 163 to
  261x on the H100.
- **FP32 per FP64** is the driver's figure (`published`); round 4 timed
  it (1:49 on the L4).
- **Factor rows.** One lane's factor as a single call of the card's
  `lu_factor` (one pivot step per chain step, 0.84 to 1.09 us) is 48 to 66x
  the host's one-lane replay and solve on the path matrices (1,000 and
  16,000 unknowns) and 64 to 113x on the grids (256 and 2,304 unknowns), on
  every card (round 4: 116 to 171x for an index-chasing chain against a
  stand-in host loop). The planner keeps a single factor on the host on
  these files.

This host (`host_xeon_2c_calibrated.zon`, 2 cores, Xeon at 2.30 GHz):
stream 25.2 GB/s over both cores (the bench's own file: 14.8 on one
thread), the replay's pair 0.52 ns at width 1 on the 4,096-unknown grid
(the bench's file: 0.434 on the thick SRAM array's supernodes), best width
8 (the bench's file: 4, from the 64-lane transient sweep), and each
model's pass from 1 to 1,048,576 instances on one core, the four default
production models included. Rows below about 1 us carry spreads above 1:
they are the clock's resolution (G4).

## 4. First card placement

`zig build bench -Dprobe -- machine=<file>` (G7) prices every bench case
against a machine file and prints the plan after each case's table. It ran
on this host against each of the four calibrated files and against the
bench's own file (outputs in `research/gpu/bench/`).

**The planner places nothing on a card.** On the L4, A100 and H100 files
all 25 cases keep evaluation and the factor on the host, so no case asked
for a card, the spine's refusal (`not_built`) was never reached, and there
is no card region to set against a prediction. The reasons it gives for
evaluation, per file (L4 / A100 / H100):

| Reason (`plan` text) | Cases | Which |
|---|---|---|
| no model has enough instances per launch | 15 / 15 / 15 | every case whose largest batch is below the break-even (617, 746, 617 instances): the small circuits, the sweeps' single points, every BSIM4 case whose batch is under it |
| the card does not repay its fixed costs by the margin | 4 / 6 / 4 | `prelayout_single_large`, `ensemble_op`, `prelayout_sweep`, `tran_prelayout_sweep` (and, on the A100, two more): the batch is large enough, but the saving per pass, after the 7 to 11 us round trip and the bus at 4.5 to 10.9 GB/s, does not repay the driver start (168 to 351 ms) by the 1.3x margin over the case's passes |
| the work that stays on the host caps the gain below the margin | 3 / 1 / 3 | `postlayout_thick_dc`, `postlayout_thin_dc`, `tran_postlayout_thin`: the factor and solve stay on the host and bind |
| the machine file has no rows that price this | 3 / 3 / 3 | `prelayout_bsim4_large`, `prelayout_bsim4_sweep`, `tran_prelayout_bsim4_sweep`: BSIM4 has no card row, because it has no CUDA entry (section 5) |

The factor stays on the host on every case: 48 decisions (16 per file)
for want of a row that prices it, because the case's factor lies outside
the pair counts of the two factor rows nearest its thickness and the
planner does not extrapolate (the files measure four sizes, 999 to
1,249,809 pairs); 12 because the card's single call does not repay its
fixed costs; 15 lane batches going whole to the side that evaluates them.

So on these files the card wins nothing the bench asks: its hand-written
models are cheap on a host core (2 to 76 ns per instance) and the bench's
batches are at most tens of thousands of them; BSIM4, which would repay a
card (round 4's break-even 30 to 70 instances), cannot run on one. What
the card would win is in section 3's crossovers: past 617 to 746
instances of the cheapest-to-repay model, 27 to 261x one host core per
pass at a million instances, kernels only.

**Predicted against measured on this host.** Against
`host_xeon_2c_calibrated.zon`, the bench's table sets each region's
measured time per item beside the file's rate (`distance`):

- *Evaluation*: within 0.38 to 1.42x the file's model rows on 22 of the
  25 cases; the BSIM4 cases at 0.46 to 0.71x, as the file's rows are one
  core's and the bench evaluated them on both. Three are slower than the
  rows say: `postlayout_thin_dc` 4.9x, `ac_sweep` 2.8x,
  `tran_postlayout_thin` 2.2x.
- *Factor*: the file's pair price (0.52 ns, a replay of an ordered grid)
  predicts the replay-bound cases: `postlayout_thick_dc` 0.92x,
  `postlayout_bsim4_mesh_dc` 1.18x. Everywhere else the factor region is
  5 to 63x the pair price per item: fresh pivoted factors, symbolic work
  and small matrices that a pair price does not describe (the bench's own
  file, 0.434 ns, shows distances of the same order).

The plan also takes the file's host for this one: on a card file the
planner chose widths and threads from the card's 8-core host, so the same
cases ran slower here (`prelayout_bsim4_large` 2,086 ms on the L4 file
against 1,048 ms of evaluation alone on this host's file). A machine file
prices its own host only.

The spine path that would run a card placement does not exist (request
45): `run.unbuilt` refuses a plan with evaluation or the factor on a card.

## 5. GPU model images (item 5)

What it would take, from what exists here and what round 4 measured:

1. **An entry to compile.** Nothing in the core emits a production
   model's evaluation for a card: `kernel.exported` holds the hand-written
   models only, and a production batch runs through VerA's host library
   (`kernel.library`, one C-ABI call per chunk). VerA 0.23.0's generated
   Zig is written to compile for a GPU (its device generator keeps prints
   and file I/O out of `eval` because "SPIR-V/PTX" cannot take them), so
   the path is an evaluation entry per production model over the
   library's columns, compiled for `nvptx64` in the build as Gompute
   compiles the hand-written entries, then an oracle test per entry
   against the library at width 1.
2. **PTX.** Round 4 built ESpice (VerA 0.23.0, the same models): the VerA
   compiler 374 s in one process, 88 host model objects about 18 minutes
   on 16 cores, 11 kernel images with `ptxas` inside that window, 2,058 s
   in all; ESpice records 41 minutes of `ptxas` for its full set.
3. **SASS per card.** `ptxas` and `fatbinary` from a CUDA toolkit image
   (round 4: `nvidia/cuda:13.0.2-devel-ubuntu24.04`), once per
   architecture: `sm_89` (L4), `sm_80` (A100), `sm_90` (H100). Without it
   the driver compiles the PTX at first load: BSIM4 14.5 s, PSP103 49.5 s
   on an H100 (round 4); with SASS embedded, 0 to 9 ms.

Not done here: step 1 is a feature of the device stage and the build, not a
measurement, and steps 2 and 3 for the default set (`bsim4va`, `psp103`,
`mos1`, `diode`) over three architectures would take most of the hour of
CPU build time this phase has (26 minutes are spent, section 6) before a
first run. Filed as request 46.

## 6. Spend

From `research/gpu/SPEND.md`: L4 392 s of 600, A100 52 s of 1,800, H100
33 s of 900, CPU-only 1,570 s of about 3,600 (four containers: a failed
transfer helper and three 16-core builds). Every GPU function had a
timeout of at most 420 s, no retries, one container, single use, a 2 s
idle window and no Modal access from inside. Two GPU containers (g3, g4)
overlapped by about 10 s, against the brief's one at a time; noted in the
ledger, and every later one ran alone. `modal app list` ends with every
`gpu6-*` app stopped. The volume `r4gpu-data` was not touched.

## 7. What remains

- **A card path in the device stage** (request 45): the planner's card
  placements are refused today, so no bench case has run on a card and
  section 4 has no measured card region.
- **Production models on cards** (request 46, section 5).
- **The Debug oracle on a card**: it could not start on Modal's sandboxes
  (G6); a card host outside gVisor would run it.
- **Calibration rows**: a cache row from a kernel that loops inside L2; a
  pinned bus row beside the pageable one if the core ever copies from
  pinned memory; host rows below 1 us timed over many calls per sample;
  lane rows and factor rows at more sizes and thicknesses (section 4: the
  planner priced no case's factor from four rows); the host
  factor's scaling row is one lane's replay over every core (about 1), not
  a lane batch's.
- **The three example files** stay as the brief's numbers; the calibrated
  files are beside them, not in their place.
