# Verdicts: when work goes to a card, and which cards

Topic: [08-gpu](../08-gpu.md). The planner side was built, priced real cards and never ran a plan on one; it left the core on 24 December 2026 (CORE-CUT). "Argued here" marks arithmetic on the cited rows.

### ES-R1 Placement is a pure function: TAKEN

**What it is.** The choice of CPU or card is a pure function of the machine file and the problem's counts. No clock, no probe, no record of earlier runs, no pool state.

**Reasoning.** ESpice's probe took 439 us and then 1,074 us on one circuit, depending on the core the thread sat on, and flipped the verdict. Where both sides agree only within tolerance, a flipped verdict changes output bytes. On datacenter cards ESpice's single circuits agreed with the host to 9e-15 V, not in bits, while its lane runs were byte-identical.

**What it assumed.** Rows go stale when a kernel changes; see ES-HK.

**Next.** Settled.

**Evidence.** [espice 08: Rule 1: placement is a pure function](../sources/espice/08-placement.md#rule-1-placement-is-a-pure-function), [r4 gpu2: 4. Decks under `cuda` and `cpu` on the same host](../sources/r4/gpu2/REPORT.md#4-decks-under-cuda-and-cpu-on-the-same-host); code `plan/place.zig`

### ES-CAL One calibration run per machine and build: TAKEN

**What it is.** One tool measures a machine's rows (launch, bus, stream, evaluation at several sizes, factor sizes) and writes a file with evidence, repeats and spread. A missing row keeps that work on the host.

**Reasoning.** Runs in 5 to 19 s on an L4, A100 and H100. It corrected the published rows for the core's own copies: 4.5 to 10.9 GB/s from pageable memory against 12 to 55 pinned.

The pattern is old: FFTW's wisdom (measure once, keep a file, refuse to guess without one), ATLAS (time on the user's machine), StarPU (rows per kernel and machine, dropped when a kernel changes). MAGMA and CHOLMOD ship typed thresholds from someone else's machine, which is the habit to avoid.

**What it assumed.** The host rows were taken on the card's host, 8 cores of a shared sandbox.

**Next.** Repeat after R5-K1 lands, or every evaluation row is 12x off.

**Evidence.** [core gpu: 3. Calibration rows against round 4's](../../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s), [espice 08: 3. The calibration run](../sources/espice/08-placement.md#3-the-calibration-run), [espice 08: 5. Prior art](../sources/espice/08-placement.md#5-prior-art); code `zig build calibrate`

### ES-G6 Placement by price on a datacenter card: TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](#core-cut-the-first-card-path-out-of-the-core-taken)).

**What it is.** Run calibration and the placement table on datacenter cards, and replace predictions by measurements.

**Reasoning.** Done in the core for three cards. All 25 bench cases stay on the host: 15 have too few instances a launch, 3 to 6 do not repay the driver start by 1.3x, 1 to 3 are capped by host work, 3 have no row because BSIM4 has no card entry.

**What it assumed.** Judged one circuit and one time step a launch, and on short runs. The driver start (168 to 351 ms) alone rules out any case under about half a second.

The verdict was forced by the bench, not by the card: no case has more than some tens of thousands of cheap elements a launch.

**Lesson.** A bench without a case that should win on a card cannot show whether the card path works. Add one before building CORE-45.

**Next.** Add a lane batch of 8,192 points on 26 BSIM4 devices, and a window case if WIN survives.

**Evidence.** [core gpu: 4. First card placement](../../../research/gpu/REPORT.md#4-first-card-placement)

### ES-JG Job-gain and lane rows in the calibration: OPEN

**2026-12-28.** Asked again as [run-card](05b-ensembles-and-mixed-signal.md#run-card-many-runs-of-one-circuit-as-more-lanes-of-the-cards-window-open): lanes of the window that is in the core and not a path of their own; circuits of 26 transistors need no card, for 16 cores do 10,000 of their runs in 0.3 s at rest and 13 s in time (measured on an op-amp).

**2026-12-22, campaign, both paths.** On the CPU: the rival of the measurement: 16 cores with the same kernels, in run B. On a card: open, run B: 8,192 lanes of 26 transistors; argued at 1.7x over 16 cores; kill under 1.3x.

**What it is.** Two rows the calibration lacks: the host's throughput on every core at once, and a card's time per Newton tick at 64 to 16,384 lanes.

**Reasoning.** Without them the planner cannot place any lane batch, which is the one use where cards won: ESpice's lanes gained 2.31x (A100) and 2.58x (H100) at 8,192 points, crossing at 1,560.

**What it assumed.** **Those gains are against 900 ns evaluations.** If 80% of the host's 1.87 ms a point is evaluation, 76 ns kernels bring it to about 0.50 ms, under the card's slope of 0.565 ms. The old card path would then never win (argued here). With threads per instance (ES-G8) and pooled set-up (R4-LANESET) the card's 6.6 s falls to about 2.4 s against the host's 4.1 s: 1.7x, argued only.

**Lesson.** The win table still quotes 2.3 to 2.6x. It is a ratio of two programs we are replacing.

**What a sweep would bring back (24 December 2026).** The code for lanes on a card left with CORE-CUT; `main` at 106e4978 holds it. It could not have given the gains above: it had no lane row, no kernel of a production model, and no body in the spine. Of what is out, a path for sweeps wants about 580 lines: the measured half of `laneVerdict` with `LaneRow` and `lanePrice` (some 60: a family's whole batch timed on both sides, so nothing is composed from parts); the entries `lu_replay` and `lu_replay_solve` (76: one thread a lane, bit for bit the host's on four cards, their bodies still the host's oracle); and the `.meas` passes that run on the card (439), so that a sweep that asks for measures brings no waveform back. `device_bytes_per_lane` comes back too, filled by `run/features.zig` this time, with the memory check that reads it. It does not want the rest: entries that walk a lane's transistors on one thread were 79% of ESpice's tick (ES-G8), and prices composed of parts, rent or buy and `launch.zig` have no part in it. New would be the evaluation: `src/device/vera/window.zig` gives each transistor of each step a thread, and a lane is the same axis as a step (argued, not tried).

**Next.** First card benchmark after CORE-45: 8,192 lanes, same deck, both sides on the new kernels. Kill line: under 1.3x.

**Evidence.** [r4 gpu2: 5. Transient lanes and the BSIM4 lane kernel](../sources/r4/gpu2/REPORT.md#5-transient-lanes-and-the-bsim4-lane-kernel), [espice 08: 3. The calibration run](../sources/espice/08-placement.md#3-the-calibration-run)

### CORE-CUT The first card path out of the core: TAKEN

**What it is.** Take out what only a card used and no simulation reached: 31 CUDA entries, their launch, calibration and oracle, the machine file's cards, every price and verdict on them, the plan's backend of a factor, and the `.meas` passes a card's lanes would run. Kept: the backend enum, the GPU vocabulary, a pin to a card with its refusal, one kernel's entry so that the build still makes an image.

**Reasoning.** The spine refused every plan that named a card, so the lines go whether the window of steps comes in or not: that path has kernels, a queue and an oracle of its own. The owner is asked with both numbers side by side.

**What it cost while it stood.** Each `circuit-core estimate` opened the driver for the card's name, 282 ms for an answer that takes 5. `--json` showed a card at 4.6 ms beside the CPU's 23.5 for `logic_100`, and nothing could run it. The price left the bytes over the bus out and never checked the card's memory, since only tests filled both: with a card marked as proven and no pin, a transient of 100,001 stages was placed on the card and refused, where the honest price keeps it on the host. The missing memory check could not be seen to matter: the rows end at a million instances, under 1 GB by count for the bench's ring.

**What it assumed.** That nobody runs the calibration for its own sake. The numbers of three cards stand in research/gpu.

**Next.** Settled, unless ES-JG is taken up.

**Evidence.** docs/DECISIONS.md G9; code before it: `main` at 106e4978.

### ES-RB Rent or buy for the card LU: TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](#core-cut-the-first-card-path-out-of-the-core-taken)).

**What it is.** The card's factor is rented or bought: a pivot sequence moves to the card once `age x (host - card)` exceeds the margin times the table build plus the driver start.

**Reasoning.** It costs at most about twice the best choice in hindsight and needs no guess of how long a sequence lives. On ESpice's numbers it buys after 114 refactors with its margin of 3.3, and 34 without. Operating points change pivots every three refactors, so they never buy.

**What it assumed.** The rule is sound under any prices. With 16-core tiles on the host, `host - card` is negative on today's card kernels, so it never buys at all.

**Next.** Exercise it once with a fixture where it buys.

**Evidence.** [espice 08: The cost model](../sources/espice/08-placement.md#the-cost-model), [espice 16: What the census sizes (rows 8 and 12)](../sources/espice/16-gpu-parity.md#what-the-census-sizes-rows-8-and-12); code `plan/place.zig` `buyAfter`

### ES-G3 Operating-point pivot epochs stay on the host: TAKEN (as ES-RB)

**2026-12-22, campaign, both paths.** Taken on both paths as it stands: operating points, pivots and all, are the host's, and the card's loop starts from the host's answer. Nothing is left to choose at run time, so the number 16 is not needed.

**What it is.** Keep operating-point factors on the host; move only a sequence that has survived 16 refactors.

**Reasoning.** 19 pivot sequences cost 9 s of table builds in a 33.6 s run. The number 16 was never measured, and rent-or-buy replaced it.

**Evidence.** [espice 05: G3 Operating-point pivot epochs stay on the host](../sources/espice/05-levers-gpu.md#g3-operating-point-pivot-epochs-stay-on-the-host), [espice 16: What the census sizes (rows 8 and 12)](../sources/espice/16-gpu-parity.md#what-the-census-sizes-rows-8-and-12)

### ES-HK Host LU kernel hash as a key of LU rows: OPEN

**2026-12-22, campaign, both paths.** Upkeep. It keeps a price measured with an old host factor from being used after the kernel changed. No plan sends a factor to a card, so these rows decide nothing today. An hour, when the next kernel lands that a stored row prices.

**What it is.** Key each host factor row by a hash of the host factor's source, so rows measured with an old kernel do not load.

**Reasoning.** Argued: a faster host factor with an old row keeps sending work to the card.

**What it assumed.** It is about to happen here. PLAN step 4 makes the host's factor several times faster, and step 1A its evaluation 12x.

**Next.** Add kernel hashes to the machine file before those steps land. An hour of work.

**Evidence.** [espice 08: 3. The calibration run](../sources/espice/08-placement.md#3-the-calibration-run)

### R3-H1 Host-ceiling gate: TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](#core-cut-the-first-card-path-out-of-the-core-taken)).

**What it is.** Before pricing any card: if the part that stays on the host already exceeds the CPU time over the margin, no card can win.

**Reasoning.** Decided 9 of ESpice's 20 recorded circuits, all correctly, with no card number. It fires on 1 to 3 bench cases here.

**What it assumed.** It assumes the host part is fixed. A resident loop removes it, so re-read its refusals after CORE-45.

**Evidence.** [r3 hardware: 5. Candidates](../sources/r3/hardware/REPORT.md#5-candidates), [core gpu: 4. First card placement](../../../research/gpu/REPORT.md#4-first-card-placement); code `plan/place.zig`

### R3-H4 Oracle bit per backend and card model: TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](#core-cut-the-first-card-path-out-of-the-core-taken)).

**What it is.** A backend may run answer kernels only after every exported kernel matched the host's scalar run bit for bit on that card model.

**Reasoning.** 31 entries pass on an L4, two A100 models and an H100. The coverage test fails if an entry has no test.

**What it assumed.** Proven for the release build. The debug build stops before its first test (CORE-DBG).

**Next.** Repeat for each new entry and card model.

**Evidence.** [core gpu: 2. The bitwise oracle on cards](../../../research/gpu/REPORT.md#2-the-bitwise-oracle-on-cards); code `tests/gpu_oracle.zig`

### R4-SPEED A card row per class of host: TAKEN

**What it is.** Price a card only against its own host, and use a machine file only on the machine it came from.

**Reasoning.** The L4 file on another host chose widths and threads for the wrong CPU: 2,086 ms against 1,048.

**Lesson.** ESpice's model quoted gains of an A100 attached to a laptop CPU nobody rents.

**Next.** Refuse a file whose CPU name differs. The core does not check it.

**Evidence.** [core gpu: 4. First card placement](../../../research/gpu/REPORT.md#4-first-card-placement), [r3 hardware: 2. ESpice's model](../sources/r3/hardware/REPORT.md#2-espices-model)

### R4-UUID Card identity from the driver API: TAKEN

**What it is.** Read the card's name, memory and driver through the driver's API instead of `/proc` and `/sys`.

**Reasoning.** Containers hide both paths; ESpice's calibration failed there until given a fake tree.

**Evidence.** [r4 gpu2: 1. The build](../sources/r4/gpu2/REPORT.md#1-the-build); code `exec.describe`

### CORE-FROWS Factor rows at more sizes: DISCARDED (with CORE-LEVEL)

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: rows of a card's factor; the host's own rows are measured. On a card: closed: rows for a factor that no plan puts on a card any more (CORE-LEVEL).

**What it is.** Measure card and host factor rows at more sizes and thicknesses.

**Reasoning.** Four grid sizes, 999 to 1,249,809 pairs, and no extrapolation: 48 of 75 factor decisions had no row at all, so they fell to the host unpriced.

**Lesson.** "The planner kept it on the host" reads like a verdict; here it means "not measured".

**Next.** Pointless until CORE-LEVEL exists. Then six rows from thin to thick.

**Evidence.** [core gpu: 4. First card placement](../../../research/gpu/REPORT.md#4-first-card-placement), [core gpu: 7. What remains](../../../research/gpu/REPORT.md#7-what-remains)

### CORE-CACHE A cache-rate kernel that loops inside L2: OPEN

**2026-12-22, campaign, both paths.** On the CPU: no cost: a processor has its own cache rows in the calibration. On a card: open, run C: 26% of the bytes of a round are scattered reads, between 3.9 and 6.3 ms of the loop on an H100, and no row says which (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Measure a card's cache rate with one kernel that loops inside L2.

**Reasoning.** Today's row times 200 short launches and reads 1.59 TB/s on an A100, which is the launch rate. Round 4 looped inside a kernel and read 4.1 to 4.6.

**What it assumed.** No rule reads the row today.

**Next.** Fix it when a kernel is priced from cache.

**Evidence.** [core gpu: 3. Calibration rows against round 4's](../../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s)

### CORE-PIN Copies from pinned memory: TAKEN (in loop.cu)

**2026-12-22, campaign, both paths.** Taken, for what it is worth: loop.cu already keeps every word it exchanges in pinned memory. What is left to the bus is the finished waveform, 101 steps of 5,232 nodes, 388 us pageable against 77 pinned on an H100, 1.4% of the loop, and 1.5% on an A100 (priced at the measured rates). With evaluation resident the bus is no obstacle. Run A times the way home; the slow pinned copies of 64 KiB to 1 MiB seen on two containers belong there too. A CPU has no bus to cross. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Stage uploads and downloads in pinned memory.

**Reasoning.** Pinned copies run at 26, 55 and 13 GB/s on an A100, H100 and L4; the core's pageable copies at 6.7, 10.9 and 4.5, which is 3 to 5x slower.

**What it assumed.** With the bus as the first obstacle (CORE-45), a pageable path loses even where a pinned one ties.

**Next.** Pin the staging columns in the same change as CORE-45. Time 1 MB and 64 MB both ways.

**Evidence.** [core gpu: 3. Calibration rows against round 4's](../../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s), [r4 gpu: T4. Host-device copies, blocking `cudaMemcpy` (G](../sources/r4/gpu/REPORT.md#t4-host-device-copies-blocking-cudamemcpy-gbs-latency-in-us-for-the-small-sizes)

**Added 2026-12-22 (check).** Pinned is not faster at every size. On the A100 and L4 containers a **blocking pinned copy of 64 KiB took 1,060 us and of 1 MiB up to 1,097 us**, against 24 to 31 us and 102 to 181 us pageable; the H100 took 10 and 29 us, and the evaluation round trip did not show it ([T4](../sources/r4/gpu/tables.md#t4-host-device-copies-blocking-cudamemcpy-gbs-latency-in-us-for-the-small-sizes), [limits](../sources/r4/gpu/REPORT.md#1-what-ran)). The cause is unknown. The voltages of 8,000 to 130,000 unknowns fall in that range, so time these two sizes before choosing, and prefer an asynchronous copy.

### CORE-DBG Debug oracle on a card: OPEN

**2026-12-22, campaign, both paths.** On the CPU: no cost: a test. On a card: open, run F: a card on a plain machine without a sandbox; changes no cost.

**What it is.** Run the safety-checked oracle on a card.

**Reasoning.** It stops with an integer overflow inside the test runner, before any of our tests, on every sandbox tried. A guess blames the runner's CPU count; unconfirmed.

**Next.** Once on a plain machine, such as the owner's laptop.

**Evidence.** [core gpu: 7. What remains](../../../research/gpu/REPORT.md#7-what-remains), [decisions: GPU: the bitwise oracle on cards, the calibratio](../../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6)

### R4-SASS Ship machine code, never PTX: TAKEN (needed, by measurement)

**2026-12-22, campaign, both paths.** Taken by measurement: no run at the goal's speed can pay the driver's compile. It is built with the first production model on a card (CORE-46); `ptxas` comes with the `nvidia-cuda-nvcc` wheel.

**Campaign, 2026-12-22 (batch `card`): needed, by measurement.** From PTX the driver spent 588 ms (H100) and 503 ms (A100) on the straight-line BSIM4 alone, more than a whole 10,000-transistor run is allowed (315 ms). [run 1](../../../research/campaign/card/kernel/run1.txt)

**What it is.** Embed machine code per card architecture next to the PTX.

**Reasoning.** First load of BSIM4 takes 14.5 s and PSP103 49.5 s when the driver compiles PTX; 0 to 9 ms with machine code. The core's build sets `.sass = false` and ships PTX for `sm_75`.

**What it assumed.** Harmless today because the hand-written kernels compile in about a second.

**Next.** Needed the day CORE-46 lands. `ptxas` comes from the PyPI wheel `nvidia-cuda-nvcc-cu12`, with no card and no SDK.

**Evidence.** [r4 gpu2: 3. Calibration rows (`espice calibrate --compile](../sources/r4/gpu2/REPORT.md#3-calibration-rows-espice-calibrate---compile-all), [core gpu: 5. GPU model images (item 5)](../../../research/gpu/REPORT.md#5-gpu-model-images-item-5), [r4 hardware2: 2. Studying GPU behaviour without a card](../sources/r4/hardware2/REPORT.md#2-studying-gpu-behaviour-without-a-card)

### ES-BG Compile a cold kernel image in the background: DISCARDED

**Campaign, 2026-12-22 (batch `card`): closed.** With machine code in the file (R4-SASS) there is nothing left to hide: 0 to 9 ms to load it (measured, round 4) against 503 to 588 ms from PTX. **Reopen** if machine code cannot be shipped for a card.

**What it is.** Compile a cold image in the background and use the host until it is ready.

**Reasoning.** One phrase in ESpice's inventory. R4-SASS removes the need except for models a user compiles at run time.

**Evidence.** [espice 16: 1. Refusals, most valuable first](../sources/espice/16-gpu-parity.md#1-refusals-most-valuable-first)

### ES-PRE Driver start on a thread beside the operating point: TAKEN (not timed)

**2026-12-22, campaign, both paths.** Taken by arithmetic, to be confirmed in run A or C. The start is 260 ms on an H100 and 152 on an A100 (measured), 12 and 5 times the priced loop of `logic_10k`, and nothing in it needs the netlist. Started at the first instruction it hides behind whatever the host does before the loop. It costs one thread and, when the run then stays on the CPU, a start nobody used. A CPU has nothing to start. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Start the driver on a helper thread beside the operating point, only if the priced saving of the planned queries exceeds the start.

**Reasoning.** The start costs 152 to 370 ms and rules out short runs. Started early it is hidden behind work the host does anyway.

**What it assumed.** In the core the start is charged against the first query. Several bench refusals ("does not repay its fixed costs") rest on it.

**Next.** With CORE-45. Kill line: under 100 ms saved on a one-second run.

**Evidence.** [espice 08: 6. Steps](../sources/espice/08-placement.md#6-steps), [core gpu: 4. First card placement](../../../research/gpu/REPORT.md#4-first-card-placement)

### R4-LANESET Lane set-up on the pool: TAKEN (a small item of the lane batches)

**2026-12-22, campaign, both paths.** The host's half is measured: the bench's ensemble at 8,192 lanes of 27 unknowns, 59 ms on 4 cores, of which 5.2 ms (3.6 to 7.1) gather queries into lanes on one thread. ESpice's 2 seconds do not exist here. Dealing the gather out over the pool saves at most 6.5% of such a run, so it is small and belongs to the ensemble's step of the plan. [bench](../../../research/campaign/last/logs/lanes.txt).

**What it is.** Build and set up the lanes of a sweep on all cores.

**Reasoning.** At 8,192 lanes ESpice spent 1.16 to 1.26 s making lanes and 0.84 to 0.88 s setting them up, on one thread, out of 6.6 s. It caps any card gain near 3.5x.

**What it assumed.** Against the new host evaluation this share decides the comparison (ES-JG).

**Next.** Time the core's lane gather at 8,192 lanes. Kill line: under 2% of the run.

**Evidence.** [r4 gpu2: 5. Transient lanes and the BSIM4 lane kernel](../sources/r4/gpu2/REPORT.md#5-transient-lanes-and-the-bsim4-lane-kernel)

### ES-G1 Lane groups: host work on the pool, then a batched dense LU: OPEN

**2026-12-22, campaign, both paths.** On the CPU: stages 1 and 2 are the core's normal way; the dense factor on the host is what a card must beat five times over. On a card: open, run C: 6,500 unknowns are 1.8e11 operations, 3.2 ms at an H100's measured rate for products; no row says what a dense factor reaches.

**What it is.** Lane groups whose work is on the host: fan it over the pool, refuse the group if the host binds, and as a last stage factor the dense harmonic-balance matrices as one card batch.

**Reasoning.** 2,048 harmonic-balance points took 23.3 s on the card path with the card idle, against 6.3 s on the CPU. Stages 1 and 2 are normal in the core. Stage 3 was only priced: 94% of 88 CPU-seconds is a dense factor, the best-shaped card work in the whole study.

**What it assumed.** The estimate needs the flops, which were never counted.

**Next.** Count `2/3 m^3` for the core's harmonic-balance cases at 32 harmonics. Build only if the card's time is under a fifth of the CPU's. Host dense kernels just gained 2.1x (PLAN step 4).

**Evidence.** [espice 05: G1 Lane groups: host work on the pool, then a ba](../sources/espice/05-levers-gpu.md#g1-lane-groups-host-work-on-the-pool-then-a-batched-dense-lu), [espice 05: Where the GPU wall goes](../sources/espice/05-levers-gpu.md#where-the-gpu-wall-goes)

### ES-HIST Waveform-history lines stay on the host: DISCARDED

**What it is.** Evaluate delay lines and other devices with waveform history on the card.

**Reasoning.** One line lost 88 to 186x on the device. A batch of 1,000 lines won 1.9x in one session and lost in a later one, under another compiler version.

**What it assumed.** The two batch runs contradict each other and were taken on loaded machines.

**Next.** Not one of our cases. Re-time a 1,000-line batch if it becomes one.

**Evidence.** [espice 08: The cost model](../sources/espice/08-placement.md#the-cost-model), [espice 08: 4. Gaps](../sources/espice/08-placement.md#4-gaps)

### ES-2C One LU split over two cards: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: two cards. Its relative over two sockets is R4-K3.

**Settled 2026-12-22 (check): `closed: measured`.** Lanes disagreed (solve: closed: argued). Same idea, same evidence; the status above is the one the code and the sources support.

**What it is.** Split one factor over two cards.

**Reasoning.** Closed by ESpice's census. Published: on 128 A100s one library beats another by 2.5x; neither shows good scaling of one factor.

**What it assumed.** Holds. Our factors take milliseconds and a hand-off costs microseconds each.

**Next.** None. Split by lanes instead (R3-H3).

**Evidence.** [brief: 2.2 ESpice (https://github.com/Scouren/ESpice)](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice), [r3 hardware: 4.3 Several GPUs for ensembles](../sources/r3/hardware/REPORT.md#43-several-gpus-for-ensembles)

### R3-H3 Lane ranges across cards: OPEN

**2026-12-22, campaign, both paths.** On the CPU: built: a range of lanes for each core. On a card: open, run B with a second card, for ensembles only: 1.2 to 1.3x (model); one run waits 198 times and cannot use it.

**What it is.** Give each card a contiguous range of lanes and copy shared factors to every card.

**Reasoning.** Lanes are independent, so bytes should not change. The gain is capped by host work: a second A100 was modelled at 1.2 to 1.3x with 26% of the wall on the host.

**What it assumed.** Two cards were never rented.

**Next.** After R4-LANESET. Kill line: bytes differ, or under 1.1x.

**Evidence.** [r3 hardware: 4.3 Several GPUs for ensembles](../sources/r3/hardware/REPORT.md#43-several-gpus-for-ensembles)

### ES-FAKE Fake cards for multi-card tests: OPEN

**2026-12-22, campaign, both paths.** Upkeep: a way to test R3-H3's code with one card. Stands or falls with R3-H3.

**What it is.** Let one card pose as several, to test multi-card code.

**Reasoning.** Exists in a later Gompute as an environment variable. Useful only with R3-H3.

**Evidence.** [espice 19: The variables](../sources/espice/19-environment.md#the-variables)

### R3-HIP AMD Instinct through HIP: OPEN

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: a card's back end. On a card: open, run H: nobody rents us an AMD card; the images are built and none has ever run.

**What it is.** Run the same kernels on AMD Instinct cards through HIP.

**Reasoning.** The build emits the images and nothing has ever executed one. On paper an MI300X suits us: FP64 at half of FP32 and 5.3 TB/s. Its L2 is 4 MB a chiplet and a wave is probably 64 threads, so lane prices change.

**What it assumed.** Bit equality is proven only on NVIDIA; another compiler may fuse or reorder.

**Next.** One oracle run on a rented MI300X. The rule stays: build it, never place on it automatically; since 31 December 2026 the code holds it (`advise.untried`, [CH1](../../DECISIONS.md)), where a calibrated card of AMD's could be picked before.

**Evidence.** [r3 hardware: 4.2 AMD GPUs through HIP](../sources/r3/hardware/REPORT.md#42-amd-gpus-through-hip)

### R3-APPLE Apple and Intel GPUs: DISCARDED

**What it is.** Apple and Intel client GPUs.

**Reasoning.** Neither has 64-bit floats, by an Intel support article and Apple forum replies, and Gompute has no runtime for them. Answers must be f64.

**What it assumed.** Holds until a card gains f64, or an f32 estimator level (B4-f32) becomes worth a backend.

**Evidence.** [r3 hardware: 4.4 Apple and Intel GPUs: out](../sources/r3/hardware/REPORT.md#44-apple-and-intel-gpus-out)

### R4-RTX A consumer card in the machine files: OPEN

**2026-12-22, campaign, both paths.** On the CPU: no cost: a row of a machine file. On a card: open, run E or F: two commands on the owner's laptop, `zig build oracle` and `zig build calibrate`; no rent.

**What it is.** Measure a consumer card with the core's own oracle and calibration.

**Reasoning.** The L4 stood in: FP64 at 1:49 of FP32 and 0.24 TB/s. ESpice's 4060 numbers are older kernels.

**What it assumed.** On an FP64-poor card one evaluation costs at least 13 ns of pipe time (about 2,600 slots at 0.2e12 a second, argued here), against 6 ns on 16 host cores. Such a card cannot win evaluation in f64 any more, at any batch.

**Next.** `zig build oracle` and `zig build calibrate` on the owner's laptop: two minutes, no rent.

**Evidence.** [r4 audit: Still unknown](../sources/lead/round4-AUDIT.md#still-unknown), [r4 gpu: T2. Multiply-add rate (2 flops per FMA, 8 chains](../sources/r4/gpu/REPORT.md#t2-multiply-add-rate-2-flops-per-fma-8-chains-per-thread-1048576-threads)

### ES-PAR Nothing is CPU only: TAKEN (as a rule; no list exists)

**2026-12-22, campaign, both paths.** A rule and not a cost. The list it asks for, as it stands today: written for a card and checked on a processor are BSIM4, limiting, gather, sums, the window's solve for blocks of at most two unknowns, the step control and the publishing. Missing are resistors and capacitors in that loop, larger blocks and supply meshes, inductors, floating sources, every model but BSIM4, operating points, sweeps, small-signal and periodic analyses.

**What it is.** Nothing is CPU-only: a feature lands with its card form and a host test of that form, or with a written blocker.

**Reasoning.** ESpice kept 18 refusals in a table with sizes. The brief adopts the rule by default (decision 6.11).

**What it assumed.** The core keeps no such list, which is part of how the card path fell out of the plan.

**Next.** Write the core's list in `tests/known_gaps.zig` style: one row a kernel without a card entry.

**Evidence.** [espice 16: 1. Refusals, most valuable first](../sources/espice/16-gpu-parity.md#1-refusals-most-valuable-first), [brief: 6. Open decisions (take the default, log it)](../sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it)

### R4-K4 Kernel census at build time: OPEN

**2026-12-22, campaign, both paths.** Has a first use: run 1 read the counts for BSIM4 on two cards from the driver, 255 registers and 504 to 528 bytes spilled a thread. The kernel spills, which is what this check was to catch. A check in the build that reads the same two numbers from `ptxas` would need no card. Nothing for the CPU path, where kernel size is seen in time.

**What it is.** At build time, assemble each kernel with `ptxas` and count its instructions, FP64 slots, bytes and registers. Fail the build when a kernel grows.

**Reasoning.** Worked without a card for five kernels, in seconds, with bit-exact outputs from a 190-line interpreter. Its 1.1 ns for a BSIM4-sized body met 1.72 ns on a card.

**What it assumed.** It predicts arithmetic and register use, not caches.

**Next.** Add the count for R5-K1's kernels: a kernel near 255 registers a thread will spill, which is what slowed ESpice's.

**Evidence.** [r4 hardware2: 2. Studying GPU behaviour without a card](../sources/r4/hardware2/REPORT.md#2-studying-gpu-behaviour-without-a-card), [r4 hardware2: 5. Candidates](../sources/r4/hardware2/REPORT.md#5-candidates), [r4 audit: 5. Consistency](../sources/lead/round4-AUDIT.md#5-consistency)

### R4-DIV Price a divide as 8 multiplies on FP64-poor cards: TAKEN

**What it is.** Count an f64 divide or square root as 8 slots of the FP64 pipe, a reciprocal as 5.

**Reasoning.** Found by assembling kernels with N copies of one operation for three architectures: 22 to 23 instructions a divide, 8 on the pipe.

**What it assumed.** It binds only where FP64 binds: FP64-poor cards, and saturated evaluation on datacenter cards.

**Next.** Sharing one reciprocal a divisor (R5-K1) takes 143 divides to 66 and is worth more on a card than on the host.

**Evidence.** [r4 hardware2: 0. Bottom line](../sources/r4/hardware2/REPORT.md#0-bottom-line), [r4 for-gpu: 3. Static facts you can rely on (measured here w](../sources/r4/hardware2/FOR_GPU.md#3-static-facts-you-can-rely-on-measured-here-with-ptxas-sm_80--sm_89--sm_90)

### R4-K2 Bandwidth cap on threads: OPEN

**2026-12-22, campaign, both paths.** Waits for run 2 of PRIORITY.md, which times the held solve on 1 to 32 real cores. The bound so far is 1.1x at 32 cores and nothing at 16.

**What it is.** Give a streaming kernel only as many threads as the memory can feed: rate / demand.

**Reasoning.** Two threads gained 1.07 to 1.31x beyond L2 against 1.6 to 2.0x inside it. Projected, cheap bodies stop scaling at 17 to 34 cores a socket.

**What it assumed.** Measured on 2 virtual cores of a loaded machine.

**Next.** `device` owns it: the same body at 1 to 32 real cores.

**Evidence.** [r4 hardware2: 3.2 Memory bandwidth](../sources/r4/hardware2/REPORT.md#32-memory-bandwidth), [r4 hardware2: 3.3 Measured here](../sources/r4/hardware2/REPORT.md#33-measured-here)

### R4-K3 A factor copy per NUMA node: OPEN

**2026-12-22, campaign, both paths.** On the CPU: open with r4-numa: up to 2x in the memory regime on two sockets (argued); kill under 10%. On a card: cannot exist on a card; the copy of a shared factor on each of two cards is part of R3-H3.

**What it is.** Copy a shared read-only factor to every memory node and let each thread touch its own lanes first.

**Reasoning.** Argued at up to 2x on two sockets; no two-socket host was measured.

**Next.** Only if a two-socket host becomes a target. Kill line: under 10%.

**Evidence.** [r4 hardware2: 5. Candidates](../sources/r4/hardware2/REPORT.md#5-candidates)
