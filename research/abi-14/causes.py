#!/usr/bin/env python3
"""Why no kernel serves a card: every condition of every kernel's `admit` that does not hold, by the parameters it hangs on, the nearest kernel's as the cause.

    python3 -I research/abi-14/causes.py <folder of texts> <file of cards> <folder for its objects>

A line of the file is `<deck> words <hash> <model> <devices> <word>...`, the words of a finished card in C's hexadecimal: a print of `Part.words` for each part of a
circuit's batches, which `card-slopes` can be made to write. Each kernel's text is compiled with a function that writes its conditions one by one. Run it from the root.
"""
import collections
import os
import re
import subprocess
import sys

folder, words, into = sys.argv[1:4]
os.makedirs(into, exist_ok=True)
shapes=re.findall(r'\.name = "([a-z0-9_]+)", \.model = "([a-z0-9_]+)"',open('build/shapes.zig').read())
cards=collections.defaultdict(list)
for l in open(words):
    f=l.split()
    if len(f)>4 and f[1]=='words': cards[f[3]].append((f[0],f[2],int(f[4]),f[5:]))
for model in sorted({m for _,m in shapes}):
    if not cards[model]: continue
    ks=[k for k,m in shapes if m==model]; about={}; objs=[]
    whole=open(f'{folder}/{model}.ll').read()
    texts={n:bytes.fromhex(v.replace('\\','')).decode()[:-1] for n,v in re.findall(r'^(@core\.text\d+) = .*? c"([^"]*)"',whole,re.M)}
    listed=re.search(r'^@core\.names = .*$',whole,re.M)[0]
    names={int(s):texts[t] for t,s in re.findall(r'ptr (@core\.text\d+), i64 \d+, i32 (\d+)',listed)}
    for n,s in re.findall(r'ptr (@core\.text\d+), i64 \d+, i32 (\d+)',(re.search(r'^@core\.simulator = .*$',whole,re.M) or [''])[0]): names.setdefault(int(s)&65535,texts[n])
    count=max(k for k in names if k<10**6)+1
    for k in ks:
        text=open(f'{folder}/kernels/{k}.ll').read()
        body=re.search(r'^define internal i1 @kernel\.admit\(ptr %0, ptr %1\) \{\n(.*?)^\}',text,re.M|re.S)[1]
        made=dict(re.findall(r'^  (%\S+) = (.*)$',body,re.M)); at=re.search(r'ret i1 (%\S+)',body)[1]; conds=[]
        while (s:=re.fullmatch(r'and i1 (%\S+), (%\S+)',made.get(at,''))): conds.insert(0,s[2]); at=s[1]
        conds.insert(0,at)
        memo={}
        def behind(n):
            stack=[n]; seen=set()
            while stack:
                x=stack.pop()
                if x in seen or x not in made: continue
                seen.add(x); stack+=re.findall(r'%\d+',made[x])
            w=[re.fullmatch(r'getelementptr (double|i8), ptr %0, i64 (\d+)',made[x]) for x in seen]
            return sorted({names.get(int(m[2]),f'w{m[2]}') if m[1]=='double' else 'given('+m[2]+')' for m in w if m})
        about[k]=[(behind(c),made.get(c,'')) for c in conds]
        o=f'{into}/{k}.o'
        if not os.path.exists(o):
            text=re.sub(r'^define (?!internal)','define internal ',text,flags=re.M)
            text=re.sub(r'^@(vera\S*) = (?!internal|private|external)',r'@\1 = internal ',text,flags=re.M)
            store=''.join(f'  %why.a{i} = getelementptr i8, ptr %whither, i64 {i}\n  %why.b{i} = zext i1 {c} to i8\n  store i8 %why.b{i}, ptr %why.a{i}\n' for i,c in enumerate(conds))
            text+=f'\ndefine void @why_{k}(ptr %0, ptr %1, ptr %whither) {{\n'+re.sub(r'  ret i1 .*','',body)+store+'  ret void\n}\n'
            open(f'{into}/{k}.ll','w').write(text)
            subprocess.run([sys.executable,'-m','ziglang','cc','-w','-Wno-override-module','-mcpu=native','-O1','-c',f'{into}/{k}.ll','-o',o],check=True)
        objs.append(o)
    decl=''.join(f'void why_{k}(double*,double*,unsigned char*);' for k in ks); table=','.join(f'{{"{k}",why_{k},{len(about[k])}}}' for k in ks)
    open(f'{into}/{model}.c','w').write(f'''#include <stdio.h>
#include <stdlib.h>
#include <string.h>
{decl}
struct {{const char*n;void(*f)(double*,double*,unsigned char*);int c;}} T[]={{{table}}};
int main(void){{ static double card[200000],tab[400000]; static unsigned char m[100000]; int n;
while(scanf("%d",&n)==1){{ for(int i=0;i<n;i++) scanf("%la",&card[i]);
 for(int k=0;k<{len(ks)};k++){{ T[k].f(card,tab,m); printf("%s",T[k].n); for(int i=0;i<T[k].c;i++) if(!m[i]) printf(" %d",i); printf(";"); }} printf("\\n"); }} }}''')
    subprocess.run([sys.executable,'-m','ziglang','cc','-w','-O1',f'{into}/{model}.c',*objs,'-lm','-o',f'{into}/{model}'],check=True)
    said=subprocess.run([f'{into}/{model}'],input=''.join(f'{len(c[3])} {" ".join(c[3])}\n' for c in cards[model]),capture_output=True,text=True).stdout.strip().split('\n')
    res=[]
    for c,l in zip(cards[model],said):
        fails={p.split()[0]:list(map(int,p.split()[1:])) for p in l.strip(';').split(';')}
        res.append((c,fails))
    un=[r for r in res if all(r[1].values())]
    print(model, len(res), "cards, without a kernel", len(un))
    causes = collections.defaultdict(list)
    for (deck, _, devices, _), fails in un:
        near = min(fails, key=lambda k: len(fails[k]))
        causes[near, tuple(fails[near])].append((deck, devices))
    for (near, failed), found in sorted(causes.items(), key=lambda one: -len(one[1])):
        why = " | ".join(" ".join(about[near][k][0][:9]) for k in failed[:5])
        print(f"  {len(found)} cards, {len({deck for deck, _ in found})} decks, {sum(n for _, n in found)} devices; nearest {near}, {len(failed)} conditions: {why}")
