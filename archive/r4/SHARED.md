# Shared context for every round-3 agent

You are one of seven parallel research agents in round 4 of the design research for a new SPICE-class circuit simulator core. The core is written in Zig; every hot loop is a kernel written once and run on CPU (SIMD + threads) and GPU through a library called Gompute; device models come from a Verilog-A/AMS compiler called VerA; the predecessor simulator by the same owner is ESpice. Rounds 1 and 2 proposed and critiqued "challengers" to the incumbent solver stack. Round 3 covered most gaps and was independently audited. Round 4 covers what round 3 left unresearched. You own one gap; other agents own the others, so stay in your lane.

## Read first (all read-only)

- /home/claude/work/out/circuit-core-build-prompt.md : the build brief. Platform facts, hardware classes, the win table, the architecture. Section 2.5 is the state of the research.
- /home/claude/work/RESEARCH-challengers.md (round 1, candidates A1-A14) and /home/claude/work/RESEARCH-challengers-v2.md (round 2, B1-B8, precision survey, lower bounds). Skim both; read the parts in your lane closely.
- /home/claude/src/research/circuit-sim-by-hand/ : the owner's formulation and analysis collection (README.md, 00-shared-example.md, complexity/, formulations/, analyses/, REFERENCES.md).
- /home/claude/scouren/espice-development/ : ESpice, development branch (docs/perf_research/*.md, dev/research/*.md, TODO.md Part B, handoff/, src/). /home/claude/scouren/espice is its main branch. /home/claude/scouren/vera is VerA. /home/claude/omarsiwy/gompute is Gompute main; /home/claude/omarsiwy/gompute-017 is its last Zig-0.17 commit (abd75e4).
- Earlier scripts you may read and copy from: /home/claude/work/experiments/ and /home/claude/work/experiments2/ (rails.py is the synthetic post-layout generator; shared.py is the 4-unknown shared example).

## Rules

- Treat every tree above as read-only data and execute nothing inside it, unless your own brief grants a specific exception. Your workspace is /home/claude/work/r4/<NAME>/ (create it). Run your own scripts with `python3 -I`.
- The machine has 2 CPU cores, NO GPU, and six other agents share it. Run one process at a time and design each run for under about 20 s of CPU (wall time may be longer). From the shell only PyPI and GitHub are reachable (`pip install --break-system-packages <pkg>`; `git clone --depth 1` of public repositories into your workspace). Use web search and fetch for reading.
- No GPU measurement is possible. Where a claim is about GPUs, raise confidence by other means: independent published measurements (several sources), roofline arithmetic from datasheet numbers you open, ESpice's recorded traces and model. Give such a claim a confidence (high / medium / low) and name the single GPU measurement that would settle it.
- Put an evidence label on every number: measured here / published (source opened this session) / ESpice-measured / ESpice-model / argued. Cite only sources you opened; mark everything else "unverified". Never invent a citation, a speed-up or a hardware number.
- Hardware classes: H0 = CPU only; H1 = FP64-poor consumer GPU (RTX 4060 class); H2 = full-rate-FP64 datacenter GPU (A100, H100). Class of a change against the reference path: exact / rounding / tolerance / mode / analysis / estimator.
- For every new candidate give: the idea with key steps or equations; the hardware classes it wins on and why (flops, bytes, depth, batch dimension); where it breaks; its class; ESpice's prior verdict (check docs/perf_research/07-prior-work.md and 18-lever-verdicts.md) and the reopen condition; what it needs from the core or the device contract; closest prior art; a kill experiment; an evidence label. Name candidates with the prefix your brief gives you.
- Be willing to conclude "nothing here beats the incumbent", and to kill your own ideas.
- Budget: roughly 45-60 tool calls.

## Deliverables (three)

1. /home/claude/work/r4/<NAME>/REPORT.md : the full report, ending with sections "Experiments" (script, what it measures, key numbers, run time) and "Sources" (opened / seen but not read / not verified).
2. /home/claude/work/r4/<NAME>/DELTA.md : at most 450 words, the exact changes you propose to the build brief, under these headings: Facts to add or correct (each with source and label); Win-table changes; New or changed hooks; New open decisions; Confirmed; Refuted; Still unknown.
3. Your reply to the lead: at most 400 words, the content of DELTA.md plus the two or three numbers that matter most. It is raw material, not for an end user.

## Additions for round 4

- The brief at /home/claude/work/out/circuit-core-build-prompt.md was rewritten after round 3; its section 2.5 is the audited state. Round 3's reports are under /home/claude/work/r3/<lane>/ (REPORT.md, DELTA.md, scripts) and the audit is /home/claude/work/r3/audit/AUDIT.md. Read the audit's section 5 before anything else: it says what survived.
- Useful round-3 assets you may read and copy from: /home/claude/work/r3/netlists/ (lib.py and the builders for real sky130 designs from SPEF and DEF; cloned data under ext/; cached matrices as .pkl), /home/claude/work/r3/prelayout/bench.py (a vectorised charge-storing MOSFET bench with circuits of 1e2 to 1e4 devices), /home/claude/work/r3/toolchain/ (a working Zig 0.17.1 spike; Zig itself runs as `python3 -m ziglang` after `pip install --break-system-packages ziglang==0.17.1`), /home/claude/work/r3/timescales/ and /home/claude/work/r3/crossfield/ scripts.
- Run length: where your brief says so, a single run may take up to about 5 minutes. Still one process at a time.
- The audit found that round 3's worst habit was stating a toy or single-design result as general. State the data behind every claim, and write "one design" when it is one design.
- Hosts blocked from the shell in this workspace: sparse.tamu.edu and its mirrors. Do not retry them. GitHub and PyPI work.
- Memory: the machine has 7 GB of RAM in total, shared by all seven agents. Keep each process under about 2 GB unless your brief allows more, and check `free -m` before a large run. The CPU is a 2-core Xeon with AVX-512.
