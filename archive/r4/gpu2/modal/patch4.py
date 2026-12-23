import sys
p = sys.argv[1]; s = open(p).read()
old = '        elif st == "slanes":\n'
new = '''        elif st == "lph":
            for n in (8192, 4096, 2048, 1024):
                phases(f"lane_tran_{n}")
        elif st == "x1k":
            deck_runs("logic_bsim4_1k", 3)
            deck_runs("chain4k_mos1", 2, cpu_reps=2, stats=False)
        elif st == "slanes":
'''
assert s.count(old) == 1
s = s.replace(old, new)
open(p, "w").write(s)
