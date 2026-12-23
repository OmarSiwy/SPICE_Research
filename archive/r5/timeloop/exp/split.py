import json
D="/home/claude/work/circuit-core/research/multicore/runs/run-2/cases/"
C=["op_chain_100","op_chain_1k","op_chain_10k","tran_chain_100","tran_chain_1k","tran_chain_10k","tran_post_200","tran_post_2k","dc_sweep_64","dc_sweep_1024","ac_cs_1001","ac_amp_100","op_mesh_1k"]
def load(c): return json.load(open(D+c+".json"))
if __name__=="__main__":
    d=load("op_chain_100"); p=d["probe"]; print(type(p), list(p)[:8] if isinstance(p,dict) else p[0]); k=list(p)[0]; print(json.dumps(p[k])[:1500]); print(json.dumps(d["ngspice_omp"])[:700]); print(json.dumps(d["core"])[:500])
