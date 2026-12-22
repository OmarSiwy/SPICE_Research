#!/usr/bin/env python3
"""BSIM4's answers from an independent build. `make` (at home): 100 random points for each of logic_10k's cards by VerA's
own evaluation in the testbed's library. `check <folder of build.sh>`: the straight-line kernel's host build against them."""
import ctypes as C, json, os, sys
import numpy as np
here = os.path.dirname(os.path.abspath(__file__)); D = C.c_double; P = C.POINTER(D); p = lambda a: a.ctypes.data_as(P); N = 100
names = [n for n, _ in json.load(open(here + "/logic_10k_cards.json"))]
rows = [("I", i) for i in (0, 3)] + [("G", i, c) for i, c in ((0, 0), (0, 1), (0, 3), (3, 0), (3, 3))] + [("Q", i) for i in (0, 1, 3)] + [("C", i, c) for i in (0, 1, 3) for c in (0, 1, 3)]
at = lambda r: {"I": 0, "Q": 20}[r[0]] + r[1] if len(r) == 2 else {"G": 4, "C": 24}[r[0]] + 4 * r[1] + r[2]
if sys.argv[1] == "make":
    m = C.CDLL("/home/claude/work/testbed-data/model/libmodel.so"); m.card_words.restype = C.c_size_t; m.evaluate.argtypes = [P, C.c_int, C.c_size_t, P, P]
    keep = []
    for j, line in enumerate(l for l in open("/home/claude/work/testbed-data-card/cases/logic_10k.txt") if l.startswith("card ")):
        w = line.split(); b = np.zeros(m.card_words() + 8); a = b[(-b.ctypes.data % 64) // 8:]; m.card_init(p(a)); lists = {"geometry": [], "parameters": []}; into = None
        for t in w[4:]:
            if t in lists: into = lists[t]
            else: into.append(t.split("="))
        for k, v in lists["parameters"] + lists["geometry"]: assert m.card_set(p(a), k.encode(), D(float(v))) == 0
        assert m.card_finish(p(a)) == 0
        x = np.ascontiguousarray((-1 if w[1][0] == "p" else 1) * np.random.default_rng(77 + j).uniform(-.2, 1.4, (N, 4))); r = np.empty((N, 40)); m.evaluate(p(a), 0, N, p(x), p(r))
        keep.append(np.hstack([x, r[:, [at(q) for q in rows]]]))
    np.array(keep).tofile(here + "/reference.f64")
else:
    k = C.CDLL(sys.argv[2] + "/libhost.so"); made = k.bsim4_shape(1); assert made == len(rows)
    ref = np.fromfile(here + "/reference.f64").reshape(len(names), N, 4 + made); cards = np.fromfile(here + "/logic_10k_cards.f64").reshape(len(names), -1)
    for j, n in enumerate(names):
        i = np.zeros((k.bsim4_shape(0), N)); i[:4] = ref[j, :, :4].T; i[4] = 1; o = np.empty((made, N)); t = np.ascontiguousarray(cards[j]); k.bsim4_host(p(t), p(i), p(o), N, N)
        want = ref[j, :, 4:].T; d = np.abs(o - want).max(axis=1) / np.abs(want).max(axis=1)
        print(f"{n}: worst difference from VerA's own evaluation, over the column's largest: {d.max():.1e} ({' '.join(map(str, rows[int(d.argmax())]))}); smallest column maximum {np.abs(want).max(axis=1).min():.1e}")
