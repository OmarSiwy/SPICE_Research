import sys
p = sys.argv[1]; s = open(p).read()
for old, new in (
    ('and "checkpoint" not in l]', 'and "checkpoint" not in l and "attempt=" not in l]'),
    ('    out(deck=name, phases=w and round(w, 3), lines=[l for l in lines if l.startswith("gpu-")][:14])', '    out(deck=name, phases=w and round(w, 3), lines=[l for l in lines if l.startswith("gpu-") and "colours" not in l][:30])'),
    ('    args = [EXE, "calibrate", "--compile-all"]\n', '    args = [EXE, "calibrate", "--compile-all"]\n    if not os.path.exists("/etc/machine-id"):\n        open("/etc/machine-id", "w").write("67707532" * 4 + "\\n")\n        out(cal_note2="no /etc/machine-id in this container: a fixed one written so the calibration file has a name")\n'),
):
    assert s.count(old) == 1, old
    s = s.replace(old, new)
open(p, "w").write(s)
