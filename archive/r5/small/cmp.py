import numpy as np,subprocess,os,sys
for c,nst in(("c100",50),("p200",100)):
    ref=None
    for d in("0","1e-12","1e-9","1e-7","1e-6","1e-5","1e-4","1e-3"):
        r=subprocess.run([f"./sl_{c}_w4","1","1","1",d],env=dict(os.environ,DUMP="/tmp/w.bin"),capture_output=True,text=True).stdout
        w=np.fromfile("/tmp/w.bin"); nd=w[-232:]; w=w[:-232] 
        if ref is None: ref=w;rn=nd
        e=np.abs(w-ref); acc=1e-3*np.maximum(abs(w),abs(ref))+1e-6
        run=r.split("V: ")[1].split()[0]; it=r.split("iterations ")[1].split()[0]
        print(c,"delta",d,"evaluations run",run,"iterations",it,"max |v - v(all evaluated)|",f"{e.max():.2e} V, worst over acceptance {(e/acc).max():.2e}, truncation step limit moved by at most {np.abs(nd/rn-1).max():.1e} relative; order decisions changed at {((nd>1.05e-11)!=(rn>1.05e-11)).sum()} steps")
    # which steps carry the change: before the first input edge everything is at rest and the third difference is roundoff
