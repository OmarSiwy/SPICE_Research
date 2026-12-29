"""Peak, anonymous and file-backed memory of one run, sampled from /proc: peak.py <program> <deck> [threads]"""
import ctypes,os,subprocess,sys,time
def quiet(): ctypes.CDLL(None).prctl(41,1,0,0,0)
prog,deck=sys.argv[1:3]; threads=sys.argv[3] if len(sys.argv)>3 else "1"
p=subprocess.Popen([prog,deck,f"threads={threads}","out=/dev/null"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,preexec_fn=quiet)
best={}
while p.poll() is None:
    try:
        d={l.split(":")[0]:int(l.split()[1]) for l in open(f"/proc/{p.pid}/status") if l.startswith(("VmHWM","RssAnon","RssFile"))}
        for k,v in d.items(): best[k]=max(best.get(k,0),v)
    except (FileNotFoundError,ProcessLookupError,IndexError,ValueError): pass
    time.sleep(0.002)
print(os.path.basename(deck),"exit",p.returncode,{k:round(v/1024,1) for k,v in best.items()})
