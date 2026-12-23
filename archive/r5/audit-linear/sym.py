#!/usr/bin/env python3
"""Sizes of the linear scope's symbols in a binary: sym.py <binary> [regex]"""
import subprocess,sys,re
b=sys.argv[1]; pat=re.compile(sys.argv[2] if len(sys.argv)>2 else r'linear|small_signal|periodic|steady|sparse_lu|replay|tile|front\.|solve_forms|pivot|symbolic|minimum_degree|dissection|transversal|gmres|dense|spectral|samples|admittance|analysis')
rows=[]
for l in subprocess.run(['nm','-S','--defined-only',b],capture_output=True,text=True).stdout.splitlines():
    w=l.split(None,3)
    if len(w)==4 and pat.search(w[3]): rows.append((int(w[1],16),w[0],w[3]))
for s,a,n in sorted(rows,reverse=True): print(s,a,n[:230])
