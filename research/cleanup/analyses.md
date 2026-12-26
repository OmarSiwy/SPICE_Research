# For the cleanup: `src/analysis`, `src/device`, `src/kernel`, `src/vera`, `build/shapes.zig`, `models/`

By reading and by searching for callers in `src`, `tests`, `tools`, `bench`, `research` and `build`, 25 December 2026, on `main` f97210f0 with `kernels-old-levels`. **Nothing was tried; lines are estimates**, code lines without comments and tests. The ground has 10,556 of them. A row marked (r) was read by a helper and only sampled here.

## 1. What can go

*Nothing is lost by these: 370 lines.*

| What | Where | Lines | What shows that it is safe |
|---|---|---|---|
| `Context` with the same eight fields | ten of the fourteen files of `src/analysis`: all but `op`, `dc`, `tran`, `pss` | 98 | compared word for word; one in `small_signal`, which all ten import |
| `default_technique` and `forms_lane_batches` | all fourteen, `registry/analysis.zig`, `run/root.zig`, `sched/schedule.zig` | 42 | `charge_flux_mna` and `true` fourteen times; `false` in tests alone |
| `G + jwC` factored by hand | `sp.zig` `sweep`, `sens.zig` `respond` | 35 | `small_signal.Factors` does it, and `noise` and `port_noise` call it |
| The sum of all instances, for `evaluations` | all fourteen | 23 | one method of `Circuit`; and nobody reads what `evaluations` gives, so all of it can go ([run.md](run.md)) |
| Linearising at the lanes' operating points | `ac`, `sp`, `pz`, `tf`, `noise`, `port_noise` | 20 | the same steps in the same order |
| Names and data copied, the scale named again | `publish` of `ac`, `pac`, `dc`, `pss`, `tran` | 17 | `schema` says both as well, and has no caller: one of the two goes ([run.md](run.md)) |
| A flow made and its sources held, three times; a sweep's record told twice | `pss.zig`, `dc.zig` | 16 | read side by side |
| Declarations no device makes: `breakpoint`, `crossing`, `min_response_delay`, `region`, `q_unlatched`, `batch_lead`, `class_inputs`; `limit_reads`, which nobody reads | `device/contract.zig`, `validate.zig`, `batch.zig` `classFields`, `kernel/evaluate.zig`, `core/circuit.zig` `class_fields` | 28 | only the validator's own test device makes them; so every field is always a class field |
| What the replay learns, once at any width and once at four | `replay.zig`, `closed_replay.zig` `learn` | 22 | compared; its clock must be taken (RB2) |
| `Task`'s fields again in `Transistors`, `linearizeMoved` over `linearizeInstances`, `run.gather` over `gatherInstances`, `gathered` and `scattered` twice, `limitInputs`, `stateCount`, `Flags.offset`, and seven of one to three lines (r) | `src/device/assembly` | 57 | one caller, one value, or the same body |
| `change` and `setGmin`; `site_pattern`; `derivatives`; `Sum(3)`; `prefix`, always empty | `vera_map.zig`, `vera/tables.zig`, `family.zig`, `kernel/sum.zig`, `vera/abi.zig` | 12 | the first two share their body, the last is `""` at every call, the others have no reader but tests |

*These take a row of docs/OPTIMIZATIONS.md with them, so they need the owner's word: 500 lines.*

| What | Lines | What shows it |
|---|---|---|
| Bit-equal bypass, P1 and P2: `assembly/bypass.zig` whole (161), `Remembered` in `stage.zig` (111), `solver/nonlinear/bypass.zig` (93), eleven in `root.zig` and the plan (r) | 376 | only a pin reaches it; the replay on a budget calls no function of it. Five rows go, one of them RM2's |
| Values without slopes, a second entry of every model and kernel (V5): `assembly.evaluate`, `assemble`, `Mode.residual`, `residual` in the interface | 124 | no caller in `src`; tests take it as an oracle and can read the same values from `linearize`. It is 3.7 of the 41.9 MB of code in the library with every model |

*Not code of ours:* 26 files of `models/`, **83,209 of its 158,459 lines** of Verilog-A, are on the list `unmapped` of `build/models.zig`: `all` leaves them out and naming one stops the build. With them go some 40 lines of tables there. Eight more (`asmesd`, `asmesd_dio`, `bjt505t`, `r2_cmc`, `kinduc`, `isource`, `vsource`, `inductor`; 5,105 lines) compile, but no deck can ask for them: the reader takes its names from fixed tables (`frontend/models.zig`) and none is there. A program on the library may still choose them. The owner's word: they are a stock for later, not a fault.

*Done on `clean-analyses-1`* (26 December, 199 code lines): one `Context`, the two that factored by hand, linearising at the operating points, the flow of `pss`, `change` and `setGmin`, `derivatives`. Not worth a cut, tried: a sweep's record told twice in `dc` (one function is as long as the two places), `Sum(3)` (it holds a pair of `tests/codegen.zig`). `schema` is gone, and with it what `publish` said twice. `default_technique` and `forms_lane_batches` go with proposal 2. `site_pattern` and `prefix` lie in `src/vera`, where a cut compiles every model again: with V5. The rows of `src/device/assembly` wait for RB10.
*Done on `clean-bypass` and `clean-assembly`* (26 December): bit-equal bypass, P1 and P2; what replay learns, once for transistors with inner nodes and without (`made.learned`); `linearizeMoved` and `linearizeInstances` over one body; `limitInputs`; `Flags.offset`. Of that last row there still stand `Task` beside `Transistors`, `run.gather` beside `gatherInstances`, `gathered` and `scattered`, and `stateCount`.
The row of `contract.zig` is done by vera on `clean-values`: the eight declarations. What it leaves in `core/circuit.zig` is one order over every field.
One price: the ten contexts were ten types, so each analysis had `Factors.init` compiled for itself; now one serves four, and the compiler places other calls inside `noise.run`: 95 instructions more a frequency, `typed.rare` 1.007 of its instructions, `typed.filter_bank_1k.noise` 0.998.

## 2. The traps

- **`Prerequisites.max` is 4 and no analysis asks for more than one.** `rows_per_query` hangs on it, and `pac` needs `pss` needs `op`: three rows a query. The bound is the chain's.
- **`ac` cuts its own segments and does not use `Factors`:** 0.466 of the time on `grid_ac_1k` (SS14).
- **A context's optional fields are read by name** (`@hasField` in `run/root.zig`): one context for all would tell the planner that every analysis can bypass, window and start by waves.
- **`requires` and `provides` stay for the linear solvers:** `unmet` refuses a pinned dense LU, torn or held factor under an analysis that needs `A^T`.
- **What is inside a device is compiled apart** (NL14): in one object BSIM4's `linearize` went from 949 to 988 ns.
- **One element alone at width 1** (VK15): 0.86 to 0.90 of the run on small circuits. **Outputs sixteen elements at a time:** 1,241 to 872 ns. **Two linearisations:** 55 to 66 ns without charges for 88 to 106 (VK5).
- **`moved` stands in `vera/window.zig` and in `kernel/moved.zig`:** the first is compiled for a card, without the core. Its bodies are inlined by a `sed` on `pub noinline fn`, which says nothing if it finds none.
- **The order of `shapes.all` decides:** the first kernel that admits a card serves it, those with folded zeros first (0.95 of a run on SkyWater). A shape that is gone is seen by one test and by no result.
- **`Rule.states` and `boundingStates`** look like a special case of MOS1 to MOS3. Without them the step tested the body's charge alone, and rejected steps fell on every deck (VK17).
- **Forms of model files the generator needs:** four charges against the source in `b3soidd.va` (VK18), no `atan` or cosine for VDSAT in `mos2.va` (VK17; 1.3% on `hussamp`, which no kernel takes).
- **In `src/device/assembly`** (r): the loop for one lane in `pull.zig` (KR10, 0.918 to 0.902), three loops in `alone` (GA1), `Asked` and `Shared` (KR10; `late.zig` clears them), two `turned` (RB2, DN4), packs padded to four (DN4), zeroed charges at rest (VK5), `block_weights` set to NaN (GA4).

## 3. Architecture: three proposals

1. **One family of devices.** Eight hand-written models have a contract of their own beside VerA's (`contract`, `family`, `validate`, `models/`, `kernel/evaluate`, `accept`, `limit`), and `run.zig`, `noise_sources.zig`, `parameters.zig` and `batch.zig` branch on it. A deck reaches one of the eight, the coil `lrs`; `sql`, `rt`, `cnl`, `em1` and `toggle` serve the bench and the calibration, `cubic` and `nand` tests alone.
   *Small step:* give them the library's entries, so that `run.zig` has one path: 95 lines, the same devices.
   *Whole step:* write them as `.va` files: some 1,600 lines go for about 150 of Verilog-A, and `tests/devices.zig` (525 lines with comments) with them. It moves the counts of every bench case built on them, so it comes before the ledger's first record or renews it. The default build then needs the coil's model.
2. **No registry of techniques.** One file, one tag in `plan.Technique`, and the spine picks it by a constant. EXTENDING.md names the gap itself: the contract asks for three functions, and the analyses call at least five more. `registry/technique.zig`, the link between the two registries and `comptime technique` in every `run` go: 100 lines, and 55 functions that take `comptime T: type` could name the module. A second formulation would then be a change of code, not a file: the owner's rule in AGENTS.md says otherwise today.
3. **What the core knows of a model by its name, in one table.** Five places compare names: `gated`, `chargeOfPath` and `isSwitch` in `batch.zig`, `ruleOf` in `step_charges.zig`, `kept_shape.zig` for BSIM4. A row a model in `device/models.zig`: 10 lines, and a new level of MOS is one row where it is now two files.

**Files with two owners:** `stage.zig` holds the layout, which lives as long as the circuit, and the stage of one run; `step_charges.zig` ngspice's rules by model and the reading of charges; `run.zig` both families of devices (proposal 1).

**The order to read in:** `vera/abi`, `device/models`, `device/batch`; `assembly/staged`, `stage`, `run`, `root`; `kernel/grouping`, `pull`; the technique; `small_signal/linearized`; then `analysis/op`, `ac`, `tran`. The replay (`kept_shape`, `blocks`, `inner`, `replayed`, `replay`, `closed_replay`) last.

## 4. The sum

| | Lines |
|---|---|
| Nothing lost | 370 |
| With the owner's word on six rows of the register | 500 |
| Proposals 1 (whole), 2 and 3, less the `.va` files and what the rows above already count | 1,500 |
| **All** | **2,370**, some 150 of them outside this ground's 10,556; and 83,209 lines of models no build compiles |
