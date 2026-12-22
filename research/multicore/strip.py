"""Blanks what a release build never compiles from the Zig and ZON files under
a tree: every comment-only line, and every top-level `test` block (a line
`test ... {` at column 0 through the next line that is exactly `}`, which
zig fmt guarantees). Line counts are kept, so compiled code and line
numbers are unchanged; only the archive the shell carries to Modal shrinks.
Adapted from research/gpu/modal/strip.py (comment lines only there)."""
import os
import re
import sys

TEST_START = re.compile(r"^test\b[^\n]*\{\s*$")


def strip(text):
    lines = text.split("\n")
    out = []
    in_test = False
    for line in lines:
        if in_test:
            out.append("")
            in_test = line != "}"
            continue
        if TEST_START.match(line):
            out.append("")
            in_test = True
            continue
        out.append("" if line.lstrip().startswith("//") else line)
    assert not in_test, "a test block runs past the end of its file"
    assert len(out) == len(lines)
    return "\n".join(out)


def main(root):
    for directory, _, files in os.walk(root):
        for name in files:
            if not name.endswith((".zig", ".zon")):
                continue
            path = os.path.join(directory, name)
            with open(path) as handle:
                text = handle.read()
            with open(path, "w") as handle:
                handle.write(strip(text))


if __name__ == "__main__":
    main(sys.argv[1])
