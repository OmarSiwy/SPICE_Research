#!/usr/bin/env python3
"""ESpice measurements inside one Modal container (lane gpu2, round 4).

    measure.py STAGE[,STAGE...] BUDGET_S [BACKENDS]

Stages: prep (decks; CPU only), env, cal, d1k, d10k, sram, lu, lanes, slanes.
BACKENDS: "cuda,cpu" (default) or "cpu" (validation on a container without a card).
Every result is one JSON line on stdout. Nothing here changes ESpice: it runs the
binaries built from Scouren/ESpice `development` and times whole processes.
"""
import json, os, re, subprocess, sys, time, statistics

V = "/vol/gpu2"
EXE = f"{V}/bin/espice-main"
EXEI = f"{V}/bin/espice-instr"
DECKS = f"{V}/decks"
T0 = time.time()
STAGES = sys.argv[1].split(",")
BUDGET = float(sys.argv[2]) if len(sys.argv) > 2 else 500.0
BACKENDS = (sys.argv[3] if len(sys.argv) > 3 else "cuda,cpu").split(",")
TMP = "/tmp/m"
os.makedirs(TMP, exist_ok=True)


def left():
    return BUDGET - (time.time() - T0)


def out(**kw):
    print(json.dumps(kw, separators=(",", ":")), flush=True)


def sh(cmd, timeout=30):
    try:
        p = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
        return (p.stdout + p.stderr).strip()
    except Exception as e:
        return f"ERR {e}"


# ---------------------------------------------------------------- decks
BSIM4 = """.model nch NMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=0.3 K1=0.5 K2=-0.1 VSAT=1.5e5 U0=300 UA=1e-9 UB=1e-18 UC=-4.6e-11 RDSW=200 NFACTOR=1.5 VOFF=-0.1 CDSC=0 CDSCD=0)
.model pch PMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=-0.35 K1=0.5 K2=-0.1 VSAT=1.2e5 U0=100 RDSW=400)
"""


def mos(name, d, g, s, b, typ, w):
    return f"{name} {d} {g} {s} {b} {typ} W={w} L=0.1u AD=0.1p AS=0.1p PD=1.3u PS=1.3u"


def prechain(nt):
    """Pre-layout BSIM4: nt/100 parallel 50-stage inverter chains off one clock, 2 fF per stage. No extracted R or C."""
    chains = nt // 100
    L = [f"* pre-layout bsim4 chains: {chains} x 50 inverters = {nt} transistors (lane gpu2)", BSIM4.rstrip(),
         "Vdd vdd 0 DC 1.0", "Vck ck 0 PULSE(0 1.0 20p 40p 40p 600p 1.4n)"]
    for c in range(chains):
        prev = "ck"
        for s in range(50):
            y = f"c{c}s{s}"
            L.append(mos(f"Mp{c}_{s}", y, prev, "vdd", "vdd", "pch", "0.8u"))
            L.append(mos(f"Mn{c}_{s}", y, prev, "0", "0", "nch", "0.4u"))
            L.append(f"Cl{c}_{s} {y} 0 2f")
            prev = y
    L += [f".save v(c0s9) v(c0s24) v(c0s49) v(c{chains-1}s49)", ".tran 2p 1000p", ".end"]
    return "\n".join(L) + "\n"


def lanedeck(points):
    """26 devices: a 12-inverter BSIM4 chain, Vdd and Vin; `points` .step rows (NMOS width), one transient each."""
    L = [f"* lane deck: 26 devices, {points} .step points of one transient (lane gpu2)", BSIM4.rstrip(),
         ".param k=0", f".param wn='0.3e-6+k*0.4e-6/{max(points - 1, 1)}'",
         "Vdd vdd 0 DC 1.0", "Vin s0 0 PULSE(0 1.0 20p 40p 40p 600p 1.4n)"]
    for s in range(1, 13):
        L.append(f"Mp{s} s{s} s{s-1} vdd vdd pch W=0.8u L=0.1u AD=0.2p AS=0.2p PD=2.1u PS=2.1u")
        L.append(f"Mn{s} s{s} s{s-1} 0 0 nch W={{wn}} L=0.1u AD=0.1p AS=0.1p PD=1.3u PS=1.3u")
    L += [f".step param k 0 {points - 1} 1", ".save v(s6) v(s12)", ".tran 5p 1n", ".end"]
    return "\n".join(L) + "\n"


def sramlane(src, w, tstop="60p"):
    """The generated SRAM deck with `w` .step rows (Vdd moved by 0.1 mV per row) and a short transient."""
    t = open(src).read()
    assert "Vdd vdd 0 DC 1.0\n" in t and ".tran 2p 1n\n" in t
    t = t.replace("Vdd vdd 0 DC 1.0\n", ".param k=0\n.param vddv='1.0+k*1e-4'\nVdd vdd 0 DC {vddv}\n")
    step = f".step param k 0 {w - 1} 1\n" if w > 1 else ".step param k list 0\n"
    return t.replace(".tran 2p 1n\n", f"{step}.tran 2p {tstop}\n")


def prep():
    import urllib.request, tarfile, io
    os.makedirs(DECKS, exist_ok=True)
    sha = "ca18ac9d1e44132f7b25a911ba0947356a3d74a6"  # ESpice development's tests/conformance pin
    root = f"/tmp/conf"
    if not os.path.exists(f"{root}/external/spice-bench/postlayout/gen.py"):
        d = urllib.request.urlopen(f"https://github.com/OpenFAT/VAMS-Conformance-Suite/archive/{sha}.tar.gz", timeout=120).read()
        t = tarfile.open(fileobj=io.BytesIO(d))
        top = t.getnames()[0].split("/")[0]
        keep = [m for m in t.getmembers() if "/external/spice-bench/postlayout/" in m.name or "/tests/netlist/stress/" in m.name]
        t.extractall("/tmp/confx", members=keep)
        os.rename(f"/tmp/confx/{top}", root)
    for fam, model, size in (("chain", "bsim4", "1k"), ("chain", "bsim4", "10k"), ("sram", "bsim4", "1k"), ("sram", "bsim4", "10k"), ("logic", "bsim4", "1k")):
        out(gen=sh(f"python3 -I {root}/external/spice-bench/postlayout/gen.py {DECKS} {fam} {model} {size}", 120))
    sh(f"cp {root}/tests/netlist/stress/scaling_inverter_chain_4k.sp {DECKS}/chain4k_mos1.sp")
    for nt in (1000, 10000):
        open(f"{DECKS}/prechain_bsim4_{nt // 1000}k.sp", "w").write(prechain(nt))
    for n in (64, 1024, 2048, 4096, 8192):
        open(f"{DECKS}/lane_tran_{n}.sp", "w").write(lanedeck(n))
    for w in (1, 4, 16, 64, 256):
        open(f"{DECKS}/sramlane10k_{w}.sp", "w").write(sramlane(f"{DECKS}/sram_bsim4_10k.sp", w))
        open(f"{DECKS}/sramlane1k_{w}.sp", "w").write(sramlane(f"{DECKS}/sram_bsim4_1k.sp", w, "200p"))
    out(decks=sh(f"cd {DECKS} && sha256sum *.sp | cut -c1-12,65- | tr '\\n' ';'"))


# ---------------------------------------------------------------- runs
KEEP = re.compile(r"^(gpu-|timing|note:|warning:|Error|error|calibrate:|panic|thread )")


def run(exe, deck, backend, env=None, timeout=120, raw=None, extra=()):
    """One espice process, the way tools/gpu_phases.py runs it. Returns (wall s or None, kept stderr lines, rc)."""
    raw = raw or f"{TMP}/{os.path.basename(deck)}.{backend}.raw"
    argv = [exe, "--backend", backend, "--format=binary", "-b", "-r", raw, *extra, os.path.basename(deck)]
    e = dict(os.environ, XDG_CACHE_HOME="/tmp/xdg", CUDA_CACHE_PATH=f"{V}/nvcache")
    e.update(env or {})
    t = time.perf_counter()
    try:
        p = subprocess.run(argv, cwd=os.path.dirname(deck), env=e, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, [f"TIMEOUT {timeout}s"], -9
    w = time.perf_counter() - t
    lines = [l[:260] for l in (p.stderr + "\n" + p.stdout).splitlines() if KEEP.match(l)]
    if p.returncode != 0:
        lines = [l[:260] for l in (p.stderr + p.stdout).splitlines()[-6:]]
    return (w if p.returncode == 0 else None), lines, p.returncode


def plots(path):
    """ngspice-style binary raw: [(nvars, npoints, array)] per plot, real plots only."""
    import numpy as np
    b = open(path, "rb").read()
    res, at = [], 0
    while True:
        i = b.find(b"Binary:\n", at)
        if i < 0:
            break
        head = b[at:i].decode("latin1")
        nv = int(re.search(r"No\. Variables:\s*(\d+)", head).group(1))
        npt = int(re.search(r"No\. Points:\s*(\d+)", head).group(1))
        cplx = "complex" in re.search(r"Flags:\s*(.*)", head).group(1)
        start = i + 8
        size = nv * npt * (16 if cplx else 8)
        if not cplx:
            res.append((nv, npt, np.frombuffer(b, dtype="<f8", count=nv * npt, offset=start).reshape(npt, nv)))
        at = start + size
    return res


def rawcmp(a, b):
    """How two raw files differ: identical bytes, or the largest difference of the saved columns."""
    try:
        import numpy as np
        if not (os.path.exists(a) and os.path.exists(b)):
            return {"cmp": "missing"}
        if open(a, "rb").read() == open(b, "rb").read():
            return {"cmp": "bytes-identical", "bytes": os.path.getsize(a)}
        pa, pb = plots(a), plots(b)
        if len(pa) != len(pb) or not pa:
            return {"cmp": "plots-differ", "plots": [len(pa), len(pb)]}
        same_grid, worst, worst_i, npts = 0, 0.0, 0.0, [0, 0]
        for (va, na, xa), (vb, nb, xb) in zip(pa, pb):
            npts[0] += na
            npts[1] += nb
            if na == nb and np.array_equal(xa[:, 0], xb[:, 0]):
                same_grid += 1
                worst = max(worst, float(np.max(np.abs(xa[:, 1:] - xb[:, 1:]))) if va > 1 else 0.0)
            elif va == vb and va > 1 and na > 1 and nb > 1:
                for c in range(1, va):
                    worst_i = max(worst_i, float(np.max(np.abs(xa[:, c] - np.interp(xa[:, 0], xb[:, 0], xb[:, c])))))
        return {"cmp": "differ", "plots": len(pa), "same_grid_plots": same_grid, "points": npts,
                "max_abs_same_grid": worst, "max_abs_interp": worst_i}
    except Exception as e:
        return {"cmp": f"ERR {type(e).__name__} {e}"[:200]}


def deck_runs(name, reps, stats=True, timeout=150, env=None, tag="", exe=None, cpu_reps=None, extra_cuda_env=None, timing=True):
    """Walls per backend, the stats lines of one more cuda run, and the raw comparison."""
    exe = exe or EXE
    deck = f"{DECKS}/{name}.sp"
    rec = {"deck": name + tag, "wall": {}, "med": {}}
    name_f = name + tag.replace("/", "_")
    for be in BACKENDS:
        n = reps if be != "cpu" or cpu_reps is None else cpu_reps
        ws = []
        for r in range(n):
            if left() < 15:
                rec["cut"] = "budget"
                break
            e = dict(env or {})
            if be != "cpu" and extra_cuda_env:
                e.update(extra_cuda_env)
            w, lines, rc = run(exe, deck, be, e, min(timeout, max(10, left() - 5)), raw=f"{TMP}/{name_f}.{be}.{min(r, 1)}.raw")
            if w is None:
                rec.setdefault("fail", {})[be] = lines[-4:]
                break
            ws.append(round(w, 3))
        rec["wall"][be] = ws
        if ws:
            rec["med"][be] = round(statistics.median(ws), 3)
    if "cuda" in rec["med"] and "cpu" in rec["med"]:
        rec["cpu_over_cuda"] = round(rec["med"]["cpu"] / rec["med"]["cuda"], 3)
        rec["cuda_vs_cpu"] = rawcmp(f"{TMP}/{name_f}.cuda.0.raw", f"{TMP}/{name_f}.cpu.0.raw")
        if len(rec["wall"]["cuda"]) > 1:
            rec["cuda_vs_cuda"] = rawcmp(f"{TMP}/{name_f}.cuda.0.raw", f"{TMP}/{name_f}.cuda.1.raw")["cmp"]
    if len(rec["wall"].get("cpu", [])) > 1:
        rec["cpu_vs_cpu"] = rawcmp(f"{TMP}/{name_f}.cpu.0.raw", f"{TMP}/{name_f}.cpu.1.raw")["cmp"]
    out(**rec)
    if stats and left() > 20:
        for be in BACKENDS:
            e = dict(env or {})
            if be != "cpu":
                e.update(extra_cuda_env or {})
                e["ESPICE_GPU_STATS"] = "1"
            if be == "cpu" and not timing:
                continue
            w, lines, rc = run(exe, deck, be, e, min(timeout, max(10, left() - 5)), raw=f"{TMP}/stats.raw", extra=(("--timing-in-depth",) if timing else ()))
            g = [l for l in lines if not l.startswith("timing")]
            nw = [l for l in lines if l.startswith("timing") and "newton:" in l]
            laps = [l for l in lines if l.startswith("timing") and "newton:" not in l and "checkpoint" not in l and "attempt=" not in l]
            out(deck=name + tag, stats=be, wall=w and round(w, 3), lines=g[:24] + nw[:4] + laps[:14])


def phases(name, timeout=120, env=None):
    if "cuda" not in BACKENDS or left() < 20:
        return
    e = dict(env or {}, ESPICE_GPU_STATS="phases")
    w, lines, rc = run(EXE, f"{DECKS}/{name}.sp", "cuda", e, min(timeout, max(10, left() - 5)), raw=f"{TMP}/ph.raw")
    out(deck=name, phases=w and round(w, 3), lines=[l for l in lines if l.startswith("gpu-") and "colours" not in l][:30])


# ---------------------------------------------------------------- stages
def env():
    out(env={"gpu": sh("nvidia-smi --query-gpu=name,driver_version,memory.total,uuid --format=csv,noheader"),
             "cuda": sh("nvidia-smi | grep -o 'CUDA Version: [0-9.]*'"),
             "cpu": sh("lscpu | grep -E 'Model name|^CPU\\(s\\)|Thread|Core|Socket|MHz' | tr -s ' ' | tr '\\n' ';'"),
             "nproc": sh("nproc"), "mem_gb": sh("free -g | awk 'NR==2{print $2}'"),
             "sys_nvidia": sh("cat /sys/module/nvidia/version 2>&1 | head -1"),
             "proc_gpus": sh("ls /proc/driver/nvidia/gpus 2>&1 | head -3"),
             "espice": sh(f"{EXE} --version 2>&1 | head -3"), "kernel": sh("uname -r")})


def cal():
    args = [EXE, "calibrate", "--compile-all"]
    if not os.path.exists("/etc/machine-id"):
        open("/etc/machine-id", "w").write("67707532" * 4 + "\n")
        out(cal_note2="no /etc/machine-id in this container: a fixed one written so the calibration file has a name")
    if not os.path.exists("/sys/module/nvidia/version") or "No such" in sh("ls /proc/driver/nvidia/gpus 2>&1"):
        drv, uuid = [x.strip() for x in sh("nvidia-smi --query-gpu=driver_version,uuid --format=csv,noheader").splitlines()[0].split(",")]
        os.makedirs("/tmp/fakesys/sys/module/nvidia", exist_ok=True)
        os.makedirs("/tmp/fakesys/proc/driver/nvidia/gpus/0000:00:00.0", exist_ok=True)
        open("/tmp/fakesys/sys/module/nvidia/version", "w").write(drv + "\n")
        open("/tmp/fakesys/proc/driver/nvidia/gpus/0000:00:00.0/information", "w").write(f"Model: \t\t card\nGPU UUID: \t {uuid}\n")
        args.append("--sys-root=/tmp/fakesys")
        out(cal_note="no /sys/module/nvidia or /proc/driver/nvidia in this container: identity rows supplied from nvidia-smi through --sys-root")
    first_wall = 0.0
    for rep in range(2):
        if left() < 40 or first_wall > 40:
            break
        e = dict(os.environ, XDG_CACHE_HOME=f"/tmp/xdg", CUDA_CACHE_PATH=f"{V}/nvcache")
        t = time.perf_counter()
        try:
            p = subprocess.run(args, env=e, capture_output=True, text=True, timeout=min(240, left() - 10))
            log, rc = (p.stderr + p.stdout).splitlines(), p.returncode
        except subprocess.TimeoutExpired as x:
            log, rc = ((x.stderr or b"").decode("latin1") if isinstance(x.stderr, bytes) else (x.stderr or "")).splitlines() + ["TIMEOUT"], -9
        out(calibrate=rep, rc=rc, wall=round(time.perf_counter() - t, 2), log=[l[:300] for l in log][:70])
        if rc != 0:
            break
        first_wall = time.perf_counter() - t
        f = sh("find /tmp/xdg -type f | head -5").splitlines()
        for path in f:
            if rep == 0 or "machine" in path or "calib" in path:
                txt = open(path, errors="replace").read()
                if rep == 0:
                    os.makedirs(f"{V}/out", exist_ok=True)
                    open(f"{V}/out/{os.path.basename(path)}.{int(T0)}", "w").write(txt)
                out(file=path, rep=rep, text=[l for l in txt.splitlines() if not l.startswith("#")][:90])


def main():
    out(start=time.strftime("%FT%TZ", time.gmtime()), stages=STAGES, budget=BUDGET, backends=BACKENDS)
    for st in STAGES:
        if left() < 15:
            out(skipped=st, why="budget")
            continue
        if st == "prep":
            prep()
        elif st == "env":
            env()
        elif st == "cal":
            cal()
        elif st == "d1k":
            deck_runs("prechain_bsim4_1k", 3)
            deck_runs("chain_bsim4_1k", 3)
            deck_runs("sram_bsim4_1k", 3, stats=False)
        elif st == "d10k":
            deck_runs("prechain_bsim4_10k", 3, cpu_reps=2)
            deck_runs("chain_bsim4_10k", 3, cpu_reps=2, stats=False)
        elif st == "sram":
            deck_runs("sram_bsim4_10k", 3, cpu_reps=1, timeout=200)
            deck_runs("sram_bsim4_10k", 2, cpu_reps=0, stats=False, tag="/host-lu", extra_cuda_env={"ESPICE_GPU_LU": "0"}, timeout=200)
        elif st == "lu":
            for name, n in (("sram_bsim4_10k", "24"), ("sram_bsim4_1k", "24"), ("logic_bsim4_1k", "24"), ("prechain_bsim4_10k", "12")):
                if left() < 25 or "cuda" not in BACKENDS:
                    break
                e = {"ESPICE_GPU_LU": "1", "ESPICE_GPU_LU_BENCH": n, "ESPICE_GPU_LU_THREADS": "8", "ESPICE_GPU_STATS": "1"}
                w, lines, rc = run(EXEI, f"{DECKS}/{name}.sp", "cuda", e, min(150, left() - 5), raw=f"{TMP}/lu.raw")
                out(deck=name, lu_bench=w and round(w, 3), rc=rc, lines=[l for l in lines if "lu" in l or rc != 0][:10])
        elif st == "lanes":
            for n, reps, cpu_reps in ((1024, 3, 2), (8192, 3, 2), (4096, 2, 1), (2048, 2, 1)):
                deck_runs(f"lane_tran_{n}", reps, cpu_reps=cpu_reps, stats=(n in (1024, 8192)), timeout=150, timing=False)
                phases(f"lane_tran_{n}")
        elif st == "lph":
            for n in (8192, 4096, 2048, 1024):
                phases(f"lane_tran_{n}")
        elif st == "x1k":
            deck_runs("logic_bsim4_1k", 3)
            deck_runs("chain4k_mos1", 2, cpu_reps=2, stats=False)
        elif st == "slanes":
            for size, ws in (("1k", (1, 4, 16, 64, 256)), ("10k", (1, 4, 16, 64, 256))):
                for w in ws:
                    if left() < 30:
                        break
                    deck_runs(f"sramlane{size}_{w}", 1, cpu_reps=(1 if w <= 16 else 0), stats=False, timeout=100)
                    phases(f"sramlane{size}_{w}", timeout=100)
        else:
            out(unknown=st)
    out(end=round(time.time() - T0, 1))


if __name__ == "__main__":
    main()
