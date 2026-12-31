#!/usr/bin/env python3
"""Every Verilog-A model `-Dmodels=all` builds in; per model whether VerA
generates it (`vera --emit-zig --check`, as build/models.zig runs it), whether
its library compiles under the mapping file (Debug, the fastest full
compilation), the first error of each step that fails, and the seconds each
step took, out, as one TSV line per model on stdout.

The model list is build/models.zig's: every `.va` of `models/` that is not a
release, every variant, every release. Run from the repository root after one
`zig build` (which builds the pinned `vera`):

    python3 -I tools/survey_models.py VERA ZIG CONTRACT

VERA is the pinned `vera` binary, ZIG the Zig binary, CONTRACT VerA's
`lib/contract.zig` (under `zig-pkg/` after a build).
"""

import os
import re
import subprocess
import sys
import tempfile
import time

ALLOW = ["--allow=W0650", "--allow=W0651", "--allow=W0850", "--color=never", "--display=drop"]


def catalog():
    """(name, source text or path, module, include, keywords), from build/models.zig's tables."""
    text = open("build/models.zig").read()
    variants = re.findall(r'\.name = "([^"]+)", \.base = "([^"]+)", \.defines = "([^"]*)"', text)
    upstream = re.findall(r'\.name = "([^"]+)", \.file = "([^"]+)", \.module = "([^"]+)"(?:, \.keywords = "([^"]+)")?', text)
    escapes = set(re.findall(r'"([a-z0-9_]+)"', re.search(r"escape_models = \[_\]\[\]const u8\{([^}]*)\}", text).group(1)))
    releases = {file for _, file, _, _ in upstream}
    models = []
    for file in sorted(os.listdir("models")):
        if file.endswith(".va") and file not in releases:
            models.append((file[:-3], f"models/{file}", file[:-3], None, None))
    for name, base, defines in variants:
        source = defines.encode().decode("unicode_escape") + f'`include "{base}"\n'
        models.append((name, source, name, base, None))
    for name, file, module, keywords in upstream:
        if keywords:
            source = f'`begin_keywords "{keywords}"\n`include "{file}"\n`end_keywords\n'
            models.append((name, source, module, file, keywords))
        else:
            models.append((name, f"models/{file}", module, file, None))
    return sorted(models), escapes


def first_error(output):
    for line in output.splitlines():
        if "error" in line.lower():
            return line.strip()[:160]
    return output.strip().splitlines()[-1][:160] if output.strip() else "?"


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    vera, zig, contract = (os.path.abspath(p) for p in sys.argv[1:])
    models, escapes = catalog()
    print("model\tgenerates\tgenerate_s\tlibrary\tlibrary_s\tfirst_error")
    with tempfile.TemporaryDirectory() as work:
        for name, source, module, _, _ in models:
            path = source
            if not source.startswith("models/"):
                path = os.path.join(work, name + "_wrapper.va")
                open(path, "w").write(source)
            out = os.path.join(work, name + ".zig")
            flags = ALLOW + (["--allow=W0149"] if name in escapes else [])
            start = time.monotonic()
            gen = subprocess.run([vera, f"--expect-module={module}", "--emit-zig"] + flags + ["--check", "--zig", zig,
                                 "--contract", contract, "-I", "models", "-o", out, path], capture_output=True, text=True)
            generate_s = time.monotonic() - start
            if gen.returncode != 0:
                print(f"{name}\tno\t{generate_s:.1f}\t-\t-\t{first_error(gen.stdout + gen.stderr)}", flush=True)
                continue
            options = os.path.join(work, name + "_object.zig")
            open(options, "w").write(f'pub const name = "{name}";\n')
            start = time.monotonic()
            lib = subprocess.run([zig, "build-lib", "-ODebug", "--dep", "vera=contract", "--dep", "object", "--dep", "generated",
                                  "-Mroot=src/device/model/vera_map.zig", f"-Mcontract={contract}", f"-Mobject={options}",
                                  "--dep", "contract", f"-Mgenerated={out}", "--cache-dir", os.path.join(work, "cache"),
                                  "--name", f"vera_{name}", "-static", f"-femit-bin={os.path.join(work, 'lib.a')}"],
                                 capture_output=True, text=True)
            library_s = time.monotonic() - start
            verdict = "yes" if lib.returncode == 0 else "no"
            error = "" if lib.returncode == 0 else first_error(lib.stdout + lib.stderr)
            print(f"{name}\tyes\t{generate_s:.1f}\t{verdict}\t{library_s:.1f}\t{error}", flush=True)


if __name__ == "__main__":
    main()
