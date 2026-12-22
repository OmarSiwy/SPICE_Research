#!/usr/bin/env python3
"""Symbolises the `site` lines of a hotpath-linear log: sites.py <binary> <log> [limit]"""
import subprocess,sys
b,f=sys.argv[1:3]; lim=int(sys.argv[3]) if len(sys.argv)>3 else 25
rows=[l.split('\t') for l in open(f) if l.startswith('site\t')]
rows=sorted(((int(r[2]),int(r[3]),r[1]) for r in rows),reverse=True)[:lim]
if rows:
    out=subprocess.run(['addr2line','-f','-i','-e',b]+[hex(int(r[2],16)-1) for r in rows]+[],capture_output=True,text=True)
    for n,by,a in rows:
        o=subprocess.run(['addr2line','-i','-e',b,hex(int(a,16)-1)],capture_output=True,text=True).stdout.split()
        o=[x.replace('/home/claude/work/cc-audit/','').replace('../','') for x in o if 'ziglang/lib' not in x]
        print(f"{n:9d} {by/1e6:11.2f} MB  {' < '.join(o[:3])}")
