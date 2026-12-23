import sys
p = sys.argv[1]; s = open(p).read()
for old, new in (
    ('"Vin s0 0 PULSE(0 1.0 20p 20p 20p 150p 340p)"', '"Vin s0 0 PULSE(0 1.0 20p 40p 40p 600p 1.4n)"'),
    ('".tran 2p 400p"', '".tran 5p 1n"'),
    ('"Vck ck 0 PULSE(0 1.0 20p 20p 20p 200p 440p)"', '"Vck ck 0 PULSE(0 1.0 20p 40p 40p 600p 1.4n)"'),
    ('laps = [l for l in lines if l.startswith("timing") and "newton:" not in l]', 'laps = [l for l in lines if l.startswith("timing") and "newton:" not in l and "checkpoint" not in l]'),
):
    assert s.count(old) == 1, old
    s = s.replace(old, new)
open(p, "w").write(s)
