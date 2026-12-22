#!/usr/bin/env python3
"""The innermost loops of a program's symbols, from its disassembly: a binary
and a regular expression over symbol names in; per matching symbol, per
innermost loop, its floating-point arithmetic by vector width out.

Usage: loops.py <binary> <regex>
"""
import re
import subprocess
import sys

ARITHMETIC = re.compile(r"^v?(?:add|sub|mul|div|sqrt|max|min|fn?m(?:add|sub)\d+|rcp14|rndscale)([ps])([ds])$")


def lanes(mnemonic, operands):
    """The elements a floating-point instruction works on; 0 when it is none."""
    found = ARITHMETIC.match(mnemonic)
    if not found:
        return 0
    if found[1] == "s":
        return 1
    bits = 512 if "zmm" in operands else 256 if "ymm" in operands else 128
    return bits // (64 if found[2] == "d" else 32)


def symbols(binary, pattern):
    """The defined symbols whose name matches: name, address, size."""
    listing = subprocess.run(["nm", "-S", "--defined-only", binary], capture_output=True, text=True, check=True).stdout
    for line in listing.splitlines():
        fields = line.split(None, 3)
        if len(fields) == 4 and re.search(pattern, fields[3]):
            yield fields[3], int(fields[0], 16), int(fields[1], 16)


def disassemble(binary, address, size):
    """The instructions of one symbol: address, mnemonic, operands."""
    listing = subprocess.run(["objdump", "-d", "-M", "intel", "--no-show-raw-insn", f"--start-address={address}",
                              f"--stop-address={address + size}", binary], capture_output=True, text=True, check=True).stdout
    found = (re.match(r"\s*([0-9a-f]+):\s+(\S+)\s*(.*)", line) for line in listing.splitlines())
    return [(int(match[1], 16), match[2], match[3]) for match in found if match]


def innermost(instructions):
    """The spans (first, last index) of the loops that hold no other loop:
    a jump back to an address of the symbol closes one."""
    index_of = {address: index for index, (address, _, _) in enumerate(instructions)}
    heads = {}
    for index, (_, mnemonic, operands) in enumerate(instructions):
        target = re.match(r"([0-9a-f]+)", operands) if mnemonic.startswith("j") else None
        head = index_of.get(int(target[1], 16)) if target else None
        if head is not None and head <= index:
            heads[head] = max(index, heads.get(head, 0))
    spans = sorted(heads.items())
    return [(head, end) for head, end in spans
            if not any((head, end) != (h, e) and head <= h and e <= end for h, e in spans)]


def census(instructions, span):
    """The floating-point instructions of a loop, counted by lanes."""
    counted = {}
    for _, mnemonic, operands in instructions[span[0]:span[1] + 1]:
        width = lanes(mnemonic, operands)
        if width:
            counted[width] = counted.get(width, 0) + 1
    return counted


def main():
    if len(sys.argv) != 3:
        sys.stderr.write(__doc__)
        return 2
    for name, address, size in symbols(*sys.argv[1:]):
        print(f"{name} ({size} bytes)")
        instructions = disassemble(sys.argv[1], address, size)
        for span in innermost(instructions):
            counted = census(instructions, span)
            if counted:
                text = ", ".join(f"{count} of {width}" for width, count in sorted(counted.items()))
                print(f"  {instructions[span[0]][0]:x}: {span[1] - span[0] + 1} instructions; lanes: {text}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
