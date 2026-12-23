import sys; sys.argv=["x"]; exec(open("/home/claude/work/truth/truth.py").read())
d = c.CASES["sram_100"]; d = d() if callable(d) else d; d = d[0] if isinstance(d, tuple) else d
c.watch_swinging(d, WORK, "sram_100")
for rel, vn, ab, ch in ((1e-9,1e-12,1e-15,1e-20),(1e-8,1e-12,1e-15,1e-20),(1e-7,1e-11,1e-15,1e-19),(1e-6,1e-10,1e-14,1e-18),(1e-9,1e-12,1e-13,1e-20)):
    TIGHT = f" reltol={rel} vntol={vn} abstol={ab} chgtol={ch} trtol=1e9 itl4=200"
    try: rows, s = ng(d, "sram_100", "try", 1e-12); print(rel, vn, ab, "points", len(rows), "to", rows[-1][0], f"{s:.1f} s", flush=True)
    except SystemExit as e: print(rel, vn, ab, "failed", str(e)[-200:].replace("\n"," "), flush=True)
