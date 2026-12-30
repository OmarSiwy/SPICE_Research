# The lines, each written before its code runs and never edited

Bytes are lines filled from memory, by the processor's counters over the whole process (`perf stat -e r0843:u,r085a:u,rff72:u`, times 64), `layout_rw` on eight workers, main c08d824b against the branch. The counters do not mind other work on the machine.
Instructions are one worker's. "The others": `digital_pll`, `digital_pll_use`, `caravel_clocking`, `logic_10k`, `sram_10k`, `tran_chain_10k`, `ring_1k`, `logic_100`.

## at-once: a transistor that wakes is evaluated in the block that tested it, 30 December 2026, 16:15, before its code

**What it is.** Replay goes over the transistors twice: every block is gathered, tested and carried along; the awake are collected, dealt out evenly, and read again. Of the 616 bytes that the second pass brings for a transistor 320 were in the cache a moment before.
Now a block's awake transistors are evaluated behind its test, as far as they fill whole vectors; what is left over is collected and dealt out as before. The blocks are cut into shares by the work that each had in the last system.
Only for a circuit whose planes do not fit the caches: any other keeps the two passes and its instructions.

**The bound, counted.** 320 bytes for the 44% of transistors that lie in a line with an awake one, 23 MB a system, 75 GB of the run.

**The line.**
1. Bytes from memory at eight workers: at least 40 GB fewer.
2. The same bytes of every answer as main's, at 1, 4, 8 and 16 workers.
3. One worker's instructions at most 1.005 of main's on `layout_rw` and on each of the others.
4. At most 80 lines net in `src/`, tests not counted.
