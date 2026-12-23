"""kernel_folded.zig with two cards in one vector (kernel_two.zig): every constant is a blend. From the machine batch's loops.sh."""
import re

text = open("kernel_folded.zig").read()
head, body = text.split("pub fn Kernel(comptime W: usize) type {", 1)
two = re.sub(r"L\.con\(k\[(\d+)\]\)", r"k.con(\1)", body).replace("k: *const [constant_count]f64", "k: Two")
two = two.replace("const L = contract.Straight(W);", """const L = contract.Straight(W);
        /// Lane `j` has card `b`'s constants where `who[j]`.
        pub const Two = struct { a: *const [constant_count]f64, b: *const [constant_count]f64, who: @Vector(W, bool),
            inline fn con(k: Two, comptime i: usize) L.V { return @select(f64, k.who, @as(L.V, @splat(k.b[i])), @as(L.V, @splat(k.a[i]))); } };""", 1)
assert "k[" not in two.replace("k.b[", "").replace("k.a[", "")
open("kernel_two.zig", "w").write(head + "pub fn Kernel(comptime W: usize) type {" + two)
