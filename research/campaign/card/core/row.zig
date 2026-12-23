//! loop.cu's product with its chain through time, in Zig: shared memory and barriers in place of warp shuffles.
const lanes = 32;
const block = 256;
extern fn @"llvm.nvvm.read.ptx.sreg.tid.x"() callconv(.c) u32;
extern fn @"llvm.nvvm.read.ptx.sreg.ctaid.x"() callconv(.c) u32;
extern fn @"llvm.nvvm.barrier0"() callconv(.c) void;
const barrier = @"llvm.nvvm.barrier0";
fn G(comptime T: type) type { return [*]addrspace(.global) const T; }
var charge: [block]f32 addrspace(.shared) = undefined;
var turn: [2][block]f32 addrspace(.shared) = undefined;
var sum: [2][block]f32 addrspace(.shared) = undefined;
export fn product_zig(rows: u32, start: G(i32), column: G(i32), g: G(f32), c: G(f32), a: G(f32), q1: G(f32), i_1: G(f32), scale: G(f32), z: G(f32), w: [*]addrspace(.global) f64) callconv(.nvptx_kernel) void {
    const tid = @"llvm.nvvm.read.ptx.sreg.tid.x"();
    const i: usize = @"llvm.nvvm.read.ptx.sreg.ctaid.x"() * block + tid;
    const u = i / lanes;
    const k = i % lanes;
    if (u >= rows) return;
    var gz: f32 = 0;
    var cz: f32 = 0;
    var p: usize = @intCast(start[u]);
    const end: usize = @intCast(start[u + 1]);
    while (p < end) : (p += 1) {
        const x = z[@as(usize, @intCast(column[p])) * lanes + k];
        gz = @mulAdd(f32, g[p * lanes + k], x, gz);
        cz = @mulAdd(f32, c[p * lanes + k], x, cz);
    }
    charge[tid] = cz;
    barrier();
    var t: f32 = if (k > 0) i_1[k] else 0;
    var now: f32 = a[k] * cz + if (k > 0) q1[k] * charge[tid - 1] else 0;
    comptime var d = 1;
    comptime var side = 0;
    inline while (d < lanes) : ({ d *= 2; side ^= 1; }) {
        turn[side][tid] = t;
        sum[side][tid] = now;
        barrier();
        if (k >= d) {
            now = @mulAdd(f32, t, sum[side][tid - d], now);
            t *= turn[side][tid - d];
        }
    }
    w[i] = (gz + now) * scale[i];
}
