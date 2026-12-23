# Task brief: the `slice` builder

Read /home/claude/work/build/SHARED.md first and follow it exactly; read the build brief it names in full, then every file under `docs/` in the repository (ARCHITECTURE.md, OUTPUT.md, DEVICE_INTERFACE.md, DECISIONS.md, REQUESTS.md): the foundation, output, devices and plan builders wrote them and their code is in the tree. You implement build-order steps 4 and 5: the technique, the solver contracts with the minimum behind them, and one real vertical slice, the DC operating point of the shared example, running through scheduler, planner, analysis, technique, solver and kernels and written through the output layer.

You own: `src/technique/`, `src/solver/` (`linear/`, `nonlinear/`, and the contract files of `integrate/` and `steady/` only as far as the slice needs: nothing), `src/analysis/op.zig` (and removing the foundation's placeholder analysis and technique if they exist), the spine that runs a query (`src/run.zig` or the place ARCHITECTURE.md names), and their tests. You may make the smallest edits needed in other builders' files to connect the spine (say exactly which in your hand-back); answer the open entries of `docs/REQUESTS.md` that concern you.

Deliver, in this order:

1. **Technique: charge/flux MNA** (`src/technique/charge_flux_mna.zig`, brief 4.5 and the collection's `formulations/03`): its `provides` set, its unknowns, the map from device rows to its unknowns, the sparsity pattern and slot map built once per topology, and assembly through the devices builder's staging and fixed-order reduce. Linear elements are stamped once per step size into their own value plane; device stamps go to the other. Its declarations must reproduce the row of the collection's README matrix for charge/flux MNA (test it against the matrix as data).
2. **Linear purpose** (`src/solver/linear/`, brief 4.6): the small operator contract (apply `A`, apply `M⁻¹`, report a condition and growth estimate), symbolic work kept apart from numeric work, and one implementation behind it: a minimal dense LU with partial pivoting, bodies generic over the lane family where a lane axis exists, so that N lanes of the same pattern factor and solve in one call with the batched layout. Declare its requirement codes and lever class. No sparse LU yet: leave its file as a registered name with a known-gap test that cites the ESpice file to port (`sparse_lu.zig`, `lu_replay.zig`).
3. **Nonlinear purpose** (`src/solver/nonlinear/`): Newton with junction limiting through the device contract's limit hook and ngspice-style acceptance (the tolerances of `src/core/` accuracy, nothing of our own), bounded iterations, per-lane convergence masks so converged lanes stop changing, and a step-scale hook left as a plain parameter. The source to port is ESpice `main:src/solver/converger.zig`.
4. **Analysis: the operating point** (`src/analysis/op.zig`) meeting the analysis contract of the registry: `name`, `Params`, the result schema (the output layer's types), `requires`, `depends`, `default_technique`, the work estimate, whether it forms lane batches, `run`.
5. **The spine**: one function that takes a circuit and a query table and runs it: features, `place()`, the schedule, then per batch: evaluate, assemble, factor, solve, converge, and at the end the result table handed to the output layer. Ifs up, fors down; each stage opens exactly one region of `src/probe/` per batch. The caller owns memory.

Tests, each naming its oracle:
- The operating point of the shared example and of its variants against `00-shared-example.md` section 4, through fixtures generated from the collection's scripts (extend the devices builder's generator; never retype).
- G and C at the operating point against section 4.
- An independent KCL residual at the solution, computed without the assembly path.
- The scaled residual of every linear solve recomputed from `A`.
- Metamorphic: renaming nodes, reordering elements and scaling by k leave the answer unchanged within the solve tolerance (state the bound).
- N lanes of the operating point (a parameter sweep) each bitwise equal to its run alone; 1 thread against N threads, same bytes.
- The result written as CSV and as a raw file through the output layer and read back.
- The plan printed for the slice names technique, solver, backend, lane width and threads with a reason for each.
- The kernels the slice uses are emitted for the GPU (build only).

Do not build the transient loop, events, AC, noise, sweeps beyond the lane test, sparse solvers or any registered candidate. Hand back as SHARED.md says, and include the wall time of `python3 -m ziglang build test` from a warm cache.
