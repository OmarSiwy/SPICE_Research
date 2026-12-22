#!/usr/bin/env python3
"""Card run 1: the straight-line BSIM4 through the driver alone (libcuda, no toolkit).

    python3 run.py <folder of build.sh>
Prints: the driver's start, the kernel's registers and spilled bytes, 1,000 random points against the host bit for bit for
each of logic_10k's four cards, then time a launch by size, and what a small launch costs alone, queued and waited for.
"""
import ctypes as C, json, os, statistics as st, sys, time
import numpy as np
here, folder = os.path.dirname(os.path.abspath(__file__)), sys.argv[1]
host = C.CDLL(os.path.join(folder, "libhost.so")); inputs, made, constants = (host.bsim4_shape(k) for k in (0, 1, 2))
cards = np.fromfile(os.path.join(here, "logic_10k_cards.f64")).reshape(-1, constants)
cu = C.CDLL("libcuda.so.1")
def ok(code, what=""):
    if code: raise SystemExit(f"cuda error {code} {what}")
t0 = time.perf_counter(); ok(cu.cuInit(0)); dev, ctx = C.c_int(), C.c_void_p(); ok(cu.cuDeviceGet(C.byref(dev), 0))
ok(cu.cuCtxCreate_v2(C.byref(ctx), 1, dev)); t1 = time.perf_counter()            # 1: a waiting host thread spins
name = C.create_string_buffer(100); cu.cuDeviceGetName(name, 100, dev); v = C.c_int(); cu.cuDriverGetVersion(C.byref(v))
log = C.create_string_buffer(1 << 16); keys = (C.c_int * 3)(3, 4, 12); vals = (C.c_void_p * 3)(C.cast(log, C.c_void_p), 1 << 16, 1)
mod = C.c_void_p(); code = cu.cuModuleLoadDataEx(C.byref(mod), C.c_char_p(open(os.path.join(folder, "bsim4.ptx"), "rb").read()), 3, keys, vals); t2 = time.perf_counter()
print(f"{name.value.decode()}, driver {v.value}; init and context {1e3 * (t1 - t0):.0f} ms, PTX to machine code {1e3 * (t2 - t1):.0f} ms", flush=True); ok(code, log.value.decode())
def entry(n):
    f = C.c_void_p(); ok(cu.cuModuleGetFunction(C.byref(f), mod, n.encode()))
    a = {}
    for k, key in dict(most_threads=0, shared=1, spilled=3, registers=4).items(): x = C.c_int(); ok(cu.cuFuncGetAttribute(C.byref(x), key, f)); a[k] = x.value
    print(n, a, flush=True); return f
kernel, small = entry("bsim4_transient"), entry("small")
def alloc(b): p = C.c_uint64(); ok(cu.cuMemAlloc_v2(C.byref(p), C.c_size_t(b)), "alloc"); return p
def up(p, a): a = np.ascontiguousarray(a); ok(cu.cuMemcpyHtoD_v2(p, a.ctypes.data_as(C.c_void_p), C.c_size_t(a.nbytes)))
def down(p, shape): a = np.empty(shape); ok(cu.cuMemcpyDtoH_v2(a.ctypes.data_as(C.c_void_p), p, C.c_size_t(a.nbytes))); return a
def pack(*xs): return xs, (C.c_void_p * len(xs))(*(C.cast(C.byref(x), C.c_void_p) for x in xs))
def launch(f, args, count, block=128): ok(cu.cuLaunchKernel(f, (count + block - 1) // block, 1, 1, block, 1, 1, 0, None, args[1], None), "launch")
wait = cu.cuCtxSynchronize
def points(n, seed, sign):
    x = np.zeros((inputs, n)); x[:4] = sign * np.random.default_rng(seed).uniform(-.2, 1.4, (4, n)); x[4] = 1; return x
most = 1 << 20; tab, din, dout = alloc(8 * constants), alloc(8 * inputs * most), alloc(8 * made * most)
P = C.POINTER(C.c_double); bad_all = 0
for k, (label, _) in enumerate(json.load(open(os.path.join(here, "logic_10k_cards.json")))):
    x = points(1000, k, -1 if label.startswith("p") else 1); up(tab, cards[k]); up(din, x); want = np.empty((made, 1000)); t = np.ascontiguousarray(cards[k])
    host.bsim4_host(t.ctypes.data_as(P), x.ctypes.data_as(P), want.ctypes.data_as(P), 1000, 1000)
    launch(kernel, pack(tab, din, dout, C.c_uint(1000), C.c_uint(1000)), 1000); ok(wait()); got = down(dout, (made, 1000))
    differ = (got.view(np.int64) != want.view(np.int64)) & ~(np.isnan(got) & np.isnan(want)); scale = np.abs(want).max(axis=1, keepdims=True) + 1e-300
    print(f"card {label}: {int(differ.sum())} of {differ.size} values differ from the host in any bit; largest difference over its column's largest {np.nanmax(np.abs(got - want) / scale):.1e}; finite {bool(np.isfinite(want).all())}", flush=True); bad_all += differ.sum()
x = points(most, 9, 1); up(tab, cards[0])
for block in (128, 256):
    for n in (1, 1024, 4096, 16384, 65536, 163840, 327680, 655360, most):
        up(din, x[:, :n]); a = pack(tab, din, dout, C.c_uint(n), C.c_uint(n)); ts = []
        for r in range(30): s = time.perf_counter(); launch(kernel, a, n, block); ok(wait()); ts.append(1e6 * (time.perf_counter() - s))
        q = sorted(ts[5:]); print(f"block {block}: {n:8} transistors: {st.median(q):8.1f} us launch and wait (p10 {q[2]:.1f}, p90 {q[22]:.1f}), {1e3 * st.median(q) / n:9.3f} ns each", flush=True)
for n in (1024, 16384, 167104, 334208):
    a = pack(dout, din, C.c_uint(n)); ts, qs = [], []
    for r in range(200): s = time.perf_counter(); launch(small, a, n); ok(wait()); ts.append(1e6 * (time.perf_counter() - s))
    for r in range(20):
        s = time.perf_counter()
        for _ in range(64): launch(small, a, n)
        ok(wait()); qs.append(1e6 * (time.perf_counter() - s) / 64)
    print(f"small kernel, {n:7} f64: launch and wait {st.median(ts):.2f} us; each of 64 queued {st.median(qs):.2f} us", flush=True)
