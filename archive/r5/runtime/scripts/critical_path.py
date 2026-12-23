"""Critical path of the 13 cases on 16 cores: task graph of the Newton loop from the real circuits, list-scheduled
with a delay on every edge that crosses workers. One "synchronisation" of s us is a full barrier (arrive + release),
so one cross-worker edge costs s/2. Costs: r2's 1-worker regions (EPYC 9654), read from the case files; planned
fixes as FIDELITY.md section 2 states them. usage: critical_path.py  -> out/critical_path.json and tables."""
import sys, os, json, heapq
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from graph import *
ROOT = "/home/claude/work/circuit-core/research/multicore/runs/run-2/cases/"
SYNC = (0, 0.5, 1, 2, 5); P = 16
def rec(c): return json.load(open(ROOT + c + ".json"))
def reg(c):
    d = rec(c); return {k: (v[0], v[1], v[2] / 1e3) for k, v in d["probe"]["1"]["regions"].items()}   # calls, items, us
def ng(c, t="16"): return rec(c)["ngspice_omp"][t]["analysis_s"]["median"] * 1e6

# ---- list scheduling ----
class Dag:
    def __init__(s): s.w = []; s.pred = []; s.succ = []; s.span = []
    def add(s, w, pred, span=None):
        i = len(s.w); s.w.append(w); s.span.append(w if span is None else span); p = sorted(set(pred)); s.pred.append(p); s.succ.append([])
        for q in p: s.succ[q].append(i)
        return i
    def longest(s):
        f = [0.0] * len(s.w)
        for i in range(len(s.w)): f[i] = s.span[i] + max((f[q] for q in s.pred[i]), default=0.0)
        return f
    def schedule(s, p, lat):
        n = len(s.w); bl = [0.0] * n
        for i in range(n - 1, -1, -1): bl[i] = s.w[i] + max((bl[j] for j in s.succ[i]), default=0.0)
        left = [len(q) for q in s.pred]; ready = [(-bl[i], i) for i in range(n) if left[i] == 0]; heapq.heapify(ready)
        free = [0.0] * p; fin = [0.0] * n; on = [0] * n
        while ready:
            _, i = heapq.heappop(ready); best = None
            # data-ready time per worker: latest pred, +lat unless it is the same worker
            for w in range(p):
                t = free[w]
                for q in s.pred[i]:
                    a = fin[q] + (0 if on[q] == w else lat)
                    if a > t: t = a
                if best is None or t < best[0] - 1e-12: best = (t, w)
            t, w = best; fin[i] = t + s.w[i]; on[i] = w; free[w] = fin[i]
            for j in s.succ[i]:
                left[j] -= 1
                if left[j] == 0: heapq.heappush(ready, (-bl[j], j))
        return fin

# ---- factor tasks: subtrees below tau, then runs of columns; wide fronts split by panel ----
def factor_tasks(n, parent, kids, fc, sc, row, tau):
    sub = [0.0] * n
    for k in range(n): sub[k] += fc[k] + sc[k] + row   # rows' other work travels with the task
    tot = sub[:]
    for k in range(n):
        if parent[k] >= 0: tot[parent[k]] += tot[k]
    task = [-1] * n; tasks = []   # (columns)
    for k in range(n - 1, -1, -1):
        p = parent[k]
        if p >= 0 and tot[p] <= tau: task[k] = task[p]; tasks[task[k]].append(k); continue
        if p >= 0 and tot[k] > tau and tot[p] > tau and len(kids[p]) == 1 and sum(sub[j] for j in tasks[task[p]]) + sub[k] <= tau:
            task[k] = task[p]; tasks[task[k]].append(k); continue
        task[k] = len(tasks); tasks.append([k])
    return task, tasks

def build(name, order_name, e, asm, fmodel, smodel, conv, step_cost, iters, g, tau_div=8, spec=False, caps=True, fine=8):
    """e us an instance; asm, conv, step_cost us an iteration (or step) over all rows; iters: iterations of each step."""
    n, dev, adj = circuit(name)
    if caps and name.startswith("op"):
        d = cmp.CASES[name](); fixed = {"0"} | {p if q == "0" else q for _, p, q, _, _ in d.sources}
        idx = {x: i for i, x in enumerate([x for x in d.nodes if x not in fixed])}
        for a, b, _ in d.capacitors:
            if a in idx and b in idx: adj[idx[a]].add(idx[b]); adj[idx[b]].add(idx[a])
    order = (min_degree if order_name == "MD" else metis)(n, adj)
    pos, parent, kids, cnt = symbolic(n, adj, order)
    fc = [fmodel(c) for c in cnt]; sc = [smodel(c) for c in cnt]; row = (asm + conv + step_cost / np.mean(iters)) / n
    tau = (sum(fc) + sum(sc) + n * row) / (P * tau_div)
    task, tasks = factor_tasks(n, parent, kids, fc, sc, row, tau)
    nt = len(tasks)
    fw = [sum(fc[k] + 0.4 * sc[k] for k in t) for t in tasks]
    bw = [sum(0.6 * sc[k] for k in t) for t in tasks]
    rows = [len(t) / n for t in tasks]   # assembly, converge and step work: any worker, any order
    up = [-1] * nt
    for t, cols in enumerate(tasks):
        r = max(cols); up[t] = task[parent[r]] if parent[r] >= 0 else -1
    big = [max(cnt[k] for k in cols) for cols in tasks]
    # devices to the factor task of their first-eliminated node, then chunks of at most g instances
    rank = {t: r for r, t in enumerate(sorted(range(nt), key=lambda t: max(tasks[t])))}
    byhome = sorted(range(len(dev)), key=lambda i: min(((rank[task[pos[t]]], pos[t]) for t in dev[i]), default=(0, 0)))
    limit = max(g, -(-len(dev) // (P * fine)) // g * g)
    chunks = [byhome[a:a + limit] for a in range(0, len(byhome), limit)]
    touch = [sorted({task[pos[t]] for i in c for t in dev[i]}) for c in chunks]
    topo = sorted(range(nt), key=lambda t: max(tasks[t]))
    D = Dag(); T1 = 0.0; prev_x = None; decide = None; marks = []; before = [-1] * nt
    ew = [e * (g * -(-len(c) // g)) if g > 1 else e * len(c) for c in chunks]; espan = e * g
    for its in iters:
        for _ in range(its):
            E = [D.add(ew[c], ([decide] if decide is not None and not spec else []) + ([prev_x[t] for t in touch[c]] if prev_x else []), espan) for c in range(len(chunks))]
            need = [[] for _ in range(nt)]
            for c, ts in enumerate(touch):
                for t in ts: need[t].append(E[c])
            F = [None] * nt; childs = [[] for _ in range(nt)]
            for t in topo:
                if up[t] >= 0: childs[up[t]].append(t)
            A = [D.add(asm * rows[t], need[t], asm / n) for t in range(nt)]
            for t in topo:
                pre = [A[t]] + [F[c] for c in childs[t]]
                w = fw[t]
                if big[t] >= 64 and w > 4 * tau / 4:   # a front: panels of 32, trailing updates tiled
                    m = max(1, (big[t] + 31) // 32); pan = max(1, -(-len(tasks[t]) // 32)); x = pre
                    for q in range(pan):
                        pw = w / pan; pp = D.add(pw * 0.25, x); mm = max(1, m - q)
                        x = [D.add(pw * 0.75 / mm, [pp]) for _ in range(mm)]
                    F[t] = D.add(0.0, x)
                else: F[t] = D.add(w, pre)
            B = [None] * nt
            for t in reversed(topo): B[t] = D.add(bw[t], [F[t]] if up[t] < 0 else [B[up[t]]])
            C = [D.add(conv * rows[t], [B[t]], conv / n) for t in range(nt)]
            decide = D.add(0.05, C); prev_x = B
        S = [D.add(step_cost * rows[t], [decide, B[t]], step_cost / n) for t in range(nt)]
        decide = D.add(0.1, S); prev_x = S; marks.append(decide)
    return D, marks, dict(n=n, pairs=sum(c * c for c in cnt), nnzL=sum(cnt), front=max(cnt), tasks=nt, chunks=len(chunks), factor_us=sum(fc), solve_us=sum(sc), eval_us=sum(ew))

def period(D, marks):
    """Per-step steady state: serial work, critical path, and the schedule's time on 16 workers at each s."""
    k = len(marks); a, b = marks[0], marks[-1]
    T1 = sum(D.w[a + 1:b + 1]) / (k - 1); f = D.longest(); inf = (f[b] - f[a]) / (k - 1); out = {}
    for s in SYNC:
        best = T1; bp = 1
        for p in ((2, 4, 8, 16)):
            fin = D.schedule(p, s / 2); t = (fin[b] - fin[a]) / (k - 1)
            if t < best: best, bp = t, p
        out[s] = (best, bp)
    return T1, inf, out

# ---- the cases ----
def thin(scale):  # us a column from its off-diagonal count; MD's 1-entry columns match r2 (20 to 26 ns)
    return lambda c: scale * (0.014 + 0.004 * c + (0.002 if c < 16 else 0.00025) * c * c)
def solve_model(scale): return lambda c: scale * (0.007 + 0.008 * c)

TRAN = {"tran_chain_100": (100, 589), "tran_chain_1k": (1000, 589), "tran_chain_10k": (10000, 589), "tran_post_200": (200, 476), "tran_post_2k": (2000, 476)}

def op_part(n, s, vera, e_dc=1.56):
    """P4: 5 evaluations an instance in stage order (2 instances a wave), 4 whole-circuit ones; W7 and W11 applied."""
    ev = e_dc * 0.62 * (0.45 if vera else 1.0)
    wave = min(2 * ev, ev + s) if not vera else min(2 * ev, ev + s)
    seq = 5 * (n / 2) * (wave + 0.35)      # 0.35 us a block solve and bookkeeping (r2: solve 0.19 a call, assemble)
    par = 4 * (min(n * ev, (-(-n // P)) * ev + s) + 0.0)
    return seq, par

def main():
    out = {}
    print("| Case (one Newton iteration, steady state) | plan | order | pairs | serial us | critical path us | max speedup inf cores | at 16: s=0 | 0.5 | 1 | 2 | 5 |"); print("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for name, (nd, its) in TRAN.items():
        r = reg(name); it = r["factor"][0]; steps = 231
        chain_op = {100: "op_chain_100", 1000: "op_chain_1k", 10000: "op_chain_10k"}.get(nd)
        op_items = 9 * nd; e = (r["evaluate"][2] - op_items * 1.56) / (r["evaluate"][1] - op_items)
        asm = r["assemble"][2] / it; conv = 0.1 * r["converge"][2] / it
        stepc = (r["step_control"][2] + r["commit_snapshot"][2] + r["output"][2] + r["stamp_linear"][2]) / steps
        pat = [3, 2, 3, 2, 3, 2] if its == 589 else [2] * 5
        fixed = r["symbolic"][2] * 0.33 + r["plan"][2] + r["schedule"][2]
        for vera in (False, True):
            for o in ("MD", "ND"):
                D, marks, info = build(name, o, e * (0.45 if vera else 1), asm, thin(0.5), solve_model(0.7), conv, stepc, pat, 8 if vera else 1)
                # marks after steps of 3,2,3,2,3,2: average over an even number of steps
                if its == 589: marks = [marks[0], marks[2], marks[4]]; per = 5 / 589 * 1.0
                T1, inf, sch = period(D, marks)
                k = 5.0 if its == 589 else 2.0     # iterations between marks
                seqpar = {s: op_part(nd, s, vera) for s in SYNC}
                total = {s: fixed + sum(seqpar[s]) + sch[s][0] / k * its for s in SYNC}
                serial = fixed + op_part(nd, 1e9, vera)[0] + 4 * nd * 1.56 * .62 * (0.45 if vera else 1) + T1 / k * its
                out[f"{name}/{'W11' if vera else 'core'}/{o}"] = dict(info=info, e=e, T1=T1 / k, inf=inf / k, sched={s: (sch[s][0] / k, sch[s][1]) for s in SYNC}, fixed=fixed, op=seqpar, total=total, serial=serial, ng16=ng(name))
                print(f"| `{name}` | {'core+W11' if vera else 'core'} | {o} | {info['pairs']:,} | {T1/k:,.1f} | {inf/k:,.1f} | {T1/inf:,.0f} | " + " | ".join(f"{T1/sch[s][0]:.1f} ({sch[s][1]})" for s in SYNC) + " |", flush=True)
    json.dump(out, open("/home/claude/work/r5/runtime/out/critical_tran.json", "w"), indent=1)
    print("\n| Case (whole run) | plan | order | ngspice 16t ms | serial ms | fixed + OP ms at s=1 | ratio s=0 | 0.5 | 1 | 2 | 5 |"); print("|---|---|---|---|---|---|---|---|---|---|---|")
    for k, v in out.items():
        c, p, o = k.split("/"); print(f"| `{c}` | {p} | {o} | {v['ng16']/1e3:.1f} | {v['serial']/1e3:.1f} | {(v['fixed']+sum(v['op'][1]))/1e3:.2f} | " + " | ".join(f"{v['ng16']/v['total'][s]:.1f}" for s in SYNC) + " |")
if __name__ == "__main__": main()
