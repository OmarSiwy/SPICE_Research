// r5/window: Newton over a window of time steps on real circuits. VerA's BSIM4 (small's kern/libb4.so), ngspice's
// step control (dctran.c, cktterr.c), limiting (devsup.c) and tests (niconv.c). W=1 is ngspice's own loop.
// ./win <case> [W=8] [grid=known|strict|relax] [replay=1e-6] [log=file] [dump=file] ...
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <string>
#include <vector>
#include <map>
#include <array>
#include <algorithm>
#include <fstream>
#include <sstream>
#include <iostream>
using namespace std;
typedef double d; typedef vector<d> V; typedef vector<int> VI;
extern "C"{ size_t card_words(void); void card_init(d*); int card_set(d*,const char*,d); int card_finish(d*); void eval1(const d*,const d(*)[1],d(*)[1],unsigned short*); }
static d RELTOL=1e-3,VNTOL=1e-6,ABSTOL=1e-12,TRTOL=7,CHGTOL=1e-14;
struct Src{int node; bool dc; d v,p[7];};
static d pulse(const Src&s,d t){ if(s.dc)return s.v; d lo=s.p[0],hi=s.p[1],td=s.p[2],r=s.p[3],f=s.p[4],w=s.p[5],P=s.p[6]; d x=t-td; if(x>P)x-=P*floor(x/P); if(x<=0||x>=r+w+f)return lo; if(x>=r&&x<=r+w)return hi; if(x<r)return lo+(hi-lo)*x/r; return hi+(lo-hi)*(x-r-w)/f; }
struct Dev{int card,n[4]; int ty;}; struct Two{int a,b; d v;};
static vector<string> names; static map<string,int> id; static vector<Src> srcs; static vector<d*> cards; static VI cty; static vector<Dev> dev; static vector<Two> res,cap; static d tstep,tend; static int N,nu; // N nodes (0 = ground)
static VI isrc,unk; // per node: source index or -1; unknown index or -1
static V brk; static int WATCHN;
// ---- matrix: full CSR over nodes, LU over unknowns ----
static VI rp,ci,dgpos; static vector<array<int,16>> dpos; static vector<array<int,4>> rpos,cpos;
static int at(int r,int c){ for(int p=rp[r];p<rp[r+1];p++)if(ci[p]==c)return p; abort(); }
struct LU{ int n; VI perm,iperm; vector<VI> row; VI up,uj,lp,li; vector<int> ops; VI opstart; VI diag; VI amap; int nnz; long pairs=0; int levels=0; } lu;
static void symbolic(){ // minimum degree, static diagonal pivots, mirrored pattern
  int n=nu; vector<vector<int>> adj(n); for(int r=0;r<N;r++)if(unk[r]>=0)for(int p=rp[r];p<rp[r+1];p++){int c=ci[p]; if(c!=r&&unk[c]>=0){adj[unk[r]].push_back(unk[c]);adj[unk[c]].push_back(unk[r]);}}
  for(auto&a:adj){sort(a.begin(),a.end());a.erase(unique(a.begin(),a.end()),a.end());}
  lu.n=n; lu.perm.resize(n); lu.iperm.assign(n,-1); vector<char> done(n,0); vector<vector<int>> st(n); 
  // bucket heap
  vector<pair<int,int>> h; for(int i=0;i<n;i++)h.push_back({(int)adj[i].size(),i}); auto cmp=greater<pair<int,int>>(); make_heap(h.begin(),h.end(),cmp);
  for(int k=0;k<n;){ pop_heap(h.begin(),h.end(),cmp); auto t=h.back();h.pop_back(); int v=t.second; if(done[v]||t.first!=(int)adj[v].size())continue; done[v]=1; lu.perm[k]=v;lu.iperm[v]=k; st[k]=adj[v];
    for(int u:adj[v]){ vector<int> m; m.reserve(adj[u].size()+adj[v].size()); set_union(adj[u].begin(),adj[u].end(),adj[v].begin(),adj[v].end(),back_inserter(m)); m.erase(remove_if(m.begin(),m.end(),[&](int z){return z==u||z==v;}),m.end()); adj[u].swap(m); h.push_back({(int)adj[u].size(),u});push_heap(h.begin(),h.end(),cmp);} k++; }
  // storage: diag[k], then U(k,*) and L(*,k) mirrored
  lu.up.assign(n+1,0); lu.diag.resize(n); for(int k=0;k<n;k++){VI s; for(int u:st[k])s.push_back(lu.iperm[u]); sort(s.begin(),s.end()); st[k]=s; lu.up[k+1]=lu.up[k]+s.size();}
  int m=lu.up[n]; lu.uj.resize(m); for(int k=0;k<n;k++)copy(st[k].begin(),st[k].end(),lu.uj.begin()+lu.up[k]); lu.nnz=n+2*m; // values: [0,n) diag, n+e U, n+m+e L
  auto pos=[&](int r,int c){ if(r==c)return r; int k=min(r,c),o=max(r,c); int e=lower_bound(lu.uj.begin()+lu.up[k],lu.uj.begin()+lu.up[k+1],o)-lu.uj.begin(); return r<c?n+e:n+m+e; };
  for(int k=0;k<n;k++)for(int a=lu.up[k];a<lu.up[k+1];a++)for(int b=lu.up[k];b<lu.up[k+1];b++)lu.ops.push_back(pos(lu.uj[a],lu.uj[b]));
  lu.pairs=lu.ops.size(); lu.amap.assign(ci.size(),-1); for(int r=0;r<N;r++)if(unk[r]>=0)for(int p=rp[r];p<rp[r+1];p++)if(unk[ci[p]]>=0)lu.amap[p]=pos(lu.iperm[unk[r]],lu.iperm[unk[ci[p]]]);
  VI lv(n,0); for(int k=0;k<n;k++){for(int a=lu.up[k];a<lu.up[k+1];a++)lv[lu.uj[a]]=max(lv[lu.uj[a]],lv[k]+1); lu.levels=max(lu.levels,lv[k]+1);} }
static void factor(V&f){ int n=lu.n,m=lu.up[n]; const int*o=lu.ops.data(); for(int k=0;k<n;k++){ d p=1/f[k]; f[k]=p; int s=lu.up[k],e=lu.up[k+1]; for(int a=s;a<e;a++){ d l=f[n+m+a]*=p; for(int b=s;b<e;b++)f[*o++]-=l*f[n+b]; } } }
static void solve(const V&f,V&y){ int n=lu.n,m=lu.up[n]; for(int k=0;k<n;k++)for(int a=lu.up[k];a<lu.up[k+1];a++)y[lu.uj[a]]-=f[n+m+a]*y[k]; for(int k=n-1;k>=0;k--){d t=y[k];for(int a=lu.up[k];a<lu.up[k+1];a++)t-=f[n+a]*y[lu.uj[a]];y[k]=t*f[k];} }
// ---- step control, dctran.c ----
struct Ctl{ d t=0,delta=0,save=0,h1=0,h2=0; int order=1,ib=0; bool first=true; }; // state after a point is accepted, before the next is proposed
static d dmin,mbreak,tmaxs;
static bool ulps(d a,d b){ return fabs(a-b)<=100*2.3e-16*max(fabs(a),fabs(b)); }
static void propose(Ctl&c,d&h,int&order){ // the resume: block; leaves c with the step proposed
  c.delta=min(c.delta,tmaxs);
  while(c.ib+1<(int)brk.size()&&c.t>brk[c.ib]&&!ulps(c.t,brk[c.ib]))c.ib++;
  if(ulps(c.t,brk[c.ib])||brk[c.ib]-c.t<=dmin){ c.order=1; d nb=c.ib+1<(int)brk.size()?brk[c.ib+1]:tend; c.delta=min(c.delta,.1*min(c.save,nb-brk[c.ib])); if(c.first)c.delta/=10; }
  while(c.ib+1<(int)brk.size()&&(brk[c.ib]<=c.t+mbreak||ulps(brk[c.ib],c.t))&&brk[c.ib]<tend)c.ib++;
  if(c.t+c.delta>brk[c.ib]){c.save=c.delta;c.delta=brk[c.ib]-c.t;}
  h=c.delta; order=c.order; }
// after a converged attempt with bounds b1 (order 1) and b2 (order 2): true if accepted; next state in c
static bool verdict(Ctl&c,d h,d b1,d b2){ if(c.first){c.first=false; c.t+=h;c.h2=c.h1;c.h1=h; return true;}
  d nd=min(2*h,c.order==1?b1:b2); if(nd>.9*h){ if(c.order==1){ nd=min(2*h,b2); c.order=nd<=1.05*h?1:2; } c.t+=h; c.h2=c.h1;c.h1=h; c.delta=nd; return true; } c.delta=nd; return false; }
// ---- limiting, devsup.c ----
static d fetlim(d vn,d vo,d vto){ d hi=fabs(2*(vo-vto))+2,lo=fabs(vo-vto)+1,ox=vto+3.5,dv=vn-vo; if(vo>=vto){ if(vo>=ox){ if(dv<=0){ if(vn>=ox){if(-dv>lo)vn=vo-lo;}else vn=max(vn,vto+2);} else if(dv>=hi)vn=vo+hi; } else vn=dv<=0?max(vn,vto-.5):min(vn,vto+4); } else { if(dv<=0){if(-dv>hi)vn=vo-hi;} else {d t=vto+.5; if(vn<=t){if(dv>lo)vn=vo+lo;}else vn=t;} } return vn; }
static d limvds(d vn,d vo){ if(vo>=3.5){ if(vn>vo)vn=min(vn,3*vo+2); else if(vn<3.5)vn=max(vn,2.); } else vn=vn>vo?min(vn,4.):max(vn,-.5); return vn; }
static const d VT=0.025852, VC=VT*log(VT/(1.41421356*1e-14));
static d pnjlim(d vn,d vo,bool&chk){ if(vn>VC&&fabs(vn-vo)>2*VT){ if(vo>0){d a=(vn-vo)/VT; vn=a>0?vo+VT*(2+log(a-2)):vo-VT*(2+log(2-a));} else vn=VT*log(vn/VT); chk=true; } else if(vn<0){ d a=vo>0?-vo-1:2*vo-1; if(vn<a){vn=a;chk=true;} } return vn; }
// ---- a lane: one time step under iteration ----
struct Rec{ d v[4]; d o[45]; };
struct Lane{ Ctl in; d t,h,a,b; int order; V x,G,C,I,Q,Sh,f; vector<Rec> r; V qs,qi; /* devices' 5 charges at the evaluated point, and their currents */ V cq,ci_; int its=0; bool noncon=false,bad=false; V isrc; d worst=0; V dx; bool pred=false; bool evald=false; d b1=0,b2=0; int ev=0; V ff; d fa=0; };
static long EV=0,LIMS=0; static VI EVW; static int NOLIM=0;
static d DELTA=-1,CT=1; static int CLIP=0; static d vlo=1e9,vhi=-1e9;
static void load(Lane&L){ // evaluate, assemble; the parallel phase
  int nd=dev.size(); fill(L.G.begin(),L.G.end(),0);fill(L.C.begin(),L.C.end(),0);fill(L.I.begin(),L.I.end(),0);fill(L.Q.begin(),L.Q.end(),0);fill(L.Sh.begin(),L.Sh.end(),0); L.noncon=false; L.ev=0;
  for(int i=0;i<nd;i++){ const Dev&D=dev[i]; Rec&R=L.r[i]; d v[4]; for(int k=0;k<4;k++)v[k]=L.x[D.n[k]];
    d T=D.ty, vds=T*(v[0]-v[2]),vgs=T*(v[1]-v[2]),vbs=T*(v[3]-v[2]); d ods=T*(R.v[0]-R.v[2]),ogs=T*(R.v[1]-R.v[2]),obs=T*(R.v[3]-R.v[2]); d s0=vds,s1=vgs,s2=vbs; const d von=D.ty>0?.3:.35; bool chk=false;
    if(ods>=0){ d vgd=vgs-vds; vgs=fetlim(vgs,ogs,von); vds=vgs-vgd; vds=limvds(vds,ods);} else { d vgd=vgs-vds; vgd=fetlim(vgd,ogs-ods,von); vds=vgs-vgd; vds=-limvds(-vds,-ods); vgs=vgd+vds; }
    if(vds>=0)vbs=pnjlim(vbs,obs,chk); else {d vbd=pnjlim(vbs-vds,obs-ods,chk); vbs=vbd+vds;}
    if(NOLIM){vds=s0;vgs=s1;vbs=s2;chk=false;} if(chk)L.noncon=true; bool lim=fabs(vds-s0)>1e-12||fabs(vgs-s1)>1e-12||fabs(vbs-s2)>1e-12; if(lim){
#pragma omp atomic
LIMS++;
}
    d w[4]={v[0],v[1],v[2],v[3]}; if(lim){w[0]=v[2]+T*vds;w[1]=v[2]+T*vgs;w[3]=v[2]+T*vbs;}
    d m=0; for(int k=0;k<4;k++)m=max(m,fabs(w[k]-R.v[k])); bool flip=((w[0]>=w[2])!=(R.v[0]>=R.v[2]));
    if(!(DELTA>=0&&!lim&&m<=DELTA&&!flip)){ d xx[4][1]={{w[0]},{w[1]},{w[2]},{w[3]}}; unsigned short rg[1]; eval1(cards[D.card],xx,(d(*)[1])R.o,rg); for(int k=0;k<4;k++)R.v[k]=w[k]; L.ev++; }
    const d*o=R.o; d e[4],s[4]; for(int k=0;k<4;k++){e[k]=v[k]-R.v[k]; s[k]=w[k]-R.v[k];} // residual at x; state at w
    const auto&P=dpos[i]; d f[4],q[5],qx[5]; for(int r=0;r<4;r++){f[r]=o[r]; for(int c=0;c<4;c++)f[r]+=o[4+4*r+c]*e[c];} for(int z=0;z<5;z++){q[z]=qx[z]=o[20+z]; for(int c=0;c<4;c++){q[z]+=o[25+4*z+c]*s[c];qx[z]+=o[25+4*z+c]*e[c];} L.qs[5*i+z]=q[z];}
    d q4[4]={q[1]-q[4],q[0],-q[0]-q[1]-q[2]-q[3],q[2]+q[3]+q[4]},x4[4]={qx[1]-qx[4],qx[0],-qx[0]-qx[1]-qx[2]-qx[3],qx[2]+qx[3]+qx[4]};
    for(int r=0;r<4;r++){ int n=D.n[r]; L.I[n]+=f[r]; L.Q[n]+=q4[r]; L.Sh[n]+=x4[r]-q4[r]; for(int c=0;c<4;c++){ const d*k=o+25+c; d cc=r==0?k[4]-k[16]:r==1?k[0]:r==2?-k[0]-k[4]-k[8]-k[12]:k[8]+k[12]+k[16]; L.G[P[4*r+c]]+=o[4+4*r+c]; L.C[P[4*r+c]]+=cc; } } }
  for(size_t i=0;i<res.size();i++){ d g=1/res[i].v,u=g*(L.x[res[i].a]-L.x[res[i].b]); L.I[res[i].a]+=u;L.I[res[i].b]-=u; const auto&P=rpos[i]; L.G[P[0]]+=g;L.G[P[1]]-=g;L.G[P[2]]-=g;L.G[P[3]]+=g; }
  for(size_t i=0;i<cap.size();i++){ d c=cap[i].v,u=c*(L.x[cap[i].a]-L.x[cap[i].b]); L.cq[i]=u; L.Q[cap[i].a]+=u;L.Q[cap[i].b]-=u; const auto&P=cpos[i]; L.C[P[0]]+=c;L.C[P[1]]-=c;L.C[P[2]]-=c;L.C[P[3]]+=c; }
  L.its++; L.evald=true; }
static void factorLane(Lane&L){ fill(L.f.begin(),L.f.end(),0); for(size_t p=0;p<ci.size();p++)if(lu.amap[p]>=0)L.f[lu.amap[p]]+=L.G[p]+L.a*L.C[p]; for(int k=0;k<lu.n;k++)L.f[k]+=0; factor(L.f); }
// per charge currents and the bounds of cktterr.c, from the lane and three earlier points
struct Hist{ const V*q,*c; const V*qi,*ci; d h; };
static d terr(d q0,d q1,d q2,d q3,d i0,d i1,d h0,d h1,d h2,int order){ d vt=ABSTOL+RELTOL*max(fabs(i0),fabs(i1)), ct=RELTOL*max(max(fabs(q0),fabs(q1)),CHGTOL)/h0, tol=max(vt,ct),D; d a=(q0-q1)/h0,b=(q1-q2)/h1; if(order==1){D=(a-b)/(h0+h1); return TRTOL*tol/max(ABSTOL,.5*fabs(D));} d c=(q2-q3)/h2; a=(a-b)/(h0+h1); b=(b-c)/(h1+h2); D=(a-b)/(h0+h1+h2); return sqrt(TRTOL*tol/max(ABSTOL,.08333333333*fabs(D))); }
static void currents(Lane&L,const V&q1,const V&i1,const V&c1,const V&ci1){ for(size_t z=0;z<L.qs.size();z++)L.qi[z]=L.a*(L.qs[z]-q1[z])-L.b*i1[z]; for(size_t z=0;z<L.cq.size();z++)L.ci_[z]=L.a*(L.cq[z]-c1[z])-L.b*ci1[z]; }
static void bounds(Lane&L,const V*q[3],const V*c[3],const V&i1,const V&ci1,d h1,d h2){ d b1=1e300,b2=1e300; size_t nd=dev.size(); for(size_t i=0;i<nd;i++)for(int z=0;z<3;z++){ auto T=[&](const V&u){const d*p=&u[5*i]; return z==0?p[0]:z==1?p[1]-p[4]:p[2]+p[3]+p[4];}; d q0=T(L.qs),q1=T(*q[0]),q2=T(*q[1]),q3=T(*q[2]),j0=T(L.qi),j1=T(i1); b1=min(b1,terr(q0,q1,q2,q3,j0,j1,L.h,h1,h2,1)); b2=min(b2,terr(q0,q1,q2,q3,j0,j1,L.h,h1,h2,2)); }
  for(size_t i=0;i<cap.size();i++){ b1=min(b1,terr(L.cq[i],(*c[0])[i],(*c[1])[i],(*c[2])[i],L.ci_[i],ci1[i],L.h,h1,h2,1)); b2=min(b2,terr(L.cq[i],(*c[0])[i],(*c[1])[i],(*c[2])[i],L.ci_[i],ci1[i],L.h,h1,h2,2)); } L.b1=b1;L.b2=b2; }
static void spmv(const V&A,const V&x,V&y,d s){ for(int r=0;r<N;r++){d t=0;for(int p=rp[r];p<rp[r+1];p++)t+=A[p]*x[ci[p]];y[r]+=s*t;} }
struct Pt{ d t; V x,qs,qi,cq,ci_,Q,IQ; vector<Rec> r; };

#include <time.h>
static d now(){timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e6+t.tv_nsec*1e-3;}
typedef d v8 __attribute__((vector_size(64)));
static void factor8(vector<v8>&f){ int n=lu.n,m=lu.up[n]; const int*o=lu.ops.data(); for(int k=0;k<n;k++){ v8 p=1/f[k]; f[k]=p; int s=lu.up[k],e=lu.up[k+1]; for(int a=s;a<e;a++){ v8 l=f[n+m+a]*=p; for(int b=s;b<e;b++)f[*o++]-=l*f[n+b]; } } }
static void solve8(const vector<v8>&f,vector<v8>&y){ int n=lu.n,m=lu.up[n]; for(int k=0;k<n;k++){v8 yk=y[k];for(int a=lu.up[k];a<lu.up[k+1];a++)y[lu.uj[a]]-=f[n+m+a]*yk;} for(int k=n-1;k>=0;k--){v8 t=y[k];for(int a=lu.up[k];a<lu.up[k+1];a++)t-=f[n+a]*y[lu.uj[a]];y[k]=t*f[k];} }
static void bench(Lane&L){ // one lane's linear work, best of many, us
  V f0(lu.nnz,0.); for(size_t p=0;p<ci.size();p++)if(lu.amap[p]>=0)f0[lu.amap[p]]+=L.G[p]+L.a*L.C[p]; V f=f0,y(nu,1.),dx(N,1e-3),q(N),h(N),r(N,1.); vector<v8> g0(lu.nnz),g; for(int i=0;i<lu.nnz;i++)g0[i]=f0[i]-(v8){}; g=g0; vector<v8> y8(nu); d tf=1e9,t8=1e9,ts=1e9,ts8=1e9,tc=1e9,tt=1e9,sink=0;
  VI src(ci.size()); // compact: only the entries of unknown rows
  for(int R=0;R<4000;R++){ f=f0; d t=now(); factor(f); tf=min(tf,now()-t); if(R%8==0){memcpy(g.data(),g0.data(),sizeof(v8)*g.size()); t=now(); factor8(g); t8=min(t8,now()-t);} fill(y.begin(),y.end(),1e-6); t=now(); solve(f,y); ts=min(ts,now()-t); sink+=y[0]; if(R%8==0){for(auto&z:y8)z=(v8){}+1e-6; t=now(); solve8(g,y8); ts8=min(ts8,now()-t); sink+=y8[0][0];}
    t=now(); for(int i=1;i<N;i++){d z=0;for(int p=rp[i];p<rp[i+1];p++)z+=L.C[p]*dx[ci[p]]; q[i]=z;} for(int i=0;i<N;i++){h[i]=L.a*(q[i]-r[i])-L.b*h[i]; r[i]=L.I[i]-h[i];} tc=min(tc,now()-t); sink+=r[1];
    t=now(); int bad=0; for(int i=0;i<N;i++){d n=L.x[i]+dx[i]; bad|=fabs(dx[i])>1e-3*max(fabs(n),fabs(L.x[i]))+1e-6; r[i]=n;} tt=min(tt,now()-t); sink+=bad; }
  printf("us: factor %.2f  eight at once %.2f  solve %.2f  eight at once %.2f  carry %.2f  test %.2f  [%g]\n",tf,t8,ts,ts8,tc,tt,sink); }
static map<string,string> opt; static string O(const char*k,const char*v){auto i=opt.find(k);return i==opt.end()?v:i->second;}
int main(int ac,char**av){
  string cs=av[1]; for(int i=2;i<ac;i++){string s=av[i];auto e=s.find('=');opt[s.substr(0,e)]=s.substr(e+1);} int W=atoi(O("W","1").c_str()); string gm=O("grid","strict"); DELTA=atof(O("replay","-1").c_str()); CT=atof(O("ctol","1").c_str()); NOLIM=atoi(O("nolim","0").c_str()); CLIP=atoi(O("clip",W>1?"1":"0").c_str()); d PHI=atof(O("phi","1").c_str()); int TRUESRC=atoi(O("truesrc",W>1?"1":"0").c_str()); int QUAD=atoi(O("interp","3").c_str());
  // -- read --
  auto node=[&](const string&s){auto i=id.find(s);if(i!=id.end())return i->second;int k=names.size();names.push_back(s);id[s]=k;return k;}; node("0"); map<string,int> cid;
  ifstream f("decks/"+cs+".txt"); string ln; while(getline(f,ln)){ istringstream s(ln); string k; s>>k; if(k=="node"){string n;s>>n;node(n);} else if(k=="card"){ string n,m,w;int u;s>>n>>m>>u; d*c=(d*)aligned_alloc(64,(card_words()*8+63)/64*64); card_init(c); int ty=1; vector<pair<string,d>> geo,par; bool g=true; while(s>>w){ if(w=="geometry"){g=true;continue;} if(w=="parameters"){g=false;continue;} auto e=w.find('='); (g?geo:par).push_back({w.substr(0,e),atof(w.c_str()+e+1)}); } for(auto*v:{&par,&geo})for(auto&p:*v){ if(card_set(c,p.first.c_str(),p.second))printf("set? %s\n",p.first.c_str()); if(p.first=="type")ty=p.second; } if(card_finish(c))printf("finish?\n"); cid[n]=cards.size();cards.push_back(c);cty.push_back(ty);}
    else if(k=="vdc"){string a,b;d v;s>>a>>b>>v;Src q;q.node=node(a);q.dc=true;q.v=v;srcs.push_back(q);} else if(k=="vpulse"){string a,b;s>>a>>b;Src q;q.node=node(a);q.dc=false;for(d&v:q.p)s>>v;srcs.push_back(q);} else if(k=="r"||k=="c"){string a,b;d v;s>>a>>b>>v;(k=="r"?res:cap).push_back({node(a),node(b),v});} else if(k=="m"){string c;string n[4];s>>c>>n[0]>>n[1]>>n[2]>>n[3];Dev D;D.card=cid[c];D.ty=cty[D.card];for(int z=0;z<4;z++)D.n[z]=node(n[z]);dev.push_back(D);} else if(k=="tran")s>>tstep>>tend; }
  N=names.size(); isrc.assign(N,-1);unk.assign(N,-1); for(size_t i=0;i<srcs.size();i++){isrc[srcs[i].node]=i; const Src&s=srcs[i]; vlo=min(vlo,s.dc?s.v:min(s.p[0],s.p[1]));vhi=max(vhi,s.dc?s.v:max(s.p[0],s.p[1]));} vlo=min(vlo,0.); nu=0; for(int i=1;i<N;i++)if(isrc[i]<0)unk[i]=nu++;
  {vector<VI> r(N); for(int i=0;i<N;i++)r[i].push_back(i); for(auto&D:dev)for(int a:D.n)for(int b:D.n)r[a].push_back(b); for(auto*v:{&res,&cap})for(auto&e:*v){r[e.a].push_back(e.b);r[e.b].push_back(e.a);} rp.push_back(0); for(auto&a:r){sort(a.begin(),a.end());a.erase(unique(a.begin(),a.end()),a.end());ci.insert(ci.end(),a.begin(),a.end());rp.push_back(ci.size());}}
  for(auto&D:dev){array<int,16>P;for(int a=0;a<4;a++)for(int b=0;b<4;b++)P[4*a+b]=at(D.n[a],D.n[b]);dpos.push_back(P);} for(auto*v:{&res,&cap})for(auto&e:*v)(v==&res?rpos:cpos).push_back({at(e.a,e.a),at(e.a,e.b),at(e.b,e.a),at(e.b,e.b)});
  symbolic();
  tmaxs=min(tstep,tend/50); dmin=1e-11*tmaxs; mbreak=10*dmin;
  brk={0,tend}; for(auto&s:srcs)if(!s.dc)for(int n=0;;n++){d b=s.p[2]+n*s.p[6]; if(b>=tend)break; d e[4]={b,b+s.p[3],b+s.p[3]+s.p[5],b+s.p[3]+s.p[5]+s.p[4]}; for(d v:e)if(v<tend)brk.push_back(v);} sort(brk.begin(),brk.end()); {V u; for(d b:brk)if(u.empty()||b-u.back()>mbreak)u.push_back(b); u.back()=tend; brk=u;}
  // -- reference: ngspice's waveform of every node --
  vector<V> ref; V rt; { ifstream g("ref/"+cs+".wave"); getline(g,ln); istringstream s(ln); string w; VI col; s>>w; while(s>>w)col.push_back(id.at(w.substr(2,w.size()-3))); while(getline(g,ln)){ const char*p=ln.c_str();char*e; d v=strtod(p,&e); if(e==p)continue; rt.push_back(v); V x(N,0.); for(int c:col){p=e;x[c]=strtod(p,&e);} ref.push_back(x);} }
  vector<int> kord; // known grid: order of each step, from the step log
  V kh; { ifstream g("ref/"+cs+".steps"); d t,h; int o; string rest; map<d,int> m; while(g>>t>>h>>o){getline(g,rest); if(!m.count(t))m[t]=o; } for(size_t i=1;i<rt.size();i++){ auto it=m.find(rt[i]); kord.push_back(it==m.end()?1:it->second);} }
  size_t nd=dev.size(),nc=cap.size();
  vector<Pt> H(4); // H[0] newest accepted
  {Pt&p=H[0]; p.t=0;p.x=ref[0]; Lane L; auto sz=[&](Lane&L){L.x.assign(N,0);L.G.assign(ci.size(),0);L.C=L.G;L.I.assign(N,0);L.Q=L.Sh=L.I;L.r.resize(nd);L.qs.assign(5*nd,0);L.qi=L.qs;L.cq.assign(nc,0);L.ci_=L.cq;L.f.assign(lu.nnz,0);L.isrc.assign(srcs.size(),0);L.dx.assign(N,0);}; sz(L); L.x=p.x; for(size_t i=0;i<nd;i++){for(int k=0;k<4;k++)L.r[i].v[k]=p.x[dev[i].n[k]];} d sv=DELTA; DELTA=-1; load(L); DELTA=sv; p.qs=L.qs;p.qi=L.qi;p.cq=L.cq;p.ci_=L.ci_;p.Q=L.Q;p.IQ.assign(N,0);p.r=L.r;} H[1]=H[2]=H[3]=H[0]; EV=0;LIMS=0;
  auto mk=[&]{Lane L; L.x.assign(N,0);L.G.assign(ci.size(),0);L.C=L.G;L.I.assign(N,0);L.Q=L.Sh=L.I;L.r.resize(nd);L.qs.assign(5*nd,0);L.qi=L.qs;L.cq.assign(nc,0);L.ci_=L.cq;L.f.assign(lu.nnz,0);L.isrc.assign(srcs.size(),0);L.dx.assign(N,0);return L;};
  Ctl c0; c0.t=0; c0.delta=min(tend/100,tstep)/10; c0.save=tend/50; c0.h1=c0.h2=tmaxs; c0.first=true;
  bool known=gm=="known",relax=gm=="relax"; size_t kpos=0; vector<Lane> X; long rounds=0,laneRounds=0,rej=0,acc=0,retimed=0,nonc=0; bool atEnd=false; FILE*lg=opt.count("log")?fopen(O("log","").c_str(),"w"):0; vector<V> out; V ot; vector<int> oits; d lastb=1e300; map<int,int> blk; int SEG=atoi(O("seg","0").c_str()); d JOIN=atof(O("join","0").c_str()); int CHORD=atoi(O("chord","0").c_str()); int THR=atoi(O("threads","1").c_str()); long firstTry=0,brfail=0; int BR=atoi(O("branch","1").c_str());
  if(known)tend=rt.back();
  auto setT=[&](Lane&L,const Ctl&c){ L.in=c; if(!known){propose(L.in,L.h,L.order); L.t=L.in.t+L.h;} L.a=L.order==1?1/L.h:2/L.h; L.b=L.order==1?0:1; };
  auto forecast=[&](Ctl c,d h,const Lane*ev)->Ctl{ // state after this lane if it is accepted with the bounds known so far
    d b1,b2; if(ev&&ev->evald&&ev->its>=1){b1=ev->b1;b2=ev->b2; if(relax){b1*=PHI;b2*=PHI;} } else {b1=1e300; b2=max(lastb*PHI,h);} Ctl s=c; if(!verdict(s,h,max(b1,.91*h),b2)){} return s; };
  auto trajectory=[&](d t,V&x,const vector<pair<d,const V*>>&P){ // local Lagrange interpolation or linear extrapolation
    int n=P.size(); if(t>P[n-1].first){ d t1=P[n-1].first,t0=P[n-2].first,u=(t-t1)/(t1-t0); if(t1<=t0)u=0; for(int i=0;i<N;i++)x[i]=(*P[n-1].second)[i]+u*((*P[n-1].second)[i]-(*P[n-2].second)[i]); return; }
    int k=1; while(k<n-1&&P[k].first<t)k++; int lo=max(0,k-QUAD/2-(QUAD>1?0:0)-1),hi=min(n-1,lo+QUAD); if(QUAD==1){lo=k-1;hi=k;} // points lo..hi, dropping coincident times
    vector<int> ix; for(int i=lo;i<=hi;i++)if(ix.empty()||P[i].first>P[ix.back()].first)ix.push_back(i); fill(x.begin(),x.end(),0.); for(int a:ix){d w=1;for(int b:ix)if(a!=b)w*=(t-P[b].first)/(P[a].first-P[b].first); const V&v=*P[a].second; for(int i=0;i<N;i++)x[i]+=w*v[i];} };
  auto srcset=[&](Lane&L){ for(size_t i=0;i<srcs.size();i++)L.x[srcs[i].node]=pulse(srcs[i],L.t); };
  Ctl front=c0; int maxround=4000000;
  while(true){
    // -- fill the window --
    while((int)X.size()<W){ if(JOIN>0&&!X.empty()&&!(X.back().its>=1&&X.back().worst<JOIN))break; if(!X.empty()&&(known?kpos+X.size()>=kord.size():X.back().t>=tend*(1-1e-12)))break; if(X.empty()&&(known?kpos>=kord.size():(ulps(front.t,tend)))){atEnd=true;break;}
      Lane L=mk(); if(known){ size_t k=kpos+X.size(); L.t=rt[k+1]; L.h=rt[k+1]-rt[k]; L.order=kord[k]; setT(L,front);} else setT(L,X.empty()?front:forecast(X.back().in,X.back().h,&X.back()));
      // guess: straight line through the two points before it
      const V&p=X.empty()?H[0].x:X.back().x,&q=X.size()>=2?X[X.size()-2].x:X.size()==1?H[0].x:H[1].x; d hp=X.empty()?(H[0].t-H[1].t):X.back().h; bool ex=!(acc==0&&X.empty())&&hp>0; d u=ex?L.h/hp:0; for(int i=0;i<N;i++){L.x[i]=p[i]+u*(p[i]-q[i]); if(CLIP&&unk[i]>=0)L.x[i]=min(max(L.x[i],min(vlo-.1,H[0].x[i])),max(vhi+.1,H[0].x[i]));} if(TRUESRC)srcset(L);
      L.r=X.empty()?H[0].r:X.back().r; X.push_back(L); }
    if(atEnd)break; if(rounds>maxround){printf("STUCK\n");break;}
    // -- parallel phase --
    int m=X.size(); long e0=EV; int evmax=0; { EVW.assign(m,0); 
#pragma omp parallel for num_threads(THR) schedule(dynamic,1)
      for(int k=0;k<m;k++){Lane&L=X[k];load(L);if(!CHORD||L.its==1||L.ff.empty()||L.fa!=L.a){factorLane(L);if(CHORD){L.ff=L.f;L.fa=L.a;}}else L.f=L.ff;} for(auto&L:X){evmax=max(evmax,L.ev);EV+=L.ev;} } rounds++; laneRounds+=m; if(opt.count("bench")&&rounds==60){load(X[0]);bench(X[0]);return 0;}
    // -- bounds of every lane from the present iterates (parallel in practice: each needs only its neighbours' charges; the currents recur) --
    for(int k=0;k<m;k++){ auto P=[&](int j)->const V&{return k-j>=0?X[k-j].qs:H[j-k-1].qs;}; auto PC=[&](int j)->const V&{return k-j>=0?X[k-j].cq:H[j-k-1].cq;}; const V&i1=k?X[k-1].qi:H[0].qi,&c1=k?X[k-1].ci_:H[0].ci_; currents(X[k],P(1),i1,PC(1),c1); if(!known){ const V*q[3]={&P(1),&P(2),&P(3)},*c[3]={&PC(1),&PC(2),&PC(3)}; bounds(X[k],q,c,i1,c1,X[k].in.h1,X[k].in.h2);} }
    if(opt.count("mats")&&rounds==atoi(O("mats","0").c_str())){FILE*o=fopen("out/mats.txt","w");fprintf(o,"%d %d %d\n",N,m,(int)ci.size());for(int i=0;i<N;i++)for(int p=rp[i];p<rp[i+1];p++)fprintf(o,"%d %d\n",unk[i],unk[ci[p]]);for(auto&L:X){fprintf(o,"%.17g %.17g\n",L.a,L.b);for(size_t p=0;p<ci.size();p++)fprintf(o,"%.17g %.17g\n",L.G[p],L.C[p]);}fclose(o);return 0;}
    // -- the sequential sweep --
    V dQ(N,0.),dIQ(N,0.); V Q1=H[0].Q,IQ1=H[0].IQ; int ret=0; bool cont=true; int cut=-1; Ctl nf=front; bool rejd=false;
    vector<V> xn(m);
    for(int k=0;k<m;k++){ Lane&L=X[k]; if(SEG>0&&k%SEG==0){fill(dQ.begin(),dQ.end(),0.);fill(dIQ.begin(),dIQ.end(),0.);} V IQ(N),r(N); for(int i=0;i<N;i++){IQ[i]=L.a*(L.Q[i]-Q1[i])-L.b*IQ1[i]; r[i]=L.I[i]+IQ[i]+L.a*L.Sh[i]-L.a*dQ[i]-L.b*dIQ[i];}
      V dx(N,0.); for(size_t i=0;i<srcs.size();i++)dx[srcs[i].node]=pulse(srcs[i],L.t)-L.x[srcs[i].node]; V rr=r; { for(int i=0;i<N;i++)if(unk[i]>=0)for(int p=rp[i];p<rp[i+1];p++)if(isrc[ci[p]]>=0)rr[i]+=(L.G[p]+L.a*L.C[p])*dx[ci[p]]; }
      V y(nu); for(int i=0;i<N;i++)if(unk[i]>=0)y[lu.iperm[unk[i]]]=-rr[i]; solve(L.f,y); for(int i=0;i<N;i++)if(unk[i]>=0)dx[i]=y[lu.iperm[unk[i]]];
      bool ok=true; d worst=0; for(int i=1;i<N;i++){d nw=L.x[i]+dx[i],tol=CT*(RELTOL*max(fabs(nw),fabs(L.x[i]))+VNTOL); d z=fabs(dx[i])/tol; if(!(z<=worst))worst=z;} ok=worst<=1; L.worst=worst; L.dx=dx;
      for(size_t i=0;i<srcs.size();i++){int s=srcs[i].node; d t=r[s]; for(int p=rp[s];p<rp[s+1];p++)t+=(L.G[p]+L.a*L.C[p])*dx[ci[p]]; t=-t; if(!(fabs(t-L.isrc[i])<=RELTOL*max(fabs(t),fabs(L.isrc[i]))+ABSTOL)&&CT==1){if(ok&&L.its>=2&&cont)brfail++; if(BR)ok=false;} L.isrc[i]=t;}
      if(k==ret&&L.its>=2&&cont&&worst>1){int wi=0;d ww=0;for(int i=1;i<N;i++){d nw=L.x[i]+dx[i],z=fabs(dx[i])/(RELTOL*max(fabs(nw),fabs(L.x[i]))+VNTOL);if(z>ww){ww=z;wi=i;}} blk[wi]++;} if(L.noncon||L.its<2)ok=false; if(L.its==1&&worst<=1)firstTry++;
      if(ok&&cont){ // converged on ngspice's own test, against the published points before it
        Ctl s=L.in; bool good=known||verdict(s,L.h,L.b1,L.b2);
        if(good){ ret=k+1; nf=s; Q1=L.Q; IQ1=IQ; fill(dQ.begin(),dQ.end(),0.);fill(dIQ.begin(),dIQ.end(),0.); xn[k]=L.x; L.f=IQ; if(!known){lastb=L.b2;}
          if(!known&&k+1<m){ // does the next lane stand on the grid this acceptance implies?
            if(!relax){ Ctl z=s; d h;int o; propose(z,h,o); if(!(fabs(z.t+h-X[k+1].t)<=1e-9*h&&o==X[k+1].order)){cont=false;cut=k+1;} } }
          continue; }
        rejd=true; rej++; nf=s; if(s.delta<=dmin){printf("step too small\n");return 1;} cont=false; cut=k; }
      else if(L.its>100&&cont){ rejd=true;rej++;nonc++; Ctl z=L.in; z.delta=L.h/8; z.order=1; nf=z; cut=k; cont=false; }
      else cont=false;
      // carry the update to the next step
      V nq=L.Sh; spmv(L.C,dx,nq,1); V ni(N); for(int i=0;i<N;i++)ni[i]=L.a*(nq[i]-dQ[i])-L.b*dIQ[i]; dQ=nq;dIQ=ni; Q1=L.Q;IQ1=IQ; xn[k]=L.x; for(int i=0;i<N;i++)xn[k][i]+=dx[i]; if(CLIP&&k>ret)for(int i=0;i<N;i++)if(unk[i]>=0)xn[k][i]=min(max(xn[k][i],vlo-vhi),2*vhi); }
    if(opt.count("trace")&&rounds>=atoi(O("trace","0").c_str())&&rounds<atoi(O("trace","0").c_str())+30){ printf("r%ld ret %d:",rounds,ret); for(auto&L:X){int wi=0;d ww=0;for(int i=1;i<N;i++){d z=fabs(L.dx[i])/(RELTOL*fabs(L.x[i])+VNTOL);if(z>ww){ww=z;wi=i;}} printf(" [%d t%.4g h%.3g o%d %s x%.5f d%.1e w%.1e%s]",L.its,L.t*1e12,L.h*1e12,L.order,names[wi].c_str(),L.x[wi],L.dx[wi],L.worst,L.noncon?"N":"");} printf("\n");}
    if(lg){fprintf(lg,"%d %ld %d %d %d",m,EV-e0,evmax,ret,rejd);for(int k=0;k<m;k++)fprintf(lg," %d",X[k].ev);fprintf(lg,"\n");}
    // -- retire --
    vector<pair<d,const V*>> P0; vector<V> keep; V kt; keep.reserve(m+4); for(int j=2;j>=0;j--){keep.push_back(H[j].x);kt.push_back(H[j].t);} for(int k=0;k<m;k++){keep.push_back(xn[k]);kt.push_back(X[k].t);} 
    for(int k=0;k<ret;k++){ Lane&L=X[k]; H[3]=std::move(H[2]);H[2]=std::move(H[1]);H[1]=std::move(H[0]); Pt p; p.t=known?L.t:L.in.t+L.h; p.x=L.x;p.qs=L.qs;p.qi=L.qi;p.cq=L.cq;p.ci_=L.ci_;p.Q=L.Q;p.IQ=L.f;p.r=L.r; H[0]=std::move(p); acc++; oits.push_back(L.its); out.push_back(H[0].x); ot.push_back(H[0].t); }
    if(ret||rejd)front=nf; kpos+=ret;
    vector<Lane> Y(make_move_iterator(X.begin()+ret),make_move_iterator(X.end())); 
    for(size_t k=0;k<Y.size();k++){Y[k].x=xn[ret+k];Y[k].f.assign(lu.nnz,0.);} X.swap(Y);
    // -- the grid of what stays --
    if(!known&&!X.empty()){ 
      if(W==1){ if(rejd){ Lane&L=X[0]; Ctl z=front; setT(L,z); d u=(H[0].t>H[1].t)?L.h/(H[0].t-H[1].t):0; for(int i=0;i<N;i++)L.x[i]=H[0].x[i]+u*(H[0].x[i]-H[1].x[i]); L.r=H[0].r; L.its=0; } }
      else { size_t i=0; for(size_t j=0;j<keep.size();j++)if(j==0||kt[j]>kt[j-1])P0.push_back({kt[j],&keep[j]});
        bool changed=false; Ctl prev=front; for(;i<X.size();i++){ Lane&L=X[i]; Ctl want=i?forecast(X[i-1].in,X[i-1].h,&X[i-1]):front; bool move=changed; 
            if(!move&&i==0&&(rejd||(!relax&&cut==ret&&ret>0)))move=true;
            if(!move&&i>0){ Ctl z=want; d h;int o; propose(z,h,o); const Lane&K=X[i-1]; bool wouldFail=min(2*K.h,K.in.order==1?K.b1:K.b2)<=.9*K.h&&K.worst<30&&K.its>=1&&!K.noncon; if(wouldFail){ /* the lane before will be rejected: shorten it now */ Lane&M=X[i-1]; Ctl s=M.in; s.delta=max(K.in.order==1?K.b1:K.b2,.1*M.h); if(i-1==0||true){ Ctl q=s; d hh;int oo; propose(q,hh,oo); if(hh<M.h*.95){ M.in=q;M.h=hh;M.order=oo;M.t=q.t+hh;M.a=oo==1?1/hh:2/hh;M.b=oo==1?0:1; trajectory(M.t,M.x,P0); srcset(M); retimed++; changed=true; move=true; want=forecast(M.in,M.h,0);} } }
              else if(!relax&&fabs(h-L.h)>1e-3*L.h&&K.worst<30)move=true; else if(relax&&h>1.5*L.h&&K.worst<30)move=true; else if(relax&&h<.8*L.h&&K.worst<30)move=true; }
            if(move){ d ot_=L.t; int oo=L.order; setT(L,want); if(fabs(L.t-ot_)>1e-9*L.h||oo!=L.order){ trajectory(L.t,L.x,P0); if(CLIP)for(int q=0;q<N;q++)if(unk[q]>=0)L.x[q]=min(max(L.x[q],min(vlo-.1,H[0].x[q])),max(vhi+.1,H[0].x[q])); srcset(L); retimed++; L.evald=false; } changed=true; }
            if(L.t>tend*(1+1e-12)||(i>0&&X[i-1].t>=tend*(1-1e-12))){X.resize(i);break;} } } }
  }
  if(opt.count("dump")){FILE*o=fopen(O("dump","").c_str(),"w"); for(size_t k=0;k<ot.size();k++){fprintf(o,"%.17g",ot[k]);for(int i=1;i<N;i++)fprintf(o," %.17g",out[k][i]);fprintf(o,"\n");}fclose(o);}
  // -- against ngspice's points: same grid, or linear interpolation --
  d e=0,eg=0; bool same=ot.size()+1==rt.size(); for(size_t k=0;k<ot.size();k++){ if(same&&fabs(ot[k]-rt[k+1])>1e-6*tmaxs)same=false; }
  if(same){for(size_t k=0;k<ot.size();k++)for(int i=1;i<N;i++)e=max(e,fabs(out[k][i]-ref[k+1][i]));} else for(size_t k=0;k<ot.size();k++){ size_t j=upper_bound(rt.begin(),rt.end(),ot[k])-rt.begin(); if(j>=rt.size())j=rt.size()-1; if(!j)j=1; d u=(ot[k]-rt[j-1])/(rt[j]-rt[j-1]); for(int i=1;i<N;i++)eg=max(eg,fabs(out[k][i]-(ref[j-1][i]+u*(ref[j][i]-ref[j-1][i])))); }
  if(opt.count("who")){vector<pair<int,int>> z;for(auto&p:blk)z.push_back({p.second,p.first});sort(z.rbegin(),z.rend());for(size_t i=0;i<z.size()&&i<8;i++)printf("%s:%d ",names[z[i].second].c_str(),z[i].first);printf("\n");}
  double si=0; for(int z:oits)si+=z;
  printf("%-15s W=%-3d %-6s dev %zu unk %d nnzA %zu pairs %ld lunz %d lev %d | acc %ld rej %ld (nc %ld) rounds %ld lanes %ld evals/dev %.1f its/step %.2f retimed %ld lim %ld br %ld | %s %.2e V\n",cs.c_str(),W,gm.c_str(),nd,nu,ci.size(),lu.pairs,lu.nnz,lu.levels,acc+1,rej,nonc,rounds,laneRounds,(d)EV/nd,si/max(1ul,oits.size()),retimed,LIMS,brfail,same?"same grid":"interp",same?e:eg);
}
