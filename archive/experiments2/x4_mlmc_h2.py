"""X4: an ensemble estimator that fuses round-1 A4 (shared factor) and A5 (linear control variate) by multilevel Monte Carlo
over the NEWTON-ITERATION index, then re-costs the stack for a full-rate-FP64 card with ESpice's own roofline constants.
Level l of a lane = its state after l chord iterations with the NOMINAL factor (one residual-only device pass + one
multi-right-hand-side triangular solve each). Level 0 is the nominal point; the linear sensitivity model is the control
variate of level 1. Telescoping: E[y] = y0 + E[y_1 - y_lin] + sum_{l>=2} E[y_l - y_{l-1}].
Same ensemble as round 1 (20,000 lanes, DC of the shared example, 6 parameters).  Run: python3 -I x4_mlmc_h2.py
"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from shared import P0, evaluate, dc_newton

rng = np.random.default_rng(1); M = 20000
names = ['vth', 'k', 'bf', 'RD', 'RE', 'RL']
sig = np.array([10e-3, 0.02 * P0['k'], 0.10 * P0['bf'], 0.01 * P0['RD'], 0.01 * P0['RE'], 0.01 * P0['RL']])
x0, _ = dc_newton(1.0, P0); f0, _, G0, _, _ = evaluate(x0, 1.0, P0); Jinv = np.linalg.inv(G0[0])
dP = rng.standard_normal((M, 6)) * sig
p = {k: (np.full(M, v) if k in names else v) for k, v in P0.items()}
for j, nm in enumerate(names): p[nm] = p[nm] + dP[:, j]
# linear model from one adjoint-equivalent solve (central differences of F wrt p at x0, as round 1)
sens = np.zeros(6)
for j, nm in enumerate(names):
    d = 1e-6 * abs(P0[nm]); pp = dict(P0); pm = dict(P0); pp[nm] += d; pm[nm] -= d
    sens[j] = (-Jinv @ ((evaluate(x0, 1.0, pp)[0][0] - evaluate(x0, 1.0, pm)[0][0]) / (2 * d)))[2]
ylin = x0[0, 2] + dP @ sens
# reference: per-lane Newton, tight
x = np.tile(x0, (M, 1)); itsN = np.zeros(M, int); act = np.ones(M, bool)
for it in range(50):
    f, _, G, _, _ = evaluate(x, 1.0, p); dx = np.linalg.solve(G, -f[..., None])[..., 0]
    x[act] += dx[act]; itsN[act] += 1; act &= np.max(np.abs(dx), axis=1) > 1e-12
    if not act.any(): break
y_inf = x[:, 2].copy()
# chord levels with the nominal factor
L = 8; ys = [np.full(M, x0[0, 2])]; xc = np.tile(x0, (M, 1)); dxn = []
for l in range(1, L + 1):
    f, _, _, _, _ = evaluate(xc, 1.0, p); dx = -(f @ Jinv.T); xc = xc + dx; ys.append(xc[:, 2].copy()); dxn.append(np.max(np.abs(dx), axis=1))
rho = np.median(dxn[3] / dxn[2])
print(f'ensemble: M={M}, std(y)={y_inf.std(ddof=1)*1e3:.2f} mV, per-lane Newton its mean {itsN.mean():.2f}; chord contraction (median) rho={rho:.3f}')
print('\nlevel differences (mean estimator):')
print(f'{"level":>28s} {"std of difference":>18s} {"|mean|":>10s} {"cost C_l (chord its)":>22s} {"bias left |E[y_inf-y_l]|":>26s}')
D = [ys[1] - ylin] + [ys[l] - ys[l - 1] for l in range(2, L + 1)]
V = np.array([d.var(ddof=1) for d in D]); C = np.arange(1, L + 1, dtype=float)
for l in range(L):
    nm = 'y_1 - y_lin (control variate)' if l == 0 else f'y_{l+1} - y_{l}'
    print(f'{nm:>28s} {np.sqrt(V[l]):18.3e} {abs(D[l].mean()):10.2e} {C[l]:22.0f} {abs((y_inf - ys[l + 1]).mean()):26.2e}')
def mlmc_cost(V, C, Lmax):   # cost x eps^2 at the optimal allocation N_l ~ sqrt(V_l / C_l)
    return float(np.sum(np.sqrt(V[:Lmax] * C[:Lmax])) ** 2)
Vy = y_inf.var(ddof=1); Ve = (y_inf - ylin).var(ddof=1); kN = itsN.mean()
# chord-to-convergence iterations (rate-aware test as round 1): count until rho/(1-rho)*|dx| < 1e-9
conv = np.full(M, L, float)
for l in range(L - 1, 0, -1): conv[(rho / (1 - rho)) * dxn[l] < 1e-9] = l + 1
kC = conv.mean()
print(f'\ncost x eps^2 for the MEAN of vo, in units of (one residual pass + one solve with a shared factor); per-lane Newton its are also charged a refactor')
rows = [('plain MC, per-lane Newton', Vy * kN, True), ('A5: control variate, per-lane Newton', Ve * kN, True),
        ('A5 + A4: control variate, chord to convergence', Ve * kC, False)]
for Lmax in (2, 3, 4, 6):
    bias = abs((y_inf - ys[Lmax]).mean())
    rows.append((f'B4: iteration-level MLMC, L={Lmax} (bias {bias:.1e} V)', mlmc_cost(V, C, Lmax), False))
base = rows[0][1]
for nm, c, refac in rows: print(f'  {nm:58s} {c:.3e}   {base / c:9.1f}x fewer passes than plain MC {"(each pass also refactors)" if refac else "(no refactor at all)"}')
Lmax = 4; N = np.sqrt(V[:Lmax] / C[:Lmax]); N = N / N[0]
print(f'  optimal allocation for L=4, lanes at level l relative to level 1: {np.round(N, 5)};  mean chord iterations per lane-sample = {np.sum(N * C[:Lmax]) / N[0]:.3f}')
print(f'  (chord to convergence needs {kC:.2f} iterations per lane; MLMC spends {np.sum(N * C[:Lmax]):.2f} per level-1 lane)')
# same for the second moment (sigma): Q = (y - y0)^2, control variate (y_lin - y0)^2 with known mean s' Sigma s
y0 = x0[0, 2]; Q = [(ys[l] - y0) ** 2 for l in range(L + 1)]; Qlin = (ylin - y0) ** 2; Qinf = (y_inf - y0) ** 2
DQ = [Q[1] - Qlin] + [Q[l] - Q[l - 1] for l in range(2, L + 1)]; VQ = np.array([d.var(ddof=1) for d in DQ])
print(f'\nsecond moment (for sigma): plain MC {Qinf.var(ddof=1) * kN:.3e}; CV + per-lane Newton {(Qinf - Qlin).var(ddof=1) * kN:.3e}; MLMC L=4 {mlmc_cost(VQ, C, 4):.3e} '
      f'-> {Qinf.var(ddof=1) * kN / mlmc_cost(VQ, C, 4):.0f}x fewer passes; bias {abs((Qinf - Q[4]).mean()):.1e} V^2 against E[Q]={Qinf.mean():.3e}')

# ---------------- re-costing with ESpice constants (ARGUED: model arithmetic, nothing here is timed) ----------------
print('\n--- re-cost per ensemble sample for a thick deck (logic_bsim4_10k class), ESpice constants; argued, not measured ---')
F, S = 155.7e6, 1.68e6                 # multiply-subtract pairs per refactor and per solve pair (10-device-lu-chain.md, 05-levers-gpu.md G9)
inst = 10688; fl_full, fl_val = 11382, 4231    # BSIM4 flops per evaluation, all lanes / value path only (12-math, quoted in 14-precision.md)
for nm, pairs_own, pairs_shared, flops in (('H2 A100 (FP64 9.7 TFLOP/s; unfused pairs 2.425e12/s; own-factor lanes L2-bound 5.6e11/s)', 5.6e11, 2.425e12, 4.85e12),
                                           ('H2 H100 SXM (FP64 34 TFLOP/s datasheet; same model scaled x3.5; L2 rate unverified)', 5.6e11 * 3.5, 2.425e12 * 3.5, 17e12),
                                           ('H0 8 P-cores (host LU 0.4-0.8 ns per pair -> 1.7e9/s per core x 8; FP64 576 GFLOP/s nominal)', 1.7e9 * 8, 1.7e9 * 8, 288e9)):
    e_full = inst * fl_full / flops; e_res = inst * fl_val / flops
    t_newton = kN * (e_full + (F + S) / pairs_own); t_chord = kC * (e_res + S / pairs_shared); t_mlmc = (np.sum(N * C[:Lmax]) / N.sum()) * (e_res + S / pairs_shared)
    print(f'  {nm}\n     per-lane Newton {t_newton*1e6:9.1f} us/sample | shared-factor chord {t_chord*1e6:8.1f} us/sample ({t_newton/t_chord:5.1f}x) | MLMC mean pass {t_mlmc*1e6:7.1f} us per lane-sample')
print('  sample-count factors multiply on top: control variate x', f'{Vy/Ve:.0f}', '(mean), importance sampling x~120 (3-sigma tail, round 1)')

print('\n--- ParaDiag / time-lane re-cost for H2 (ARGUED): chain-bound device LU means W time-lanes ride one chain until FP64 work = chain time ---')
for deck, Wfree in (('logic_bsim4_10k', 55), ('sram_bsim4_10k', 263)):
    for case, g, k in (('linear window', 3, 1.3), ('mildly nonlinear (0.1 V tone, round-1 toy g at Nt~100-256)', 15, 4.0), ('transistor cuts off in the window (round-1 toy)', 319, 4.4)):
        c = 2.0   # complex shifted systems: about twice the bytes and flops per lane on the same chain
        sp_ = Wfree * k / (g * c)
        print(f'  {deck:16s} W={Wfree:3d} free lanes, {case:58s}: sequential {Wfree*k:6.0f} LU calls vs {g*c:5.0f} batched calls -> {sp_:5.2f}x')
print('  H1 (4060): the refactor is arithmetic-bound at ONE lane (3.0 ms of FP64 on logic), so there are no free lanes: the round-1 verdict stands there.')
