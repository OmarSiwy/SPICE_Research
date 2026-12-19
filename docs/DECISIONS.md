# Decisions

One entry per choice that could have gone another way: what was chosen, the
alternative, and why. Entries are appended, never rewritten. The decision
numbers of the build brief's section 6 are cited as "brief 6.n".

## Foundation

**F1. Gompute is a vendored path dependency, not a URL pin.**
The task asked for `git+https://github.com/OmarSiwy/Gompute#abd75e41e9027b37b271348ae23e4e80ff002ddc`
with its content hash. From this machine the git fetch fails ("unable to
discover remote git server capabilities: ReadFailed") and the commit tarball
is refused by the egress proxy (403). Chosen: the fallback the task names, a
copy of the checkout at abd75e4 in `vendor/gompute` (`build.zig`,
`build.zig.zon`, `src`, `tools`, `README.md`, `LICENSE`; identical to the
checkout by `diff -r`). Alternative, two lines in `build.zig.zon` once the
network allows it:

```
.url = "git+https://github.com/OmarSiwy/Gompute#abd75e41e9027b37b271348ae23e4e80ff002ddc",
.hash = "gompute-1.4.0-YJVc1u9XCABbNS2dh8sfuPWORX_ZA35Qhvv0OfKSBIil",
```

The hash was computed by `zig fetch` on the local checkout; it has not been
checked against a network fetch.

**F2. The lane family is generic over its scalar type.**
The task says `F.V` is `f64` at width 1, as ESpice's `Lanes(W)`. Chosen:
`Lanes(T, W)` with `T` in `f32`, `f64`, so "precision is a type parameter per
kernel" (brief 4.2) is a fact of the type and not a promise. Second case
today: the `f32` preconditioner of the registered torn-Krylov solver.
Alternative: `f64` only, widened later at the cost of every kernel body.

**F3. Transcendental functions reach a kernel as `exec.math`, not through `F`.**
Only `src/exec/` may name Gompute, and `core.lanes` is in `core`. Chosen:
`exec.math` re-exports Gompute's device-safe libm (one line), and a kernel
file imports `exec` for it and for the GPU vocabulary. Alternative: wrap the
lane family in `exec` and add the functions as members, which repeats every
member of `Lanes` in a second type.

**F4. A GPU entry has explicit parameters; the launch checks them.**
Brief 6.11 default (explicit kernel parameters). A kernel declares its
columns and `Params`, hand-writes `entry`, and `exec.Launch` verifies at
compile time that the entry's parameter list is the flattening of the
declaration, so the wrapper cannot disagree with the body. Alternative: one
by-value argument block (round 3, T1), which would let the entry be
generated; whether a driver accepts a 200-byte by-value argument was never
run on a card.

**F5. The thread pool parks helpers on a futex and never spins.**
Chosen: persistent helper threads woken once per run through `std.Io`'s
futex, chunks assigned as contiguous blocks by a pure function. Every helper
acknowledges every run. Alternatives: spawn per run (the spike; about a
thread creation per worker per kernel run), or spin before parking (ESpice
measured 11% of cycles in spin at 8 lanes). Ceiling: one wake and one sleep
per run with more than one chunk; add a bounded spin only when the bench
shows it.

**F6. Chunks are 4,096 elements whatever the worker count.**
Chunk boundaries that follow the worker count would move the width-1 tail
and make bytes depend on threads for a body that is not exact per lane.
Alternative: `count / workers` chunks.

**F7. Lane widths are a closed enum of 1, 2, 4 and 8.**
The machine file picks one per kernel (brief 3, toolchain item 2), so the
width is run-time data and the body is instantiated once per width, with one
switch per batch. `exec.width_suggested` is the target's own preference (4
on the AVX-512 Xeon here). Round 4 killed width 8 as a default, not as an
option.

**F8. Kernel images default to `sm_75` and `gfx1100`; no SASS.**
`sm_75` is the oldest card the brief names (L4). `-Dcuda-arch` and
`-Dhip-arch` change them. SASS is never built, so the build does not depend
on `ptxas` being on PATH; the K4 census hook can turn it on. Not verified on
any card.

**F9. The result boundary is one hand-over file.**
`src/core/root.zig` aliases the sixteen names `src/output/` reads into
`src/core/boundary.zig`, which is empty until the output builder fills it.
Zig resolves an alias only on use, and a missing `@import` is an error even
when unused, so the file must exist and the names can wait. Alternative: the
output builder edits `root.zig`.

**F10. Globbed directories hold no placeholder.**
The generator accepts zero files (the tag enum is then backed by `noreturn`,
which Zig requires of an empty enum) and each directory is kept by a
`.gitkeep`. The registry is proven on fixture directories under
`tests/registry/` instead.

**F11. Contracts check function declarations for presence and kind only.**
The signatures of `run`, `depends`, `evaluations`, `unknowns`, `assemble`
and `build` belong to the builders of their callers. Tightening one is one
row of the contract table in `src/registry/`.

**F12. The probe needs an `std.Io` for its clock.**
Zig 0.17 has no clock outside `std.Io`. `probe.begin(io)` and `probe.end`
take it; with the probe off the argument is unused and the call folds away.

**F13. Assertions are tested by death cases.**
A Zig test cannot catch a panic, so `tests/asserts.zig` is a small program
that `build.zig` runs once per case and expects to abort with "reached
unreachable code". Alternative: test only the predicates an assertion uses,
which does not prove the assertion is there.

**F14. The GPU oracle runs only where a CUDA device opens.**
No card is reachable here and the brief forbids renting one for this step.
The test in `tests/kernels.zig` compares the emitted kernel with the host
bit for bit when a device opens and returns otherwise; the gap is listed in
ARCHITECTURE.md section 11. An expected-failure marker was the alternative;
it would turn the test step red on any machine with a card before anyone had
a chance to see the oracle's verdict.

**F15. The accuracy set is the tolerances and limits only.**
`reltol`, `abstol`, `vntol`, `chgtol`, `trtol`, `gmin`, `pivrel`, `pivtol`,
`itl1`, `itl2`, `itl4`. ESpice's `residual_tol` and `gmin_start` are numbers
of its own and are left out (brief 6.1). `gminsteps`, `srcsteps`, `method`,
`maxord` and `xmu` select algorithms and belong to the Newton and integrator
builders.

**F16. A query row is the request and nothing else.**
`analysis` and `params`. Scheduler state, plans, ledgers and results are
separate tables keyed by `QueryId`, each with its own owner.

**F17. Two directories the brief's layout does not list.**
`src/registry/` holds the contracts of the globbed files (it needs
`probe.Region`, so it cannot live in `core`). `tools/` holds the two checking
scripts and the bench entry. `tools/bench.zig` is handed to the bench builder
the way `boundary.zig` is handed to the output builder.

**F18. Nothing in the foundation reads an environment variable** (brief 6.11,
"no environment variable chooses"), and every kernel declares a GPU entry
(brief 6.11, "nothing is CPU-only").

**F19. The build graph is a data file.**
`build/modules.zon` lists the modules, the suites and the compile-fail
cases; `build.zig` reads it with a typed `@import`. Several builders add
modules at once, and one shared table they append to has a change radius of
zero in `build.zig`. Alternative: a spec array inside `build.zig`, which
every builder would have to edit.

**F20. Each codegen pair's verdict is pinned.**
`tools/asm_probe.py` (copied unchanged from the owner's skills) reports
NEGATIVE when the abstraction's side has more instructions but some packed
ones; a deliberate residue passed that way. `build.zig` therefore expects
the exact verdict of each pair (FOLDED or IDENTICAL today). A compiler
upgrade that moves a verdict fails the test step until someone looks.

## Toolchain notes (the `dod/zig` skill against Zig 0.17.1)

- The skill in this checkout is written for 0.17.0 and every idiom used here
  exists on 0.17.1. Mutex, condition and futex live under `std.Io` and take
  an `Io`; `std.Thread` has `spawn` and `join` only.
- `Step.Compile.expect_errors = .{ .contains = text }` passes when one
  rendered error line ends with `text`, so each compile-fail case pins the
  whole message.
- An exhaustive enum with no tags must be `enum(noreturn)`.
- An `inline for` nest of more than about a thousand inline iterations and
  calls exceeds the default branch quota; the lane test moves its body into a
  generic helper instead of raising the quota.

## Output

**O1. The result boundary is six files cut from ESpice's core, not the fifteen it reaches unchanged.**
The names `src/output/` reads sit in five ESpice files that import ten more
(docs/PROVENANCE.md lists them). Chosen: `result.zig`, `measure_card.zig`
and `normal.zig` byte-identical, `sss.zig` with one import line changed,
`query.zig` cut to `Kind`, and `Variants` cut out of `deck.zig` into
`variants.zig`. What stayed behind is ESpice's `Query` union with the
option structs of its 36 analyses, its parsed deck, its vector kernels and
its tolerances: the output layer reads none of it, this core has its own
query rows (`core.Query`), accuracy set and numerics, and `ids` and
`numerics` are names the foundation keeps free. Alternative: all fifteen
files unchanged, with no patch to explain. That set also builds and passes
on Zig 0.17.1 (110 tests), but it would make about 2,450 more lines of
another engine's request format part of this core's boundary.

**O2. `core.query.Kind` stays ESpice's enum, 36 tags in ESpice's order.**
The output layer is byte-identical only while `Kind` has the tags it
switches on (`.sp`, `.tran`, `.tran_noise`, `.dc`, `.ac`, `.fft`, `.lstb`,
`.pnoise` and the heading names). An analysis here names its tag when it
fills a `core.QuerySchema`. Alternative: derive the tag from the registry's
generated `analyses.Tag`, which would need a mapping table inside the copied
layer. An analysis with no ESpice tag appends one at the end of `Kind` and
adds its arm to `Kind.transient`; the compiler names no other site.

**O3. `Variants` and `sss` came across although this core has no sweeps yet.**
They are part of what the layer reads (`writeVariantJson`, `printSss`), and
the root reserves both names. `sss.zig` came whole, `fit` included, because
its tests are the oracle of `Estimate`. Alternative: stubs with the same
names, which would be new code with no oracle.

**O4. One line was added to `src/core/root.zig`: `_ = boundary;` in its test block.**
ARCHITECTURE.md section 7 says the `output` builder never edits `root.zig`.
Without the line the 14 tests of the boundary files are not compiled into
the `core` test root at all (measured: 1 test ran in place of 16 in the
scratch build), and nothing reports it. The `output` builder's brief allows
a root edit as far as wiring its tests requires. Alternative: a second test
root over `boundary.zig`, which would compile the boundary files into two
modules.

**O5. `measure` links libc as a module, not only in its test.**
One `measure` test compares its digits with C's `snprintf`. ESpice links
libc into a per-test copy of each module (`build.zig` line 566).
`build/modules.zon` has one `link_libc` flag per module and builds the test
root from the module itself, so the flag is on the module. The library code
calls no libc function, and `exec` already links libc for Gompute, so no
program gains a dependency. Alternative: a test-only flag in `build.zig`,
which is the foundation's file.

**O6. `measure` and `output` sit above `techniques` in `build/modules.zon`.**
Request 3 says to append. They are inserted after `registry`, the lowest
place that still lets `analyses`, `circuit_core` and `cases` import
`output` later by adding one name; appended at the end they could not,
since an entry may import only entries above it. No existing entry moved.

**O7. The round trip is a suite of its own, `tests/output_round_trip.zig`.**
`src/output/` holds only ESpice's files, so the diff against ESpice stays
empty. The test reads both files back with readers written from RFC 4180 and
the ngspice manual. It was seen red against eight mutated writers in a
scratch copy (a rounded number, a mislabelled column, a dropped column, a
swapped title, a wrong variable type, a wrong point count, swapped flags, a
dropped sample) before it was trusted green.

**O8. Zig 0.17.1 forced no change, so no 0.17.1 idiom replaces a 0.18 one here.**
ESpice targets 0.18.0-dev. The copied layer uses `@fromBackingInt`,
`@typeInfo(T).@"enum".field_names`, `std.Io` files and `gpa.print`, all of
which 0.17.1 has. No loop in `src/output/` relies on the loop vectorizer:
the binary writers hand the sample bytes to the writer with no arithmetic,
the text writers are bound by number formatting, and the `.meas` passes are
sequential state machines.

**O9. The copied files are left as ESpice has them where they differ from this repository's rules.**
The owner declared the layer done. The differences are listed in
docs/OUTPUT.md ("Where the copy differs from the house rules") and
`tools/check_style.py` reports 33 of them, all in copied files; request 5
asks the foundation how the gate should treat them. Alternative: restyle
the copy, which ends its byte identity with ESpice.
