# circuit-core

The solver core of a SPICE-class circuit simulator in Zig 0.17.1. Input is an
in-memory circuit built through an API. A reader of ngspice's netlists comes on
top of it: [write your first one](docs/frontend/README.md).

- `docs/ARCHITECTURE.md`: the data, the module map, the spine of one query and
  the contracts each layer meets. Read it before the code.
- `docs/DECISIONS.md`: every choice that could have gone another way.
- `docs/PROVENANCE.md`: every borrow from ESpice, VerA, Gompute and the
  research scripts, by file, branch and commit.
- `AGENTS.md`: the standards a change must meet and the commands that gate it.

## Build

```sh
nix develop                       # NixOS: every tool; elsewhere: pip install ziglang==0.17.1
python3 -m ziglang build          # type-check everything
python3 -m ziglang build test     # every test and check; -Dtest-filter=<text> runs the matching tests
python3 -m ziglang build programs # the command lines (circuit-spice runs a netlist), the bench, the calibration, ReleaseFast
```

`AGENTS.md` has the fast loop, the gate and the rules. `-Dprobe` compiles the region ledger in; without it every
probe call site compiles to nothing.

Licensed under Apache-2.0. The two dependencies are pinned by commit and
content hash in `build.zig.zon`: Gompute (MIT), the GPU layer, and VerA
(Apache-2.0), which compiles the production models in `models/`. Another
compiler does so in its place where `core-models` beside `build.zig` is its
program or a link to it (`docs/MODEL_COMPILER.md`).
