# Common brief for the round-5 builders

Read in this order: `/home/claude/work/build/SHARED.md` (standards, worktrees; binding), `/home/claude/work/out/PLAN.md` (**the plan: build your items exactly as listed there, nothing else**), your own brief, then the round-5 reports your items cite, `/home/claude/work/r5/check/REPORT.md` first (its corrections win over the researcher's report), and the two audits `/home/claude/work/r5/audit-{linear,loops}/REPORT.md` for the functions you touch.

- **Not in the plan? Do not build it.** Tell the lead what you want to add and why, and carry on with the rest.
- **Binding rules** are in the plan: O-TI, O-BA, O-NV, the device interface, bytes, the five properties. Record O-BA and O-NV where your code could break them.
- **Your work must pass the five properties** the first time: no unpredictable data-dependent branch in an inner loop; arrays per field, layout before prefetch; full-width packed inner loops (Zig 0.17.1 leaves a plain `for` over f64 scalar: use the lane family); a grain that pays for its barrier; no allocation in a hot path, one arena a lifetime, 64-byte alignment. Verify in the disassembly, not by reading the source. `research/hotpath/` holds the gates and drivers.
- **Each item:** test red, build, test green, measure before and after (`research/vs-ngspice/compare.py`, 7 interleaved runs, one and two workers), decide against its kill line, record in `docs/DECISIONS.md` and `docs/BENCH.md`. An item that misses its line is taken out and recorded, not kept.
- **Real cores:** none here (2 vCPUs, one core). Never quote a 2-worker time as a parallel result. The lead runs the 16 and 32-core comparison after each landing.
- **The machine:** about 13 GB of disk, 8 GB of memory. Every compile and every timed run goes through `flock /home/claude/work/build/heavy.lock <command>`, builds with `-j1`. Keep one `.zig-cache` per worktree, delete scratch, do not make extra worktrees.
- Commit often with short factual messages on your own branch, so nothing is lost if the session stops. Never push. Do not spawn agents. No Modal, no GPU.
- Start from branch `audit` (it is becoming `main`: the finished parity, factor and ordering work merged). Before handing back, merge `main`, and all gates must be green: `build`, `build test` (also `-Dprobe=true` and `-Doptimize=ReleaseFast`), `build test-slow`, `build bench -Dprobe`, `build test-release -Drelease`, the style check.
- Hand back at most 300 words: per item built, killed or left, with its number; what you distrust; the commands that pass.
