"""group.py <by file>...: GB of the functions of evaluation, assembly and step control, and of the solver"""
import re, sys
MINE = re.compile(r"replay|made\.|pull\.|step_charges|integrate\.|gather|bsim4va|kernel|moved|assembly|blocks\.|compiler_rt|pool\.Pool|tran\.Batch|charge_flux|reduce")
for f in sys.argv[1:]:
    a = b = 0
    for l in open(f):
        m = re.match(r"\s*(\d+) MB +[\d.]+% +(.*)", l)
        if not m: continue
        if MINE.search(m[2]) and "linear" not in m[2]: a += int(m[1])
        else: b += int(m[1])
    print(f"{f.split('/')[-1]}: evaluation, assembly, steps {a/1e3:.1f} GB, the rest {b/1e3:.1f}")
