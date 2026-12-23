import subprocess,sys,collections
b,f,pat=sys.argv[1:4]
for l in open(f):
    if not l.startswith('site\t'): continue
    _,a,n,by=l.split('\t')
    o=subprocess.run(['addr2line','-f','-i','-e',b,hex(int(a,16)-1)],capture_output=True,text=True).stdout.split('\n')
    ch=[(o[i].split('.')[-1],o[i+1].split('/')[-1].split(' ')[0]) for i in range(0,len(o)-1,2)]
    ch=[c for c in ch if c[1].split(':')[0] not in('Allocator.zig','array_list.zig','ArenaAllocator.zig')]
    s=' < '.join('%s@%s'%c for c in ch[:4])
    if pat in s: print(n.rjust(6),'%9.2fMB'%(int(by)/1e6),s[:200])
