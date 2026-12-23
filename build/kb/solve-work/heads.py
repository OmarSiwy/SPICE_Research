import re,sys
root='/home/claude/work/cc-kb/docs/research/'
mp={l.split('\t')[0]:l.rstrip('\n').split('\t')[1] for l in open(root+'sources/MAP.tsv')}
def slug(h):
    h=re.sub(r'\[([^\]]*)\]\([^)]*\)',r'\1',h).strip().lower()
    h=re.sub(r'[`*]','',h)
    h=re.sub(r'[^\w\- ]','',h)
    return h.replace(' ','-')
def heads(p):
    out=[];seen={};code=False
    for l in open(p):
        if l.startswith('```'): code=not code
        if code: continue
        m=re.match(r'(#{1,4}) +(.*)',l)
        if m:
            s=slug(m[2]); n=seen.get(s,0); seen[s]=n+1
            out.append((len(m[1]),m[2].strip(),s+(f'-{n}' if n else '')))
    return out
if __name__=='__main__':
    for f in ('solve','shared'):
        for l in open(f'/home/claude/work/build/kb/{f}.tsv'):
            o=l.split('\t')[0]; c=mp[o].replace('docs/kb/','').replace('docs/research/','')
            for lv,h,s in heads(root+c): print(c,lv,h,s,sep='\t')
