from lib import *
for a,b in (("t10.md","10-device-evaluation.md"),("t11.md","11-cpu-architecture.md"),("lessons.md","lessons-device.md")):
    t=fill(open(a).read()); open(f"{KB}/{b}","w").write(t); print(b,len(re.sub(r"\]\([^)]*\)","]",t).split()))
