#!/usr/bin/env python3
"""cube.py <a side> [none|h|f|e|l] [steps]   a cube of resistors with a capacitor a node, on standard output; h and f read the source's current, which the held factor refuses.
What nested dissection is for (DECISIONS K14). main 2d149d05 against the same without it (ae53ff8e), one thread, instructions, 100 steps, 26 December 2026:
none 20: 1.10, 22: 1.33, 24: 1.32, 28: 1.46; h 12: 0.92, 18: 1.16, 22: 1.35, 24: 1.70. Of our 1,310 decks main read 718 and gave it to none; a thick network of some 6,000 nodes and more has it."""
import sys
n=int(sys.argv[1]); src=sys.argv[2] if len(sys.argv)>2 else 'h'; steps=int(sys.argv[3]) if len(sys.argv)>3 else 100
node=lambda x,y,z:f"n{x}_{y}_{z}"; R=range(n); L=[f"cube {n} {src}","v1 s 0 pulse(0 1 1n 0.1n 0.1n 3n 8n)",f"r0 s {node(0,0,0)} 5"]
for x in R:
    for y in R:
        for z in R:
            L.append(f"c{x}_{y}_{z} {node(x,y,z)} 0 {20+(x*y+z)%9}f")
            for w,t in (('x',(x+1,y,z)),('y',(x,y+1,z)),('z',(x,y,z+1))):
                if max(t)<n: L.append(f"r{w}{x}_{y}_{z} {node(x,y,z)} {node(*t)} {90+(x+2*y+3*z)%7}")
m=n//2
if src=='h': L+= [f"h1 q 0 v1 50",f"rq q {node(m,m,m)} 100"]
if src=='f': L+= [f"f1 0 {node(m,m,m)} v1 0.1"]
if src=='e': L+= [f"e1 q 0 {node(0,0,0)} 0 0.5",f"rq q {node(m,m,m)} 100"]
if src=='l': L+= [f"l1 {node(m,m,m)} q 1n","rq q 0 1k"]
L+=[f"rl {node(n-1,n-1,n-1)} 0 1k",f".save v({node(0,0,0)}) v({node(n-1,n-1,n-1)}) v({node(m,m,m)})",f".tran 20p {steps*20}p",".end"]
print("\n".join(L))
