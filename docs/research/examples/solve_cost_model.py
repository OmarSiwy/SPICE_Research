"""The one cost equation: T = steps * (S + iterations * (evaluations * ns / workers + A + F + barriers)).
Fed with the counts and costs the reports measured, it reproduces two of their totals and shows which factor
each lever attacks on a quiet and on a busy case. It is a model: no cache, no clock drop, no set-up.
Topic: 01-cost-model.md. Sources: r5/small (floor), r5/check sections 1 and 7, vs-ngspice section 8.
Command: python3 -I solve_cost_model.py"""

def run_ms(steps, iters, evals, ns, assemble_us, solve_us, step_us, workers=1, barrier_us=0.0, test_ns=0.0, devices=0):
    """evals: all evaluations of the run; the replay test costs test_ns a device and iteration."""
    ev = evals * ns * 1e-6 / workers + test_ns * devices * iters * 1e-6 / workers
    around = iters * (assemble_us + solve_us) * 1e-3 + steps * step_us * 1e-3
    meet = 2 * barrier_us * iters * 1e-3 if workers > 1 else 0.0
    return ev + around + meet

# tran_chain_100: 231 steps, 589 iterations, 100 transistors (r5/small section 1: per-run ms turned into us an iteration)
quiet = dict(steps=231, iters=589, assemble_us=0.14e3 / 589, solve_us=0.19e3 / 589, step_us=0.18e3 / 231)
full, awake = 589 * 100, 16904                              # r5/small section 2: 16,904 evaluations left under replay
vera = run_ms(evals=full, ns=41.6e6 / full, **quiet)        # 41.6 ms of evaluation, all devices, width 1
replay = run_ms(evals=awake, ns=740, **quiet)
print(f"quiet, model alone (VerA's code)      {vera:6.1f} ms   (prototype 42.0)")
print(f"quiet, + replay                       {replay:6.1f} ms   (prototype 13.4)")
assert abs(vera - 42.0) < 0.5 and abs(replay - 13.4) < 0.7
both = run_ms(evals=awake, ns=95, **quiet)                  # r5/check section 7: 95 ns with gather and scatter
kernel = run_ms(evals=full, ns=86, **quiet)
print(f"quiet, kernel without replay          {kernel:6.1f} ms   (check: 5.6)")
print(f"quiet, kernel + replay, one core      {both:6.1f} ms   (check: 1.72, evaluation and test only)")
assert 4.5 < kernel < 6.5 and 1.4 < both < 2.6

# logic_1k: 422 attempts, 1,185 iterations, 1,046 transistors; around-the-model costs scaled from the quiet case by devices
n = 1046; k = n / 100
busy = dict(steps=422, iters=1185, assemble_us=quiet["assemble_us"] * k, solve_us=quiet["solve_us"] * k, step_us=quiet["step_us"] * k)
rows = [("kernel", 1.0, 1), ("kernel + replay (half awake)", 0.5, 1), ("the same, 16 workers", 0.5, 16)]
last = None
for name, share, w in rows:
    t = run_ms(evals=1185 * n * share, ns=95, workers=w, barrier_us=0.9, test_ns=9 if share < 1 else 0, devices=n, **busy)
    print(f"busy logic_1k, {name:30s} {t:6.1f} ms")
    assert last is None or t < last
    last = t

# The sequential floor: ngspice's rule needs two iterates a step, so a one-step-at-a-time loop cannot go under it.
floor = 2 * 231
print(f"dependent iterations: {quiet['iters']} today, floor {floor}; at best {quiet['iters'] / floor:.2f}x from iteration tricks")
assert quiet["iters"] / floor < 1.3

# Where can a window of W steps beat threads inside one step? Gains in rounds are the TOY's (r5/window, 20 busy paths);
# factor and solve times are r5/solver's or scaled from them. A guess to aim the study with, not a result; no replay.
def threads_us(n, factor, solve, assemble, p): return min(n * 0.087 + factor + solve + assemble, (n * 0.087 + assemble) / p + factor + solve + 1.8)
def window_us(n, factor, solve, assemble, p, W): return W * (n * 0.087 + assemble) / p + max(1, W / p) * factor + 1.8 + W * solve
GAIN = {4: 3.6, 8: 6.3, 16: 10.8}
for name, n, iters, costs in (("logic_100", 98, 1110, (0.5, 0.25, 0.3)), ("logic_1k", 1046, 1185, (3.0, 1.4, 2.5)),
                              ("tran_post_200", 200, 476, (3.4, 2.7, 0.6))):
    for p in (16, 64):
        inside = iters * threads_us(n, *costs, p) * 1e-3
        ms, W = min((iters / GAIN[W] * window_us(n, *costs, p, W) * 1e-3, W) for W in GAIN)
        print(f"{name:14s} {p:2d} cores: threads inside a step {inside:5.2f} ms, window of {W:2d} {ms:5.2f} ms ({inside / ms:.1f}x)")
        assert ms > iters * costs[1] * 1e-3                  # the sweep is the floor: every solve stays sequential
