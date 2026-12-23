# Topic `evaluation`: the cost of one transistor evaluation

Measured: evaluation is 62 to 92% of every run that is not AC or the mesh. BSIM4 through VerA costs 1.3 to 2.5x ngspice's hand-written C per evaluation at width 1. The VerA fork (`/home/claude/work/vera-fork`, branch `core-requests`, and `/home/claude/work/cc-vera`) is part way through: `ddx` per point, seed, DC pattern, a reduced derivative basis; read, do not edit. Not yet planned: anything deeper.

Questions:
1. Where do the nanoseconds go in one BSIM4 and one PSP evaluation (divides, `exp`/`log`/`sqrt`/`pow`, derivative lanes, spills, loads, gather, scatter)? Measure on the generated code (llvm-mca, instruction counts, substitution experiments). What is the floor for this model?
2. Partial evaluation: specialise the generated model per card and geometry (constant folding of everything independent of bias, dead regions, binning), at setup, at build, or by JIT. What fraction of the operations is bias-independent and recomputed today? What do OpenVAF, VerilogAE, ADMS, Xyce and commercial compact-model compilers do?
3. Derivatives: forward lanes against reverse mode against hash-consed symbolic derivatives against derivative code motion; the count of operations each needs for 4 to 8 terminals and 10 to 20 outputs.
4. SIMD: vector `exp`/`log`/`pow` (SLEEF, CORE-MATH, own minimax with proved error) with how many ulps and whether width 1 stays bitwise equal to width 8; region sorting against masking; gather and scatter cost; f32 in early Newton iterations with f64 only for the last.
5. Doing fewer or cheaper evaluations at the same answer: values only (no Jacobian) on iterations that keep the factor; reusing the last evaluation across the predictor; incremental evaluation; per-device convergence freezing with a certificate; tabulation with certified interpolation error (cite what rounds 1 to 4 closed).
6. What does ngspice's C BSIM4 do that the generated code does not (bypass, region shortcuts, precomputed `pParam`), instruction by instruction?
