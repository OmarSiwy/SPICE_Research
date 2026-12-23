# Task brief: `multicore` (measure on real cores against stock ngspice: W14, and the pool's numbers for W1)

Read /home/claude/work/build/SHARED.md first (rules on standards, untrusted data, the machine). Then /home/claude/work/build/FIDELITY.md (section 2's estimates are what you test; W1 and W14), `research/vs-ngspice/` in the repository (its REPORT.md, `compare.py`, `driver.zig`, `build.sh`, the decks), and `research/gpu/` (REPORT.md, SPEND.md and `modal/`: how the GPU builder moved the repository to Modal as a checksummed archive in inline chunks, built there on 16 cores, and kept a spend ledger; reuse that method; the shell here cannot reach Modal, so everything goes through the Modal tools).

## The owner's decisions (binding)

- **The comparator is stock ngspice 45.2 with OpenMP on** (its configure default; the comparison so far used a build with `--disable-openmp`), at the same core count as the core, with single-threaded ngspice reported beside it. Build stock ngspice from the same 45.2 source (/home/claude/work/r4/oracle/ngspice-src, with KLU, OpenMP on, no X, no XSPICE, no CIDER, as close to the round-4 configure line otherwise); confirm `USE_OMP` in the build.
- **Modal CPU containers may be used, capped:** one container at a time; at most 32 physical cores; every container's `timeout` at most 2,400 s; at most 3 hours of container wall time for this whole task; ephemeral apps only, nothing deployed, no retries, `restrict_modal_access=True`; no GPU. Prefer a host with AVX-512 (record `lscpu` and the flags of every container; if the host lacks AVX-512, say so, measure anyway and record what was used). Keep a spend ledger as `research/multicore/SPEND.md` in the gpu builder's format. Do not touch the volume `r4gpu-data`; make your own.

## The work

1. On one Modal CPU container: build the core at `main` (state the commit) with `-Drelease` and ReleaseFast for the host's CPU, ngspice OpenMP and ngspice single-threaded, and run every case of the comparison at core workers 1, 2, 4, 8 and 16 (and 32 if you have them), ngspice OpenMP with `OMP_NUM_THREADS` at the same counts, and single-threaded ngspice; 5 interleaved runs per point, median and spread; pin with `taskset` to physical cores. Check the core's answers still match ngspice's as the comparison did.
2. The pool's real numbers on separate cores: fork-and-join latency, wake latency, and evaluation scaling per worker count (the bench's `calibrate` or the probe gives these); write a calibrated machine file for that host (`zig build calibrate`) and keep it under `research/multicore/`.
3. Compare every number with FIDELITY.md's 16-core estimate, case by case, and say which estimates held.

Write `research/multicore/REPORT.md` (tables: case by core count, ratio against ngspice OpenMP and against single-threaded ngspice, scaling per worker count, the pool's latencies, the estimate against the measurement) and keep every script under `research/multicore/` so any later builder can rerun the whole measurement on a newer commit with one command. Commit on a worktree branch: `git -C /home/claude/work/circuit-core worktree add ../cc-multicore -b multicore main`; change no code outside `research/multicore/`.

Hand back at most 300 words: the host (CPU, cores, AVX-512 or not), stock ngspice's OpenMP scaling, the core's ratio against ngspice OpenMP and single-threaded on every case at the best core count, the pool's measured latencies, which estimates held, and the spend.
