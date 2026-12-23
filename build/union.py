import re,sys
# union.py <file> <first: ours|theirs>: keep both sides of every conflict
f,first=sys.argv[1:]; t=open(f).read()
def both(m):
    a,b=m.group(1),m.group(2)
    x,y=(a,b) if first=="ours" else (b,a)
    return x.rstrip("\n")+"\n\n"+y.lstrip("\n")
t,n=re.subn(r"<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n",both,t,flags=re.S); open(f,"w").write(t); print(f,n)
