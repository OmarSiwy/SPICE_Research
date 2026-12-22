// r5/window: does a walking sweep over a window of time steps beat one iteration on many cores? Real threads, real data
// motion, measured counts (r5/window: ngspice's grid rule, real BSIM4, replay on); device arithmetic is an FMA stand-in.
//   gcc -O3 -march=native -pthread -o window_team window_team.c -lm && taskset -c 0-15 ./window_team 16
// Prints us per accepted time step: the plan (best thread count) and the window at W = 4, 8, 16, phased and walking.
// Kill line: at 16 threads the best walking window under 1.5x the plan's best on fewer than two of the eight cases.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <immintrin.h>
#define EVAL_NS 80.5
#define PAIR_NS 0.35
static const struct{const char*name;int N,n,nnz,pairs,nz,W,steps,rounds,lanes;double evals;} CASES[]={
  {"sampler_100",104,56,542,306,304,1,258,625,625,527.4},
  {"sampler_100",104,56,542,306,304,4,258,173,690,580.6},
  {"sampler_100",104,56,542,306,304,8,258,100,789,673.8},
  {"sampler_100",104,56,542,306,304,16,258,63,985,854.1},
  {"logic_100",98,49,457,235,243,1,419,1110,1110,909.6},
  {"logic_100",98,49,457,235,243,4,419,322,1285,1047.9},
  {"logic_100",98,49,457,235,243,8,419,184,1465,1214.1},
  {"logic_100",98,49,457,235,243,16,419,121,1903,1599.0},
  {"sram_100",92,34,386,353,244,1,140,352,352,249.5},
  {"sram_100",92,34,386,353,244,4,140,102,408,302.7},
  {"sram_100",92,34,386,353,244,8,140,65,507,394.3},
  {"sram_100",92,34,386,353,244,16,140,44,645,511.5},
  {"ring_100",92,46,337,170,218,1,213,507,507,292.4},
  {"ring_100",92,46,337,170,218,4,213,142,566,335.3},
  {"ring_100",92,46,337,170,218,8,213,74,589,374.1},
  {"ring_100",92,46,337,170,218,16,213,41,640,440.1},
  {"sampler_1k",962,518,4832,2946,2878,1,258,662,662,525.2},
  {"sampler_1k",962,518,4832,2946,2878,4,258,180,717,579.9},
  {"sampler_1k",962,518,4832,2946,2878,8,258,104,821,684.8},
  {"sampler_1k",962,518,4832,2946,2878,16,258,65,1018,847.6},
  {"logic_1k",1046,523,4595,42879,6485,1,416,1180,1180,634.5},
  {"logic_1k",1046,523,4595,42879,6485,4,419,354,1409,773.6},
  {"logic_1k",1046,523,4595,42879,6485,8,422,226,1802,1024.7},
  {"logic_1k",1046,523,4595,42879,6485,16,424,160,2525,1532.1},
  {"sram_1k",1032,356,4124,9570,3176,1,141,346,346,240.6},
  {"sram_1k",1032,356,4124,9570,3176,4,140,100,397,284.8},
  {"sram_1k",1032,356,4124,9570,3176,8,140,61,479,357.1},
  {"sram_1k",1032,356,4124,9570,3176,16,141,42,637,495.3},
  {"ring_1k",972,486,3481,1818,2322,1,213,507,507,249.8},
  {"ring_1k",972,486,3481,1818,2322,4,213,142,566,286.7},
  {"ring_1k",972,486,3481,1818,2322,8,213,74,589,321.3},
  {"ring_1k",972,486,3481,1818,2322,16,213,41,640,381.1},
};
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e9+t.tv_nsec;}
static double per_ns; // turns of the stand-in loop a nanosecond
static double burn(long k,double s){ __asm__ volatile("":"+x"(s)); for(long i=0;i<k;i++)s=s*0.999999+1e-9; __asm__ volatile("":"+x"(s)); return s; }
static void calibrate(void){ double b=1e18; for(int r=0;r<20;r++){double t=now();burn(200000,1);t=now()-t;if(t<b)b=t;} per_ns=200000/b; }
static double spend(double ns,double s){ return burn((long)(ns*per_ns),s); }
#define AL __attribute__((aligned(128)))
typedef struct{ AL _Atomic long v; char pad[120]; } Flag;
#define LM 17
#define NM 600
#define ZM 8000
static int cpus[256],ncpu; static int T; static Flag fE[LM],fS[LM],ar[64],rel; // evaluated, swept: round numbers
static AL double X[LM][NM],V[LM][ZM],F[LM][ZM],H[LM][2*NM]; static AL double stage[64][ZM]; static double sinks[64][16];
static void wait_for(_Atomic long*p,long v){ int k=0; while(atomic_load_explicit(p,memory_order_acquire)<v){_mm_pause(); if(++k>20000){sched_yield();k=0;}} }
static void barrier(int id,long*e){ long x=++*e; if(id){atomic_store_explicit(&ar[id].v,x,memory_order_release);wait_for(&rel.v,x);} else {for(int i=1;i<T;i++)wait_for(&ar[i].v,x); atomic_store_explicit(&rel.v,x,memory_order_release);} }
static struct{int c,mode,rounds;} job; static pthread_barrier_t gate;
static void factor_(int c,int k){ double s=0; for(int i=0;i<CASES[c].nnz;i++)s+=V[k][i]; s=spend(CASES[c].pairs*PAIR_NS,s); for(int i=0;i<CASES[c].nz;i++)F[k][i]=1e-3+s*1e-12+i*1e-9; }
static void solve_(int c,int k,const double*in,double*out){ int n=CASES[c].n,nz=CASES[c].nz; double a=0,y[NM]; for(int i=0;i<n;i++)y[i]=.1+i*1e-4+X[k][i]*.25+(in?in[i]*.25+in[n+i]*.125:0); int j=0; for(int i=0;i<nz;i++){a=a*.5+F[k][i]*y[j]; y[j]+=a*1e-6; if(++j==n)j=0;} for(int i=0;i<n;i++)X[k][i]=y[i]; if(out)for(int i=0;i<n;i++){out[i]=y[i]*.3;out[n+i]=y[i]*.7;} }
static void lane_eval(int c,int k,double evals){ int N=CASES[c].N; double s=0; for(int i=0;i<CASES[c].n;i++)s+=X[k][i]; s=spend(evals*EVAL_NS+N*18.0,s); for(int i=0;i<CASES[c].nnz;i++)V[k][i]=s*1e-9+i; }
static void run(int id){ int c=job.c; long e=atomic_load(&rel.v); const int W=CASES[c].W; const int adv=(CASES[c].steps+CASES[c].rounds/2)/CASES[c].rounds; double evl=CASES[c].evals*CASES[c].N/CASES[c].lanes; 
  if(job.mode==0){ int nnz=CASES[c].nnz,lo=(long)nnz*id/T,hi=(long)nnz*(id+1)/T; int blk=(int)ceil(evl/8),mine=blk/T+(id<blk%T); // the plan: one step on T threads
    for(int r=0;r<job.rounds;r++){ double s=0; for(int i=0;i<CASES[c].n;i++)s+=X[0][i]; s=spend(mine*8*EVAL_NS+CASES[c].N*15.0/T,s); for(int i=lo;i<hi;i++)V[0][i]=s*1e-9+i; barrier(id,&e); if(!id){factor_(c,0);solve_(c,0,0,0);} barrier(id,&e); } return; }
  for(int r=1;r<=job.rounds;r++){ if(job.mode==1){ for(int k=id;k<W;k+=T){lane_eval(c,k,evl);factor_(c,k);} barrier(id,&e); }
    for(int k=id;k<W;k+=T){ if(job.mode==2){ if(k>=W-adv&&r>1)wait_for(&fS[W-1].v,r-1); /* a new step starts from the last update of the round before */ lane_eval(c,k,evl);factor_(c,k);} if(k)wait_for(&fS[k-1].v,r); solve_(c,k,k?H[k-1]:0,H[k]); atomic_store_explicit(&fS[k].v,r,memory_order_release); }
    if(job.mode==1)barrier(id,&e); else if(W>1)wait_for(&fS[0].v,r); } }
static double t0_,t1_; static void*thread(void*a){ int id=(int)(long)a; cpu_set_t s;CPU_ZERO(&s);CPU_SET(cpus[id],&s);pthread_setaffinity_np(pthread_self(),sizeof s,&s); pthread_barrier_wait(&gate); if(!id)t0_=now(); run(id); pthread_barrier_wait(&gate); if(!id)t1_=now(); return 0; }
static double go(int c,int mode,int t){ T=t; job.c=c;job.mode=mode;job.rounds=2000; memset(fS,0,sizeof fS); for(int i=0;i<64;i++)atomic_store(&ar[i].v,0); atomic_store(&rel.v,0); for(int k=0;k<LM;k++)for(int i=0;i<NM;i++)X[k][i]=.1+i*1e-4; pthread_barrier_init(&gate,0,t); pthread_t h[64]; for(long i=1;i<t;i++)pthread_create(&h[i],0,thread,(void*)i); thread(0); for(int i=1;i<t;i++)pthread_join(h[i],0); double u=0; for(int i=0;i<CASES[c].n;i++)u+=X[0][i]+X[CASES[c].W-1][i]; sinks[0][0]=u; return (t1_-t0_)/job.rounds*CASES[c].rounds/CASES[c].steps/1e3; }
int main(int ac,char**av){ int P=ac>1?atoi(av[1]):16; cpu_set_t s; sched_getaffinity(0,sizeof s,&s); for(int i=0;i<CPU_SETSIZE&&ncpu<256;i++)if(CPU_ISSET(i,&s))cpus[ncpu++]=i; if(P>ncpu)P=ncpu; if(P>63)P=63; calibrate(); int nc=sizeof CASES/sizeof*CASES,passes=ac>2?atoi(av[2]):5;
  if(ac>3){ for(int t=1;t<=P;t*=2){go(2,2,t); printf("%d threads: checksum %.17g\n",t,sinks[0][0]);} return 0; }
  printf("us an accepted step, median of %d; turns a ns %.3f\n",passes,per_ns);
  for(int c=0;c<nc;c+=4){ double b[8][64]; double base=1e18;int bt=0; for(int t=1;t<=P;t*=2){ double q[64]; for(int r=0;r<passes;r++)q[r]=go(c,0,t); for(int i=0;i<passes;i++)for(int j=i+1;j<passes;j++)if(q[j]<q[i]){double z=q[i];q[i]=q[j];q[j]=z;} if(q[passes/2]<base){base=q[passes/2];bt=t;} } (void)b;
    printf("%-12s plan %7.2f (%2d threads)",CASES[c].name,base,bt); for(int w=1;w<4;w++)for(int m=1;m<3;m++){ double best=1e18;int at=0; for(int t=2;t<=P;t*=2){ double q[64]; if(t>CASES[c+w].W)break; for(int r=0;r<passes;r++)q[r]=go(c+w,m,t); for(int i=0;i<passes;i++)for(int j=i+1;j<passes;j++)if(q[j]<q[i]){double z=q[i];q[i]=q[j];q[j]=z;} if(q[passes/2]<best){best=q[passes/2];at=t;} } printf(" | W%d %s %6.2f (%2d) x%.2f",CASES[c+w].W,m==1?"phased":"walking",best,at,base/best); } printf("\n");fflush(stdout); } }
