from model import load_cards
s=open('gen/kernels2.c').read()
def cut(a,b): i=s.index(f'const double {a}_K'); j=s.index(f'const double {b}_K'); return s[i:j].replace('const double '+a+'_K','static const double '+a+'_K',1).replace('__attribute__((noinline)) void','static __attribute__((noinline)) void')
k=cut('all_lnp','val_ln')+cut('dc_ln','tran_ln')
v=open('vmath.h').read().replace('extern double l_r[16], l_v[16], l_w[16];',open('tables.c').read().replace('#include <math.h>\n','').replace('double l_r[16]','static double l_r[16]',1))
c=load_cards('out/ref.txt'); rows=[0,1,3]; P=[]
for i in range(64):
    t,r=c['np'[i&1]]['pts'][(i*61)%4096]
    P.append([t[0]-t[2],t[1]-t[2],t[3]-t[2]]+[r[j] for j in rows]+[r[20+j] for j in rows]+[r[4+4*a+b] for a in rows for b in rows]+[r[24+4*a+b] for a in rows for b in rows])
ref='static const double REF[27][64]={'+','.join('{'+','.join(p[q].hex() for p in P)+'}' for q in range(27))+'};\n'
main=r'''
// ---- the experiment ----
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <pthread.h>
#include <sched.h>
#include <time.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e9+t.tv_nsec;}
enum{MAXN=16384,MAXT=64};
static double X[3][MAXN] __attribute__((aligned(64))), O[24][MAXN] __attribute__((aligned(64)));
static _Atomic int go; static struct{_Atomic int v;char pad[60];} done[MAXT]; static int T,NN,quit; static cpu_set_t base;
static void chunk(int k){ const double*in[3]={X[0],X[1],X[2]}; double*out[24]; for(int q=0;q<24;q++)out[q]=O[q]; int g=(NN+7)/8, a=(int)((long)g*k/T)*8, b=(int)((long)g*(k+1)/T)*8; for(int i=a;i<b;i+=W) all_lnp(all_lnp_K,in,out,i); }
static void pin(int k){ int c=0; for(int i=0;i<CPU_SETSIZE;i++) if(CPU_ISSET(i,&base)&&c++==k){ cpu_set_t s; CPU_ZERO(&s); CPU_SET(i,&s); pthread_setaffinity_np(pthread_self(),sizeof s,&s);} }
static void*work(void*p){ int k=(int)(long)p; pin(k); int seen=0; for(;;){ while(atomic_load_explicit(&go,memory_order_acquire)==seen)_mm_pause(); seen++; if(quit)return 0; chunk(k); atomic_store_explicit(&done[k].v,seen,memory_order_release);} }
int main(void){
  sched_getaffinity(0,sizeof base,&base); int cpus=CPU_COUNT(&base); pin(0);
  const double*in[3]={REF[0],REF[1],REF[2]}; double*out[24]; for(int q=0;q<24;q++)out[q]=O[q];
  for(int i=0;i<64;i+=W) all_lnp(all_lnp_K,in,out,i);
  double e=0; int lo[5]={0,3,6,15,24}; for(int g=0;g<4;g++)for(int i=0;i<64;i++){ double s=g&1?1e-20:1e-15,d=0; for(int q=lo[g];q<lo[g+1];q++){ s=fmax(s,fabs(REF[3+q][i])); double z=fabs(O[q][i]-REF[3+q][i]); if(!(z<=d))d=z; } if(!(d/s<=e))e=d/s; }
  printf("check\tworst relative difference from VerA at 64 points\t%.1e\n",e);
  for(int j=0;j<3;j++)for(int i=0;i<MAXN;i++)X[j][i]=REF[j][i&63];
  const double*xi[3]={X[0],X[1],X[2]}; double b1=1e99,b2=1e99;
  for(int r=0;r<400;r++){ double a=now(); for(int i=0;i<512;i+=W)all_lnp(all_lnp_K,xi,out,i); double t=(now()-a)/512; if(t<b1)b1=t; a=now(); for(int i=0;i<512;i+=W)dc_ln(dc_ln_K,xi,out,i); t=(now()-a)/512; if(t<b2)b2=t; }
  printf("one core\tW=%d\tI Q G C %.1f ns a transistor\tI G only %.1f ns\n",W,b1,b2);
  int sizes[]={100,200,1000,2000,10000};
  for(int t=1;t<=cpus&&t<=32;t*=2){ T=t; quit=0; atomic_store(&go,0); pthread_t h[MAXT]; for(int k=0;k<t;k++)atomic_store(&done[k].v,0); for(long k=1;k<t;k++)pthread_create(&h[k],0,work,(void*)k);
    for(int z=0;z<5;z++){ NN=sizes[z]; static double v[2001]; int reps=NN<2000?2001:401; for(int r=0;r<reps;r++){ double a=now(); int s=atomic_fetch_add_explicit(&go,1,memory_order_acq_rel)+1; chunk(0); for(int k=1;k<t;k++)while(atomic_load_explicit(&done[k].v,memory_order_acquire)!=s)_mm_pause(); v[r]=now()-a; }
      for(int i=1;i<reps;i++){double q=v[i];int j=i;while(j&&v[j-1]>q){v[j]=v[j-1];j--;}v[j]=q;}
      printf("iterate\tthreads %d\ttransistors %d\tmedian %.2f us\tp90 %.2f us\n",t,NN,v[reps/2]/1e3,v[reps*9/10]/1e3); }
    quit=1; atomic_fetch_add(&go,1); for(int k=1;k<t;k++)pthread_join(h[k],0); }
}
'''
open('modal/bsim4_kernel.c','w').write('''// BSIM4 as one straight-line vector kernel (round 5, `evaluation`): its time on a real core, and one Newton
// iterate's device evaluation spread over spinning threads. Self-contained. Build and run, for W = 8 and W = 4:
//   gcc -O3 -march=native -mprefer-vector-width=512 -ffp-contract=off -DW=8 -o k8 bsim4_kernel.c -lm -lpthread && taskset -c 0-15 ./k8
//   gcc -O3 -march=native -ffp-contract=off -DW=4 -o k4 bsim4_kernel.c -lm -lpthread && taskset -c 0-15 ./k4
// Kill lines (EPYC 9654, where VerA's BSIM4 measured 1,111 ns): "check" above 1e-9; one core above 111 ns a transistor
// at the better width (under 10x); 1,000 transistors on 16 threads above 12 us (under 8x of one thread's 100 us).
#define _GNU_SOURCE
'''+v+ref+k+main.replace('#define _GNU_SOURCE\n','',1))
