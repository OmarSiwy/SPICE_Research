import sys
p = sys.argv[1]; s = open(p).read()
for old, new in (
    ('        if rc != 0:\n            break\n        f = sh(', '        if rc != 0:\n            break\n        first_wall = time.perf_counter() - t\n        f = sh('),
    ('    for rep in range(2):\n        if left() < 40:\n            break\n', '    first_wall = 0.0\n    for rep in range(2):\n        if left() < 40 or first_wall > 40:\n            break\n'),
    ('            deck_runs("prechain_bsim4_10k", 3)\n            deck_runs("chain_bsim4_10k", 3, stats=False)', '            deck_runs("prechain_bsim4_10k", 3, cpu_reps=2)\n            deck_runs("chain_bsim4_10k", 3, cpu_reps=2, stats=False)'),
    ('            deck_runs("sram_bsim4_10k", 3, cpu_reps=2, timeout=200)', '            deck_runs("sram_bsim4_10k", 3, cpu_reps=1, timeout=200)'),
):
    assert s.count(old) == 1, old
    s = s.replace(old, new)
open(p, "w").write(s)
