from model import load_cards
import subprocess
c=load_cards('out/ref_hard.txt'); rows=[0,1,3]
o='#include <stdio.h>\n#include "vmath.h"\nextern const double all_lnp_K[]; void all_lnp(const double*restrict,const double*const*restrict,double*const*restrict,long);\n'
P=[]
for i in range(1024):
    for t in 'np': 
        v,r=c[t]['pts'][i*2 if i<312 else i+400]; P.append([v[0]-v[2],v[1]-v[2],v[3]-v[2]]+[r[j] for j in rows]+[r[20+j] for j in rows]+[r[4+4*a+b] for a in rows for b in rows]+[r[24+4*a+b] for a in rows for b in rows])
o+='static const double REF[27][2048]={'+','.join('{'+','.join(p[q].hex() for p in P)+'}' for q in range(27))+'};static double O[24][2048];\n'
o+='''int main(void){const double*in[3]={REF[0],REF[1],REF[2]};double*out[24];for(int q=0;q<24;q++)out[q]=O[q];for(int i=0;i<2048;i+=W)all_lnp(all_lnp_K,in,out,i);
int lo[5]={0,3,6,15,24};const char*nm[4]={"currents","charges","conductances","capacitances"};for(int g=0;g<4;g++){int bad[3]={0},nan=0;double w=0;for(int i=0;i<2048;i++){double s=0,d=0;for(int q=lo[g];q<lo[g+1];q++){double r=REF[3+q][i];s=fmax(s,fabs(r));double z=fabs(O[q][i]-r);if(z!=z)nan++;if(z>d)d=z;}s+=g&1?1e-20:1e-15;d/=s;w=fmax(w,d);bad[0]+=d>1e-9;bad[1]+=d>1e-6;bad[2]+=d>1e-3;}printf("%-13s not a number %d, off by more than 1e-9: %d, 1e-6: %d, 1e-3: %d of 2048, worst %.1e\\n",nm[g],nan,bad[0],bad[1],bad[2],w);}}
'''
open('gen/hard.c','w').write(o)
