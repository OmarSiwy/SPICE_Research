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
nix develop                       # NixOS: every tool; elsewhere: pip install ziglang==0.17.1, and core-models (below)
python3 -m ziglang build          # type-check everything
python3 -m ziglang build test     # every test and check; -Dtest-filter=<text> runs the matching tests
python3 -m ziglang build programs # the command lines (circuit-spice runs a netlist), the bench, the calibration, ReleaseFast
```

`AGENTS.md` has the fast loop, the gate and the rules. `-Dprobe` compiles the region ledger in; without it every
probe call site compiles to nothing.

Licensed under Apache-2.0. Gompute (MIT), the GPU layer, is pinned by commit
and content hash in `build.zig.zon`. VerA (Apache-2.0) compiles the production
models of `models/`: the branch `vera-cpp` of https://github.com/Scouren/VerA,
pinned in `flake.nix`. The build looks for its program as `core-models` beside
`build.zig`: `nix develop` links it there, and so does
`nix build .#core-models -o core-models`; without Nix, build it by its own
README (GCC 13 and the LLVM library) and make the link (`docs/MODEL_COMPILER.md`).
