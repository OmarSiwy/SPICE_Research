# Provenance

Every borrow from ESpice, VerA, Gompute, the research rounds or the owner's
standards, as file, branch and commit. "Ported" means the idea and the
surface were carried into this repository's structure; "copied" means the
bytes are unchanged.

Sources:

- ESpice, branch `main`, commit 9578555 (https://github.com/Scouren/ESpice)
- Gompute, commit abd75e41e9027b37b271348ae23e4e80ff002ddc, v1.4.0 (https://github.com/OmarSiwy/Gompute)
- Round-3 research, lane `toolchain` (`round3/toolchain/spike/`, `round3/toolchain/registry/`): working files of the research, in no repository
- The owner's standards, `skills/` at commit 5c64ed7 (https://github.com/OmarSiwy/NixOSConfig)
- circuit-sim-by-hand (the owner's research collection; no commit id available here)

| Here | From | How |
|---|---|---|
| `vendor/gompute/` | Gompute abd75e4: `build.zig`, `build.zig.zon`, `src/`, `tools/`, `README.md`, `LICENSE` | copied (MIT) |
| `LICENSE` | ESpice `main` 9578555, `LICENSE` | copied (the Apache-2.0 text) |
| `AGENTS.md`, "The method" | ESpice `main` 9578555, `AGENTS.md`, "The method" | restated for this repository |
| `src/core/lanes.zig` | ESpice `main` 9578555, `src/solver/lane/lanes.zig` | ported: the surface and its test; the scalar type became a parameter; `load`, `store`, `laneIndex` are new |
| `src/core/accuracy.zig` | ESpice `main` 9578555, `src/core/numerics.zig` (`Tolerances`); standards 5c64ed7, `skills/hardware/spice-engine/SKILL.md` (the defaults table) | ported: field docs and defaults; ESpice's own numbers left out |
| `src/core/pattern.zig` | ESpice `main` 9578555, `src/device/kernels.zig` (`ReduceKernel`, `segmentSum`); standards 5c64ed7, `skills/hardware/spice-engine/LINEAR.md` (slot tapes, the trash cell) | the idea only: contiguous segments summed in tape order, ground past the end; the builder is new |
| `src/core/requirements.zig` | circuit-sim-by-hand, `00-shared-example.md` section 6 | the eleven codes and their meanings |
| `src/core/handles.zig` | standards 5c64ed7, `skills/dod/zig/zero-cost.md` ("Layout") | the sentinel-enum idiom |
| `src/exec/device.zig` | Gompute abd75e4, `src/root.zig` and `src/device.zig` | the six polarity switches, under this module's names |
| `src/exec/launch.zig` | round-3 `toolchain/spike/src/exec.zig` | ported: the argument list derived at comptime; now derived from the kernel declaration and checked against the entry |
| `src/exec/run.zig` | round-3 `toolchain/spike/src/main.zig` (`mosLoop`, the vector loop with a scalar tail) | ported onto the pool with fixed chunks |
| `src/kernel/exponential.zig` | round-3 `toolchain/spike/src/kernels.zig` (`diodeI`, `rawDiode`) | ported as the sample kernel |
| `build/registry.zig` | round-3 `toolchain/registry/build.zig` | ported: the glob, `dependOnDirectoryContents`, the generated module; made a function over a directory and a contract |
| `src/registry/conform.zig` | round-3 `toolchain/registry/src/contract.zig` | ported: the message format; the shape checks are new |
| `build.zig` (module DAG) | standards 5c64ed7, `skills/engineering/code-style/zig.md` ("Modules") | the leaves-first spec list |
| `build.zig` (codegen probe), `tests/codegen.zig` | standards 5c64ed7, `skills/dod/zig/zero-cost.md` and `scripts/probe_template.zig` | the wiring and the pair protocol |
| `tools/asm_probe.py` | standards 5c64ed7, `skills/dod/zig/scripts/asm_probe.py` | copied |
| `tools/check_style.py` | standards 5c64ed7, `skills/engineering/code-style/check_style.py` | copied |
| `tests/kernels.zig` (the differential test's shape) | standards 5c64ed7, `skills/dod/zig/simd-first.md` | lengths, offsets and specials as that file prescribes |

Nothing was taken from VerA by the foundation.
