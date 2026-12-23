"""The same kernel in f32 at 16 lanes: its time, for the bound on early iterates in f32."""
s=open('gen/kernels2.c').read(); i=s.index('const double all_bn_K'); j=s.index('const double all_ln_K'); k=s[i:j]
import re
head=k[:k.index('\n')]; body=k[k.index('\n')+1:]
vals=re.search(r'\{(.*)\}',head).group(1)
o='''#include <immintrin.h>
typedef __m512 D; typedef __mmask16 M;
#define P(n) _mm512_##n##_ps
#define SET1 _mm512_set1_ps
#define LOAD _mm512_loadu_ps
#define STORE _mm512_storeu_ps
#define CMP _mm512_cmp_ps_mask
#define BLEND(c,a,b) _mm512_mask_blend_ps(c,b,a)
#define SELZ(c,a) _mm512_maskz_mov_ps(c,a)
#define NEG(a) _mm512_xor_ps(a,SET1(-0.0f))
#define FMA P(fmadd)
#define FMS P(fmsub)
#define FNMA P(fnmadd)
static inline D vrcp(D a){return P(div)(SET1(1),a);} static inline D vsqrt(D a){return P(sqrt)(a);}
static inline __attribute__((always_inline)) D vexp(D x){ x=P(min)(P(max)(x,SET1(-87.f)),SET1(88.f)); D k=_mm512_roundscale_ps(P(mul)(x,SET1(1.44269504f)),8); D r=FNMA(k,SET1(0.693359375f),x); r=FNMA(k,SET1(-2.12194440e-4f),r); D p=FMA(SET1(1.3888889e-3f),r,SET1(8.3333333e-3f)); p=FMA(p,r,SET1(4.1666667e-2f)); p=FMA(p,r,SET1(0.16666667f)); p=FMA(p,r,SET1(0.5f)); p=FMA(p,r,SET1(1.f)); p=FMA(p,r,SET1(1.f)); return P(scalef)(p,k);} 
static inline __attribute__((always_inline)) D vlog(D x){ D m=_mm512_getmant_ps(x,_MM_MANT_NORM_p75_1p5,_MM_MANT_SIGN_nan),e=_mm512_getexp_ps(P(mul)(x,SET1(1.3333333f))); D f=P(sub)(m,SET1(1)),s=P(div)(f,P(add)(f,SET1(2))),z=P(mul)(s,s); D p=FMA(SET1(0.2222222f),z,SET1(0.28571429f)); p=FMA(p,z,SET1(0.4f)); p=FMA(p,z,SET1(0.66666667f)); p=FMA(P(mul)(p,z),s,P(add)(s,s)); return FMA(e,SET1(0.69314718f),p);} 
'''
o+='const float f32_K[]={'+','.join(f'{float.fromhex(v):.9e}f' if abs(float.fromhex(v))<3e38 else '3e38f' for v in vals.split(','))+'};\n'
o+=body.replace('all_bn','f32_all').replace('const double*','const float*').replace('double*','float*')
o+='''
#include <stdio.h>
#include <time.h>
#include "gen/points.h"
static double now(void){struct timespec t;clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t);return t.tv_sec*1e9+t.tv_nsec;}
static float X[3][512],O[24][512]__attribute__((aligned(64)));
int main(void){ const double*src[3]={vds_n,vgs_n,vbs_n}; const float*in[3]; float*out[24]; for(int k=0;k<3;k++){in[k]=X[k];for(int i=0;i<512;i++)X[k][i]=src[k][i];} for(int k=0;k<24;k++)out[k]=O[k];
 double best=1e99; for(int r=0;r<100;r++){double a=now();for(int q=0;q<4;q++)for(long i=0;i<512;i+=16)f32_all(f32_K,in,out,i);double b=(now()-a)/2048;if(b<best)best=b;}
 int nan=0;double e=0;for(int i=0;i<512;i++){double d=O[0][i]-ref0_n[i];if(d!=d)nan++;else{d=d<0?-d:d;if(d>e)e=d;}} printf("f32, 16 lanes: %.1f ns/point; drain current off by at most %.1e A, NaN at %d of 512\\n",best,e,nan);}
'''
open('gen/f32.c','w').write(o)
