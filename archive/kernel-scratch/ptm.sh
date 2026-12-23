#!/bin/bash
cd /home/claude/work/kernel-scratch
G='.geometry = .{ .{ .name = "w", .value = 0.1e-6 }, .{ .name = "l", .value = 45e-9 } }'
./shape.sh ptm45 bsim4va s true ".{ .parameters = @import(\"ptm45hp_nmos.zon\").parameters, $G }, .{ .parameters = @import(\"ptm45hp_pmos.zon\").parameters, $G }," 2>&1 | cut -c1-200 | head -20
mkdir -p shape_ptm45_flags; cp shape_ptm45/* shape_ptm45_flags/; sed '1s/units/flags/' ptm45.shape > ptm45_flags.shape
for s in ptm45 ptm45_flags; do ./gen.sh $s bsim4va bsim4va 12;  python3 count.py k_$s.zig| head -3; done
for s in ptm45 ptm45_flags bench_flags; do echo "== $s"; ./bench.sh $s bsim4va; done

echo done
