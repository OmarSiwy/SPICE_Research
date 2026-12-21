# circuit-core

The solver core of a SPICE-class circuit simulator in Zig 0.17.1. Input is an
in-memory circuit built through an API; there is no netlist reader here.

- `docs/ARCHITECTURE.md`: the data, the module map, the spine of one query and
  the contracts each layer meets. Read it before the code.
- `docs/DECISIONS.md`: every choice that could have gone another way.
- `docs/PROVENANCE.md`: every borrow from ESpice, VerA, Gompute and the
  research scripts, by file, branch and commit.
- `AGENTS.md`: the standards a change must meet and the commands that gate it.

## Build

```sh
python3 -m ziglang build          # every module, plus the GPU kernel images (PTX, HSACO)
python3 -m ziglang build test     # unit, differential, determinism, compile-fail and codegen checks
python3 -m ziglang build check    # type-check every test root without running anything
python3 -m ziglang build bench    # run every known case; -Dcase=<name> runs one
```

`-Dprobe` compiles the region ledger in; without it every probe call site
compiles to nothing.

Licensed under Apache-2.0. The two dependencies are pinned by commit and
content hash in `build.zig.zon`: Gompute (MIT), the GPU layer, and VerA
(Apache-2.0), which compiles the production models in `models/`.
