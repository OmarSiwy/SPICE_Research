# For the cleanup: `src/analysis`, `src/device`, `src/device/kernel`, `src/device/vera`, `build/shapes.zig`, `models/`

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
| Declarations no device makes: `breakpoint`, `crossing`, `min_response_delay`, `region`, `q_unlatched`, `batch_lead`, `class_inputs`; `limit_reads`, which nobody reads | `device/model/contract.zig`, `validate.zig`, `batch.zig` `classFields`, `kernel/evaluate.zig`, `core/circuit.zig` `class_fields` | 28 | only the validator's own test device makes them; so every field is always a class field |
| What the replay learns, once at any width and once at four | `replay.zig`, `closed_replay.zig` `learn` | 22 | compared; its clock must be taken (RB2) |
| `Task`'s fields again in `Transistors`, `linearizeMoved` over `linearizeInstances`, `run.gather` over `gatherInstances`, `gathered` and `scattered` twice, `limitInputs`, `stateCount`, `Flags.offset`, and seven of one to three lines (r) | `src/device/assembly` | 57 | one caller, one value, or the same body |
| `change` and `setGmin`; `site_pattern`; `derivatives`; `Sum(3)`; `prefix`, always empty | `vera_map.zig`, `vera/tables.zig`, `family.zig`, `kernel/sum.zig`, `vera/abi.zig` | 12 | the first two share their body, the last is `""` at every call, the others have no reader but tests |

*These take a row of docs/OPTIMIZATIONS.md with them, so they need the owner's word: 500 lines.*

| What | Lines | What shows it |
|---|---|---|
| Bit-equal bypass, P1 and P2: `assembly/bypass.zig` whole (161), `Remembered` in `stage.zig` (111), `solver/nonlinear/bypass.zig` (93), eleven in `root.zig` and the plan (r) | 376 | only a pin reaches it; the replay on a budget calls no function of it. Five rows go, one of them RM2's |
| Values without slopes, a second entry of every model and kernel (V5): `assembly.evaluate`, `assemble`, `Mode.residual`, `residual` in the interface | 124 | no caller in `src`; tests take it as an oracle and can read the same values from `linearize`. It is 3.7 of the 41.9 MB of code in the library with every model |

*Not code of ours:* 26 files of `models/`, **83,209 of its 158,459 lines** of Verilog-A, are on the list `unmapped` of `build/models.zig`: `all` leaves them out and naming one stops the build. With them go some 40 lines of tables there. Eight more (`asmesd`, `asmesd_dio`, `bjt505t`, `r2_cmc`, `kinduc`, `isource`, `vsource`, `inductor`; 5,105 lines) compile, but no deck can ask for them: the reader takes its names from fixed tables (`text/netlist/models.zig`) and none is there. A program on the library may still choose them. The owner's word: they are a stock for later, not a fault.

*Done on `clean-analyses-1`* (26 December, 199 code lines): one `Context`, the two that factored by hand, linearising at the operating points, the flow of `pss`, `change` and `setGmin`, `derivatives`. Not worth a cut, tried: a sweep's record told twice in `dc` (one function is as long as the two places), `Sum(3)` (it holds a pair of `tests/codegen.zig`). `schema` is gone, and with it what `publish` said twice. `default_technique` and `forms_lane_batches` go with proposal 2. `site_pattern` and `prefix` lie in `src/device/vera`, where a cut compiles every model again: with V5. The rows of `src/device/assembly` wait for RB10.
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
3. **What the core knows of a model by its name, in one table** (section 4 has each place)**.** Five places compare names: `gated`, `chargeOfPath` and `isSwitch` in `batch.zig`, `ruleOf` in `step_charges.zig`, `kept_shape.zig` for BSIM4. A row a model in `device/model/models.zig`: 10 lines, and a new level of MOS is one row where it is now two files.

**Files with two owners:** `stage.zig` holds the layout, which lives as long as the circuit, and the stage of one run; `step_charges.zig` ngspice's rules by model and the reading of charges; `run.zig` both families of devices (proposal 1).

**The order to read in:** `vera/abi`, `device/models`, `device/batch`; `assembly/staged`, `stage`, `run`, `root`; `kernel/grouping`, `pull`; the technique; `small_signal/linearized`; then `analysis/op`, `ac`, `tran`. The replay (`kept_shape`, `blocks`, `inner`, `replayed`, `replay`, `closed_replay`) last.

## 4. The sum

| | Lines |
|---|---|
| Nothing lost | 370 |
| With the owner's word on six rows of the register | 500 |
| Proposals 1 (whole), 2 and 3, less the `.va` files and what the rows above already count | 1,500 |
| **All** | **2,370**, some 150 of them outside this ground's 10,556; and 83,209 lines of models no build compiles |

## 4. What the core knows of a model by its name

By reading, 26 December 2026, on `main` fa0a0c51. **On paper: no code before it has been read.** A production model tells the core of itself in its layout record (`src/device/vera/abi.zig`): rows, sites, patterns, noise, states, whether it limits. What stands there is asked of every model alike. These seven places ask for a name instead:

| Place | Names | What hangs on it | Why by name | What it would take to go |
|---|---|---|---|---|
| `step_charges.zig` `ruleOf` | `bsim3`, `bsim4va`; `mos1`, `mos2`, `mos3`, `mos6`, `mos9`; `diode` | which charges the step's error is asked of: the nodes but the source, the gate's three alone, the first site alone; every other production model all its nodes | ngspice's C tests these in each model's own `*trun.c`, OSDI in one way for all | the two rules by sites: the model files say already which charges count (`vera_lte = 0`); a mask of sites in the record, if VerA hands it out. The rule of BSIM3 and 4 is ngspice's habit and in no file: it stays a word somewhere |
| `batch.zig` `remember_no_charge`, by `sumsCharge` | nine: `bsim4va`, `hicumL2_va`, `ideal_switch`, `isource`, `mextram`, `psp104`, `psp104t`, `vbic13_4t`, `vsource` | what is remembered from point to point is no charge: else a periodic analysis and an alternating sensitivity refuse the model | the record counts states and does not say of what | a kind for each state in the record: a charge, a position, another number. **A new model that remembers something else is refused until its name is here** |
| `batch.zig` `chargeOfPath` | `mes`, `jfet2`; the five levels of MOS | a card without `cgs` and `cgd`, or without an oxide, has no such charge, so it is not refused | which parameter makes the charge is in the model's text alone | a column with the parameters that must all be zero; for the oxide it asks already whether the card is another with more of it |
| `batch.zig` `isSwitch` | `ideal_switch` | hysteresis (`vh`) is refused where points do not know one another; a position is handed on, or refused | as above: a state that is a position | the same kind for each state |
| `batch.zig` `gated` | everything that begins with `bsim4va`, `psp103`, `bsimcmg` and has kernels | nothing but time: 20 us a card saved before the wave-order start is weighed; the answer without the names comes from the model's DC pattern | a short cut | ask only where the start is weighed at all: `Features.gated` is filled for every session, and read for an operating point with 64 outputs a device. To be timed on SkyWater's many cards |
| `kept_shape.zig` `judged` | everything that begins with `bsim4va` | which transistors replay on a budget (RB3) | the rule was judged for that model alone | nothing: it is a verdict of ours and not the model's. A column `replays` |
| `advise/reference.zig` | `bsim4va` | the chain that a calibration times; without the model one of our own devices | one has to be chosen | nothing: a choice, and it has its way without |

By kind and not by name, and so checked by the compiler: the line without loss, `.line`, in `assembly/lines.zig` (five times), `operating_point/held.zig` and `run/refusal.zig`. It is a device of ours with a memory of its own; one case, so no seam.

Outside the core, where names belong: the build (`build/models.zig`: the default, releases with other module names, two with string escapes, one with values inside, nine unjudged; `build/shapes.zig`: whose cards have kernels), and the reader (`text/netlist/models.zig`: levels, synonyms, units, what is missing or idle; `cards.zig` and `naming.zig`: `mos2`, `bsim4va`, `diode`, `mesa` and the names of noises). `cards.zig` holds facts of single models whose like stand in `models.zig`.

**What I would do**, if it is to be done, in this order:

1. *One table in `src/device/model/models.zig`*, a row a model that differs from the rest: `.{ .name, .step = .gates, .remembers = .charge, .needs = &.{"tox"}, .replays = false }`. Rows for some 18 models; `ruleOf`, `sumsCharge`, `chargeOfPath`, `isSwitch` and `judged` read their column. The rule's type moves from `assembly` down to `device`. Lines: some 10 less, a guess; the same bytes, since every answer is the same. What it brings is the change drill: a new level of MOS with Meyer's charge is one row, where it is now two lists in two files. Forgotten in `chargeOfPath` it is refused even without an oxide, which is loud; forgotten in `ruleOf` its step is judged by all nodes, which only a test sees, and that one looks at names of `mos` and one digit alone.
2. *What VerA could say instead*, answered by `vera` on 26 December from VerA 54b611d9 and the devices it generates; nothing built.
   - **Which charges the step's error counts: it says so today,** a flag a site (`q_lte`), and it is what `ruleOf` names for the five levels of MOS and the diode. In the record it would be one field. *It is not the whole rule:* `ruleOf` also says whether the error is asked by site or by node, and four models that carry `vera_lte = 0` get all their nodes today, so nobody reads their flags: `gummel_poon`, `jfet2`, `hfet1`, `vbic13_4t`. By the flags alone their steps and their bytes would move. So a second word stays in the table, or those four are judged against ngspice first.
   - **What a state is: half.** The charges that VerA sums itself it knows by name; of a variable that the model's text keeps it knows that it is kept and not what it means, a charge in MOS1 and a position in a switch alike. An attribute in the file would do, in twelve files, and VerA would have to learn it.
   - *The kinds are not three.* HICUM/L2 and MEXTRAM do sum a charge along the path, at nodes that noise alone moves or with a factor of the card, and must not be refused for it: the kind that counts is a charge **that moves the answer**. And MOS1 to 9, `jfet2` and `mes` keep a flag, that a first point was accepted.
   - *The list names two too many:* `vsource` and `isource` have no state in the record, so their names in `remember_no_charge` do nothing.
   - A state belongs to the kernel as well as to the model: BSIM4's general form has four, its kernels none.

   So the table of 1 is the way, and of VerA's word only the flags are worth a field, when the ABI changes for another reason. Nothing of the kind is coming.
3. *Not:* a declaration in the hand-written contract for delays, or a word in the model files for replay.

A guard for the first: a test that names every model with states and asks that its row says what they are, so that the default can never be taken by silence.
