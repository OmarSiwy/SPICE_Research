#!/usr/bin/env python3
"""Registry pickup test: a new conforming file is registered without touching build.zig.

Usage: pickup.py <zig> <build/registry.zig> <fixture dir> <work dir>

Copies the fixture project and the repository's registry generator into an emptied work
directory (a file left by an earlier failed run would otherwise be counted), builds it, adds one file to the globbed directory, builds again, and compares
the two lists of registered names. The oracle is the list of files on disk. Zig 0.17
caches the configure phase, so without `dependOnDirectoryContents` in the generator the
second build would print the first list; this test fails then. Exits 1 with the reason.
"""

import os
import shutil
import subprocess
import sys

NEW_FILE = """//! Fixture: the file the pickup test adds between its two builds.
//! Cites: none.
//!
//! Contents: `name`.

pub const name = "tran";
"""


def registered_names(zig, work):
    done = subprocess.run([zig, "build", "names", "-j1"], cwd=work, capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"pickup: nested build failed with exit {done.returncode}\n{done.stderr}")
    return done.stdout.split()


def expect(actual, expected, when):
    if actual != expected:
        sys.exit(f"pickup: {when}: registered {actual}, expected {expected}")


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    zig, generator, fixture, work = sys.argv[1:]
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(fixture, work)
    shutil.copy(generator, os.path.join(work, "registry.zig"))

    expect(registered_names(zig, work), ["ac", "dc"], "before the new file")
    with open(os.path.join(work, "found", "tran.zig"), "w", encoding="utf-8") as new_file:
        new_file.write(NEW_FILE)
    expect(registered_names(zig, work), ["ac", "dc", "tran"], "after the new file")


if __name__ == "__main__":
    main()
