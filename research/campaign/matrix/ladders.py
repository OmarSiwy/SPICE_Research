import sys, collections
for case in sys.argv[2:]:
    R=collections.defaultdict(dict); C=collections.defaultdict(dict); held=set(); nodes=[]; dev=0; kinds=collections.Counter()
    for line in open(f"{sys.argv[1]}/{case}.txt"):
        w=line.split()
        if not w: continue
        kinds[w[0]]+=1
        if w[0]=='node': nodes.append(w[1])
        elif w[0] in 'rc' and len(w[0])==1:
            t=R if w[0]=='r' else C; a,b=w[1],w[2]
            t[a][b]=t[a].get(b,0)+1; t[b][a]=t[b].get(a,0)+1
        elif w[0] in('m','mos','nch','pch') or w[0].startswith('m'):
            dev+=1; held|=set(x for x in w[1:] if x in R or True)
        elif w[0].startswith('v') or w[0].startswith('i'): held|=set(w[1:3])
    held.add('0')
    ns=set(nodes)
    free=[n for n in nodes if n not in held]
    g=[n for n in free if n in R]
    deg=collections.Counter(min(len(R[n]),4) for n in free)
    grounded=lambda n: all(m=='0' for m in C[n]) if n in C else True
    lad=[n for n in free if len(R[n])==2 and grounded(n)]
    stub=[n for n in free if len(R[n])==1 and grounded(n)]
    lad2=[n for n in free if len(R[n])==2]
    tree=[n for n in free if grounded(n) and len(R[n])>0]
    # coupling caps among free nodes with a free partner
    cc=[n for n in free if not grounded(n)]
    print(case,dict(kinds)); print(f"  nodes {len(nodes)} transistors {dev}; without a transistor or source {len(free)} ({len(free)/len(nodes):.0%}); their resistors: {dict(deg)}")
    print(f"  ladder interiors (two resistors, capacitance to ground only) {len(lad)} ({len(lad)/len(nodes):.1%}); ends {len(stub)}; two resistors, any capacitor {len(lad2)} ({len(lad2)/len(nodes):.1%}); any tree node with grounded caps {len(tree)} ({len(tree)/len(nodes):.1%}); coupled {len(cc)}")
