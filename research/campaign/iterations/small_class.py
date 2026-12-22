#!/usr/bin/env python3
"""Added error of the fixed packed program and of ci-relax with its jump on the twenty small cases, as a share of the class limit
(ngspice's own, or 1% of its total error). The two programs are named by path below; classes.py on a runner is the full judge."""
import json,subprocess,sys
D="/home/claude/work/cc-c-iterations-data"
def run(p,c,*o): return json.loads(subprocess.run([p,"tran",c,f"data={D}","added=1",*o],capture_output=True,text=True,check=True).stdout)
progs={"packed, fixed":(D+"/three/testbed",["ideas=ci-relax-packed"]),"ci-relax mode=1":("/tmp/fb/tb",["ideas=ci-relax","settle=0.01","still=0.001","enough=1","budget=1","mode=1"])}
for c in "tran_chain_100 tran_post_200 ring_100 logic_100 sram_100 sampler_100 opamp_loop opamp_open chain_analog sleeper latch crossing snap crowd latch_trip quiet_200 floating edge_1ps edge_1fs mesh_stiff".split():
    n=run(D+"/build/testbed",c); line=f"{c:15s}"
    for name,(p,o) in progs.items():
        r=run(p,c,*o)
        share=max(r["added"][k]/max(n["added"][k],.01*n["error"][k]) for k in ("worst","rms"))
        total=max(r["error"][k]/n["error"][k] for k in ("worst","rms"))
        line+=f" | {name}: {'grid kept' if r['same_grid'] else 'GRID %.2g'%(r.get('grid_moved') or 0)} added {share:.4f} of limit, total {total:.4f}"
    print(line,flush=True)
