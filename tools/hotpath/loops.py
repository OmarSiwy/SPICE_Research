#!/usr/bin/env python3
"""The innermost loops of a program by the source function they came from: a
binary with line tables in; per function, over every loop that holds its
code, the floating-point instructions it has there by vector width out.

A kernel is inlined into the closure a pool runs, whose symbol names nothing,
so a loop belongs to every function on the inline stack of an instruction.

Usage: loops.py <binary> <regex over function names>
"""
import re
import subprocess
import sys

ARITHMETIC = re.compile(r"^v?(?:add|sub|mul|div|sqrt|max|min|fn?m(?:add|sub)\d+|rcp14|rndscale)([ps])([ds])$")
INSTRUCTION = re.compile(r"\s*([0-9a-f]+):\s+(\S+)\s*(.*)")
# What the compiler appends to tell apart the instances of one function.
INSTANCE = re.compile(r"__(?:func|struct|anon|enum|union)_\d+")


def lanes(mnemonic, operands):
    """The elements a floating-point instruction works on; 0 when it is none."""
    found = ARITHMETIC.match(mnemonic)
    if not found:
        return 0
    if found[1] == "s":
        return 1
    bits = 512 if "zmm" in operands else 256 if "ymm" in operands else 128
    return bits // (64 if found[2] == "d" else 32)


def bodies(binary):
    """The instructions of each symbol of the program: address, mnemonic, operands."""
    listing = subprocess.Popen(["objdump", "-d", "-M", "intel", "--no-show-raw-insn", binary], stdout=subprocess.PIPE, text=True)
    body = []
    for line in listing.stdout:
        found = INSTRUCTION.match(line)
        if found:
            body.append((int(found[1], 16), found[2], found[3]))
        elif body and line.endswith(">:\n"):
            yield body
            body = []
    yield body
    if listing.wait() != 0:
        sys.exit(f"objdump failed on {binary}")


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
    # By head, so a loop that holds another is followed by one that ends inside it.
    spans = sorted(heads.items())
    return [span for span, after in zip(spans, spans[1:] + [(len(instructions), 0)]) if after[0] > span[1]]


def stacks(binary, addresses):
    """The functions on the inline stack of each address, instance marks taken off."""
    asked = "".join(f"{address:x}\n" for address in addresses)
    listing = subprocess.run(["addr2line", "-a", "-i", "-f", "-e", binary], input=asked, capture_output=True, text=True, check=True).stdout
    found, stack = [], None
    names = iter(listing.splitlines())
    for line in names:
        if line.startswith("0x"):
            stack = set()
            found.append(stack)
        else:
            stack.add(INSTANCE.sub("", line))
            next(names)
    return found


def functions(binary):
    """Function name to its loops, each its floating-point instructions counted by lanes."""
    loops = []
    for instructions in bodies(binary):
        for first, last in innermost(instructions):
            counted = [(address, lanes(mnemonic, operands)) for address, mnemonic, operands in instructions[first:last + 1]]
            loops.append([(address, width) for address, width in counted if width])
    named = stacks(binary, [address for loop in loops for address, _ in loop])
    found, at = {}, 0
    for loop in loops:
        census = {}
        for _, width in loop:
            for name in named[at]:
                counted = census.setdefault(name, {})
                counted[width] = counted.get(width, 0) + 1
            at += 1
        for name, counted in census.items():
            found.setdefault(name, []).append(counted)
    return found


def main():
    if len(sys.argv) != 3:
        sys.stderr.write(__doc__)
        return 2
    for name, loops in sorted(functions(sys.argv[1]).items()):
        if re.search(sys.argv[2], name):
            print(name)
            for counted in loops:
                print("  lanes: " + ", ".join(f"{count} of {width}" for width, count in sorted(counted.items())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
