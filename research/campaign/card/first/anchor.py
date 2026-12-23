#!/usr/bin/env python3
"""BSIM4 as one straight line on this card: a few times against run 1's and 1,000 points against packed bits.

    python3 anchor.py want <folder of ../kernel/build.sh> <out.npz>     on a processor: the points and the host's answer
    python3 anchor.py <folder with bsim4.sm_80.cubin, bsim4.sm_90.cubin, bsim4.want.npz>
"""
import ctypes as C, json, os, sys, time
import numpy as np
here = os.path.dirname(os.path.abspath(__file__)); TABLES = os.path.join(here, "..", "kernel", "logic_10k_cards.f64"); P = C.POINTER(C.c_double)
if sys.argv[1] == "want":
    host = C.CDLL(os.path.join(sys.argv[2], "libhost.so")); inputs, made, constants = (host.bsim4_shape(k) for k in (0, 1, 2)); cards = np.fromfile(TABLES).reshape(-1, constants); xs, wants = [], []; labels = [l for l, _ in json.load(open(TABLES.replace(".f64", ".json")))]
    for k, card in enumerate(cards):
        sign = -1 if labels[k].startswith("p") else 1; x = np.zeros((inputs, 250)); x[:4] = sign * np.random.default_rng(k).uniform(-.2, 1.4, (4, 250)); x[4] = 1; want = np.empty((made, 250)); t = np.ascontiguousarray(card)
        host.bsim4_host(t.ctypes.data_as(P), x.ctypes.data_as(P), want.ctypes.data_as(P), 250, 250); xs.append(x); wants.append(want)
    np.savez_compressed(sys.argv[3], x=np.array(xs), want=np.array(wants)); print("points", np.array(xs).shape, "values", np.array(wants).shape, "finite", bool(np.isfinite(wants).all())); sys.exit()
folder = sys.argv[1]; packed = np.load(os.path.join(folder, "bsim4.want.npz")); xs, wants = packed["x"], packed["want"]; inputs, made = xs.shape[1], wants.shape[1]
cards = np.fromfile(TABLES).reshape(len(xs), -1); cu = C.CDLL("libcuda.so.1")
def ok(code, what=""):
    if code: raise SystemExit(f"cuda error {code} {what}")
t0 = time.perf_counter(); ok(cu.cuInit(0)); dev, ctx = C.c_int(), C.c_void_p(); ok(cu.cuDeviceGet(C.byref(dev), 0)); ok(cu.cuCtxCreate_v2(C.byref(ctx), 1, dev)); started = 1e3 * (time.perf_counter() - t0)
name = C.create_string_buffer(100); cu.cuDeviceGetName(name, 100, dev); arch = 90 if b"H100" in name.value else 80; mod, kernel = C.c_void_p(), C.c_void_p()
ok(cu.cuModuleLoad(C.byref(mod), os.path.join(folder, f"bsim4.sm_{arch}.cubin").encode()), "load"); ok(cu.cuModuleGetFunction(C.byref(kernel), mod, b"bsim4_transient"))
def alloc(b): p = C.c_uint64(); ok(cu.cuMemAlloc_v2(C.byref(p), C.c_size_t(b)), "alloc"); return p
def up(p, a): a = np.ascontiguousarray(a); ok(cu.cuMemcpyHtoD_v2(p, a.ctypes.data_as(C.c_void_p), C.c_size_t(a.nbytes)))
def run(args, n): ok(cu.cuLaunchKernel(kernel, (n + 127) // 128, 1, 1, 128, 1, 1, 0, None, (C.c_void_p * len(args))(*(C.cast(C.byref(a), C.c_void_p) for a in args)), None), "launch"); ok(cu.cuCtxSynchronize())
most = 163840; tab, din, dout = alloc(8 * cards.shape[1]), alloc(8 * inputs * most), alloc(8 * made * most); bad = 0
for card, x, want in zip(cards, xs, wants):
    n = x.shape[1]; up(tab, card); up(din, x); run([tab, din, dout, C.c_uint(n), C.c_uint(n)], n); got = np.empty((made, n)); ok(cu.cuMemcpyDtoH_v2(got.ctypes.data_as(C.c_void_p), dout, C.c_size_t(got.nbytes)))
    bad += int(((got.view(np.int64) != want.view(np.int64)) & ~(np.isnan(got) & np.isnan(want))).sum())
print(f"== anchor on {name.value.decode()}: init and context {started:.0f} ms; {bad} of {wants.size} values differ from the host in any bit", flush=True)
x = np.zeros((inputs, most)); x[:4] = np.random.default_rng(9).uniform(-.2, 1.4, (4, most)); x[4] = 1; up(tab, cards[0])
for n in (1024, 16384, 52116, 65536, most):
    up(din, x[:, :n]); ts = []
    for r in range(40): s = time.perf_counter(); run([tab, din, dout, C.c_uint(n), C.c_uint(n)], n); ts.append(1e6 * (time.perf_counter() - s))
    print(f"ANCHOR {n} transistors: {np.median(ts[5:]):.1f} us launch and wait", flush=True)
