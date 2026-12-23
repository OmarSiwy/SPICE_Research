#!/bin/bash
# The generated shapes' sizes, expected and made, one line a shape: sizes.sh <commit> [patch]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sudo ln -sf "$(python3 -c 'import os, ziglang; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')" /usr/local/bin/zig
git clone -q https://github.com/Scouren/VerA /tmp/src && cd /tmp/src && git checkout -q "$1" && git submodule update -q --init --depth 1 || exit 1
[ -z "${2:-}" ] || git apply --index "$here/fork.patch" || exit 1
python3 - <<'P'
p="tests/suite/SizeSweep.zig"; s=open(p).read()
a="    try std.testing.expectEqual(want.defs, result.mir.defs.len);\n"
assert s.count(a)==1
s=s.replace(a,'    std.debug.print("SIZE {t} {d}: defs {d} {d} insts {d} {d} device {d} {d}\\n", .{ axis, i, want.defs, result.mir.defs.len, want.insts, result.mir.insts.len, want.device, device.output.text.len });\n    if (i < 99) return .of(result.mir);\n'+a)
open(p,"w").write(s)
P
zig build test-suite 2>&1 | grep -oE "SIZE .*|error: .*" | sort -u | head -80
