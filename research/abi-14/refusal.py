#!/usr/bin/env python3
"""Why a kernel that came as LLVM IR text refuses a card: the first condition of its `admit` that does not hold, with what it reads.

    python3 -I research/abi-14/refusal.py <folder of texts> <model> <kernel> <name>=<value>...

The card is the model's defaults with those values, set in that order and finished; `$` names go to `set_simparam`. The model's and the kernel's texts are
compiled by `python3 -m ziglang cc` into a folder of the system's for temporary files. A condition is shown as the instructions behind it, ten deep, and by the
parameters it hangs on: the words of the card that it loads at any depth, by their names in the model's text, `given(...)` where it asks whether one was given.
"""
import os
import re
import subprocess
import sys
import tempfile

folder, model, kernel, *values = sys.argv[1:]
text = open(f"{folder}/kernels/{kernel}.ll").read()
body = re.search(r"^define internal i1 @kernel\.admit\(ptr %0, ptr %1\) \{\n(.*?)^\}", text, re.M | re.S)[1]
made = dict(re.findall(r"^  (%\S+) = (.*)$", body, re.M))
conditions = []
at = re.search(r"ret i1 (%\S+)", body)[1]
while (step := re.fullmatch(r"and i1 (%\S+), (%\S+)", made.get(at, ""))):
    conditions.insert(0, step[2])
    at = step[1]
conditions.insert(0, at)
chain = "".join(f"  %why.{k} = select i1 {c}, i32 {'%why.' + str(k + 1) if k + 1 < len(conditions) else -1}, i32 {k}\n" for k, c in reversed(list(enumerate(conditions))))
text += f"\ndefine i32 @why(ptr %0, ptr %1) {{\n{re.sub(r'  ret i1 .*', '', body)}{chain}  ret i32 %why.0\n}}\n"
sets = "".join(f'  if (s = {"P" if n.startswith("$") else "S"}(card, "{n if n == "$temperature" else n.lstrip("$")}", {len(n if n == "$temperature" else n.lstrip("$"))}, {v})) printf("{n}: status %d\\n", s);\n' for n, v in (w.split("=") for w in values))
program = f"""#include <stdio.h>
#include <stdlib.h>
typedef unsigned char u8;
void I(double *) __asm__("vera_v14_{model}__initialize"); u8 S(double *, const char *, size_t, double) __asm__("vera_v14_{model}__set"); u8 P(double *, const char *, size_t, double) __asm__("vera_v14_{model}__set_simparam");
u8 F(double *) __asm__("vera_v14_{model}__finish"); int why(double *, double *);
int main(void) {{
  double *card = calloc(100000, 8), *table = calloc(100000, 8); int s;
  I(card);
{sets}  if (s = F(card)) printf("finish: status %d\\n", s);
  printf("%d\\n", why(card, table));
}}
"""
with tempfile.TemporaryDirectory() as into:
    open(f"{into}/k.ll", "w").write(text)
    open(f"{into}/main.c", "w").write(program)
    subprocess.run([sys.executable, "-m", "ziglang", "cc", "-w", "-Wno-override-module", "-mcpu=native", "-O1", f"{into}/k.ll", f"{folder}/{model}.ll", f"{into}/main.c", "-lm", "-o", f"{into}/why"], check=True)
    said = subprocess.run([f"{into}/why"], capture_output=True, text=True).stdout.split("\n")
print("\n".join(said[:-2]))
which = int(said[-2])
if which < 0:
    sys.exit(print("admitted"))


whole = open(f"{folder}/{model}.ll").read()
texts = {name: bytes.fromhex(value.replace("\\", ""))[:-1].decode() for name, value in re.findall(r'^(@core\.text\d+) = .*? c"([^"]*)"', whole, re.M)}
listed = re.search(r"^@core\.names = .*$", whole, re.M)[0]
names = {int(slot): texts[text] for text, slot in re.findall(r"ptr (@core\.text\d+), i64 \d+, i32 (\d+)", listed)}
count = max(names) + 1


def show(name, depth):
    print("  " * depth + f"{name} = {made.get(name, '?')}")
    if depth < 10:
        for part in re.findall(r"%\d+", made.get(name, "")):
            if part not in ("%0", "%1"):
                show(part, depth + 1)


def loads(name, seen):
    if name in seen or name not in made:
        return
    seen.add(name)
    for part in re.findall(r"%\d+", made[name]):
        loads(part, seen)


print(f"refused by condition {which} of {len(conditions)}:")
show(conditions[which], 1)
behind = set()
loads(conditions[which], behind)
words = [re.fullmatch(r"getelementptr (double|i8), ptr %0, i64 (\d+)", made[name]) for name in behind]
print("hangs on", " ".join(sorted({names.get(int(w[2]), f"word {w[2]}") if w[1] == "double" else f"given(byte {w[2]})" for w in words if w})))
