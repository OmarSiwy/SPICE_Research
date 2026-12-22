# valgrind 3.22 lacks VEX.66.0F D6 with a register destination (vmovq xmm,xmm, store form).
# Rewrites each `C5 xx D6 modrm(11)` to vmovaps store form `C5 xx' 29 modrm`; the caller checks results stay bitwise.
import subprocess,sys,re
src,dst=sys.argv[1:3]; data=bytearray(open(src,'rb').read())
secs=[]
for l in subprocess.run(['readelf','-lW',src],capture_output=True,text=True).stdout.splitlines():
    m=re.match(r'\s+LOAD\s+0x(\w+)\s+0x(\w+)\s+0x\w+\s+0x(\w+)',l)
    if m: secs.append([int(x,16) for x in m.groups()])
n=0
p=subprocess.Popen(['objdump','-d','--no-addresses' if 0 else '-w',src],stdout=subprocess.PIPE,text=True)
for l in p.stdout:
    if 'vmovq' not in l or ' d6 ' not in l: continue
    a,b,_=l.split('\t',2); a=int(a.strip(' :'),16); b=bytes.fromhex(b.replace(' ',''))
    if len(b)!=4 or b[0]!=0xC5 or b[2]!=0xD6 or b[3]>>6!=3: continue
    for o,v,s in secs:
        if v<=a<v+s:
            f=a-v+o; assert data[f:f+4]==b; data[f+1]=b[1]&~3; data[f+2]=0x29; n+=1
open(dst,'wb').write(data); print('patched',n)
