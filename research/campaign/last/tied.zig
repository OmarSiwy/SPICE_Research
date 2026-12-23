//! The kernels tied.py makes, as C functions at width 8, beside the kernel as it is. Built by tied.sh.
const One = @import("kernel_folded");
const Made = @import("kernel_tied");
const In = [*]const [*]const f64;
const Out = [*]const [*]f64;
export const plain_count: usize = One.constant_count;
export const tied_words: usize = Made.tied_count;
export const forward_words: usize = Made.forward_count;
export fn tied_fill(k: *[Made.tied_count]f64) void {
    Made.tied_setup(k);
}
export fn forward_fill(k: *[Made.forward_count]f64) void {
    Made.forward_setup(k);
}
export fn tied_8(k: *const [Made.tied_count]f64, in: In, out: Out, i: usize) void {
    Made.tied(8).transient(k, in, out, i);
}
export fn forward_8(k: *const [Made.forward_count]f64, in: In, out: Out, i: usize) void {
    Made.forward(8).transient(k, in, out, i);
}
