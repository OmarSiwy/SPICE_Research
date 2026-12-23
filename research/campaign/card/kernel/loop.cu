// Card run 3: the whole time loop of a circuit, living on the card. A window of steps is evaluated, assembled, solved at
// once (GMRES over all steps, blocks of at most two unknowns coupled in time), tested, published and moved along; the host
// keeps the clock and reads a few numbers a step. The same source builds without a card, to be checked step by step:
//   nvcc -O3 -std=c++17 --extended-lambda loop.cu -lcuda          LOOP_TABLES=logic_10k_cards.f64 loop <problem> <width> <bsim4 image> [testbed's waveform]
//   the same with -DTALLY: where the time goes, by kernel
//   g++ -O2 -std=c++17 -x c++ loop.cu -x none libmodel.so                loop <problem> <width> - [testbed's waveform]
// Input: cg-couple's `problem=` file. What differs from the testbed: the threshold of DEVfetlim is the card's at zero bias
// (it bends the path of an iteration, not where it ends).
// A chain through time is a warp's, a step a thread, so a card takes widths up to 32. First run on one, and what it changed: ../3070/README.md.
// Kill line, before the first run on a card: logic_10k's loop over 80 ms on an H100, or other steps than the testbed's, or
// a node over 1e-5 V from the testbed's waveform.
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <string>
#include <vector>
typedef double R;
typedef float Half;                       // the linear system alone: its answer corrects a residual that is summed in R. Its basis is R: one pass of Gram-Schmidt loses the square of the reduction
const int PARTS = 64, MOST = 40, PER = 256, OUT = 19, IN = 16, TABLE = 259, KEEP = 14;
static double now() { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

#ifdef __CUDACC__
#include <cuda.h>
#include <cuda_runtime.h>
#define HD __host__ __device__ __forceinline__
#define ok(e) do { auto c_ = (e); if ((int)c_ != 0) { std::fprintf(stderr, "%s: error %d\n", #e, (int)c_); std::exit(1); } } while (0)
#ifdef TALLY                             // the card's own clock after every launch and copy; the time since the last one is its
static std::vector<std::pair<std::string, cudaEvent_t>> marks; static bool idle = true;
static void mark(const char* name) { cudaEvent_t e; ok(cudaEventCreate(&e)); ok(cudaEventRecord(e)); marks.push_back({name, e}); }
static void turn() { if (idle) mark("(the host's turn)"); idle = false; }
static void tally(long rounds) {
    std::map<std::string, std::pair<int, double>> sum; float ms; for (size_t i = 1; i < marks.size(); i++) { ok(cudaEventElapsedTime(&ms, marks[i - 1].second, marks[i].second)); auto& t = sum[marks[i].first]; t.first++; t.second += ms; }
    if (rounds) for (auto& [name, t] : sum) std::printf("TALLY %8.3f ms %6d times %8.2f us each  %.60s\n", t.second, t.first, 1e3 * t.second / t.first, name.c_str());
    marks.clear();
}
#else
#define mark(name)
#define turn()
#define tally(rounds)
#endif
template <class F> __global__ void each_(F f, int count) { const int i = blockIdx.x * PER + threadIdx.x; if (i < count) f(i); }
#define EACH(count, body) do { const int c__ = (count); if (c__ > 0) { auto f__ = [=] __device__(int i) { body; }; turn(); each_<<<(c__ + PER - 1) / PER, PER>>>(f__, c__); mark(#body); } } while (0)
template <class T> T* room(size_t c) { void* p; ok(cudaMalloc(&p, c * sizeof(T))); ok(cudaMemset(p, 0, c * sizeof(T))); return (T*)p; }
template <class T> T* near(size_t c) { void* p; ok(cudaHostAlloc(&p, c * sizeof(T), 0)); std::memset(p, 0, c * sizeof(T)); return (T*)p; }
template <class T> void up(T* to, const T* from, size_t c) { turn(); ok(cudaMemcpyAsync(to, from, c * sizeof(T), cudaMemcpyHostToDevice)); mark("(to the card)"); }
template <class T> void down(T* to, const T* from, size_t c) { ok(cudaMemcpyAsync(to, from, c * sizeof(T), cudaMemcpyDeviceToHost)); mark("(to the host)"); }
static void wait() { ok(cudaDeviceSynchronize());
#ifdef TALLY
    idle = true;
#endif
}
#else
#define HD inline
#define EACH(count, body) do { const int c__ = (count); for (int i = 0; i < c__; i++) { body; } } while (0)
template <class T> T* room(size_t c) { return (T*)std::calloc(c, sizeof(T)); }
template <class T> T* near(size_t c) { return room<T>(c); }
template <class T> void up(T* to, const T* from, size_t c) { std::memcpy(to, from, c * sizeof(T)); }
template <class T> void down(T* to, const T* from, size_t c) { std::memcpy(to, from, c * sizeof(T)); }
static void wait() {}
#define tally(rounds)
extern "C" void evaluate(const double*, int, size_t, const double (*)[4], double (*)[40]);
#endif
HD void most(R* cell, R v) {        // of values not below zero; their bits are in the same order
    if (v != v) v = 1e300;
#ifdef __CUDA_ARCH__
    unsigned long long b; memcpy(&b, &v, 8); if (v > *(volatile R*)cell) atomicMax((unsigned long long*)cell, b);
#else
    if (v > *cell) *cell = v;
#endif
}
HD void least(R* cell, R top, R under, int root) {      // of top / under or its root; divides only when it may be the least
    const R now = *cell; if (top > (root ? now * now : now) * under * (1 + 1e-14)) return;
    R v = root ? sqrt(top / under) : top / under; if (v != v) v = 0;
#ifdef __CUDA_ARCH__
    unsigned long long b; memcpy(&b, &v, 8); atomicMin((unsigned long long*)cell, b);
#else
    if (v < *cell) *cell = v;
#endif
}
HD R larger(R a, R b) { return a > b ? a : b; }
HD R smaller(R a, R b) { return a < b ? a : b; }

// ---- the circuit and the state, as the kernels see them ----

// What the host sends each round; k is a lane's place in the window, a slot its place in the pools.
struct Op { int kind, slot, count, from[4]; R weight[4]; };                     // 0: clip far out; 1: move; 2: join (from: one, two; weight[0]: slope)
struct Round {
    int slot[256], one[256], two[256], three[256];
    R a[256], q1[256], i1[256], per[6][256], solution[MOST];          // per: 1 over the last three steps, over two and two of them, over all
    int ops; Op op[512];
    int retired, from_step;
};
// A chain through time: one body, two schedules. On a card a warp shares it, a step a thread; a processor walks it.
#ifdef __CUDACC__
const int TOGETHER = 32;
#define STEPS(w) const int k = i % 32; if (k < (w))
#else
const int TOGETHER = 1;
#define STEPS(w) for (int k = 0; k < (w); k++)
#endif
template <class T> struct Current { T now, past; };
// The current of a charge at step k: a c + q1 (charge before) + i1 (current before); c0 and i0 are those before the first step.
template <class T> HD Current<T> through(const Round& r, int w, int k, T c, T& c0, T& i0) {
#ifdef __CUDA_ARCH__                    // all steps at once: after d = 1, 2, 4, ... a thread holds the sum over its last 2 d steps
    const unsigned all = ~0u >> (32 - w); const T last = __shfl_up_sync(all, c, 1); T t = k ? (T)r.i1[k] : 0, now = (T)r.a[k] * c + (T)r.q1[k] * (k ? last : c0) + (k ? 0 : (T)r.i1[0] * i0);
    for (int d = 1; d < w; d *= 2) { const T t1 = __shfl_up_sync(all, t, d), before = __shfl_up_sync(all, now, d); if (k >= d) { now += t * before; t *= t1; } }
    const T past = __shfl_up_sync(all, now, 1); return {now, k ? past : i0};
#else
    const T past = i0; i0 = (T)r.a[k] * c + (T)r.q1[k] * c0 + (T)r.i1[k] * past; c0 = c; return {i0, past};
#endif
}
struct View {
    int N, n, D, S, P, blocks, entries;                                         // nodes, unknowns, devices, sources, slots
    const int *node, *sign, *threshold_of, *node_of, *start, *column, *diagonal, *block, *source_of;   // node[4 * d + t]
    const R *threshold;
    const int *g_start, *g_item, *c_start, *c_item;                             // per entry: 2 * (device * OUT + output) + negative
    const int *at_start, *at_item;                                              // per unknown: 4 * device + terminal
    const int *chunk_start, *chunk_item, *source_chunk; int chunks;
    R *x, *Q, *I, *site_q, *site_i, *point;                                     // pools: [row * P + slot]; sites gate, drain, bulk; point[(4 * d + t) * P + slot]
    R *in, *out, *F, *T, *stat, *shift, *source_x; Half *G, *C, *inverse, *within, *scale, *dx; int stride;
    R *part, *sums;                                                             // of the source nodes: [chunk * w + k][2], [s * w + k][2]
    Half* Z; R *V, *w, *parts, *worst, *bound; int *limited;      // bound[2 * k]
    R *kept;                                                                    // published points: [node * steps + step]
    int kept_steps, w_; const Round* r;
};
HD void currents(const R* o, size_t s, R d, R g, R b, R* f) { f[0] = o[2 * s] * d + o[3 * s] * g + o[4 * s] * b; f[1] = 0; f[3] = o[5 * s] * d + o[6 * s] * b; f[2] = -(f[0] + f[3]); }
HD void charges(const R* o, size_t s, R d, R g, R b, R* q) {
    q[0] = o[10 * s] * d + o[11 * s] * g + o[12 * s] * b; q[1] = o[13 * s] * d + o[14 * s] * g + o[15 * s] * b; q[3] = o[16 * s] * d + o[17 * s] * g + o[18 * s] * b; q[2] = -(q[0] + q[1] + q[3]);
}

// ---- ngspice's limiting (devsup.c, b4ld.c), as in the testbed's device.cpp ----
HD R limit_gate(R now, R old, R von) {
    const R high = fabs(2 * (old - von)) + 2, low = fabs(old - von) + 1, cut = von + 3.5, d = now - old;
    if (old >= von) {
        if (old >= cut) { if (d <= 0) { if (now >= cut) { if (-d > low) now = old - low; } else now = larger(now, von + 2); } else if (d >= high) now = old + high; }
        else now = d <= 0 ? larger(now, von - .5) : smaller(now, von + 4);
    } else if (d <= 0) { if (-d > high) now = old - high; }
    else if (now <= von + .5) { if (d > low) now = old + low; } else now = von + .5;
    return now;
}
HD R limit_drain(R now, R old) {
    if (old >= 3.5) { if (now > old) now = smaller(now, 3 * old + 2); else if (now < 3.5) now = larger(now, 2.); }
    else now = now > old ? smaller(now, 4.) : larger(now, -.5);
    return now;
}
HD R limit_junction(R now, R old, int& limited) {
    const R vt = 0.025852, critical = vt * log(vt / (1.41421356 * 1e-14));
    if (now > critical && fabs(now - old) > 2 * vt) {
        if (old > 0) { const R a = (now - old) / vt; now = a > 0 ? old + vt * (2 + log(a - 2)) : old - vt * (2 + log(2 - a)); } else now = vt * log(now / vt);
        limited = 1;
    } else if (now < 0) { const R low = old > 0 ? -old - 1 : 2 * old - 1; if (now < low) { now = low; limited = 1; } }
    return now;
}

// ---- the kernels: one call an index ----
HD void take_point(const View& s, int i) {                                      // (device, lane): the point to evaluate at
    const int w = s.w_, d = i / w, k = i % w, slot = s.r->slot[k]; const R sign = s.sign[d], von = s.threshold[s.threshold_of[d]];
    R x[4], old[4], p[4]; for (int t = 0; t < 4; t++) { x[t] = s.x[(size_t)s.node[4 * d + t] * s.P + slot]; old[t] = s.point[(size_t)(4 * d + t) * s.P + slot]; p[t] = x[t]; }
    R vds = sign * (x[0] - x[2]), vgs = sign * (x[1] - x[2]), vbs = sign * (x[3] - x[2]);
    const R vds0 = vds, vgs0 = vgs, vbs0 = vbs, ods = sign * (old[0] - old[2]), ogs = sign * (old[1] - old[2]), obs = sign * (old[3] - old[2]);
    int junction = 0; R vgd = vgs - vds;
    if (ods >= 0) { vgs = limit_gate(vgs, ogs, von); vds = limit_drain(vgs - vgd, ods); }
    else { vgd = limit_gate(vgd, ogs - ods, von); vds = -limit_drain(-(vgs - vgd), -ods); vgs = vgd + vds; }
    if (vds >= 0) vbs = limit_junction(vbs, obs, junction); else vbs = limit_junction(vbs0 - vds0, obs - ods, junction) + vds;
    if (fabs(vds - vds0) > 1e-12 || fabs(vgs - vgs0) > 1e-12 || fabs(vbs - vbs0) > 1e-12) { p[0] = x[2] + sign * vds; p[1] = x[2] + sign * vgs; p[3] = x[2] + sign * vbs; }
    if (junction) s.limited[k] = 1;                                             // every writer writes the same
    for (int t = 0; t < 4; t++) { s.in[(size_t)t * s.stride + i] = p[t]; s.point[(size_t)(4 * d + t) * s.P + slot] = p[t]; }
}
HD void carry_to_iterate(const View& s, int i) {                                // (device, lane): currents at x, charges at the point, the shift between
    const int w = s.w_, d = i / w, k = i % w, slot = s.r->slot[k]; const size_t S = s.stride; const R* o = s.out + i;
    R m[4]; for (int t = 0; t < 4; t++) m[t] = s.x[(size_t)s.node[4 * d + t] * s.P + slot] - s.in[t * S + i];
    R f[4], c[4]; currents(o, S, m[0] - m[2], m[1] - m[2], m[3] - m[2], f); charges(o, S, m[0] - m[2], m[1] - m[2], m[3] - m[2], c);
    const R q[4] = {o[7 * S], o[8 * S], -(o[7 * S] + o[8 * S] + o[9 * S]), o[9 * S]}, f0[4] = {o[0], 0, -(o[0] + o[S]), o[S]};
    for (int t = 0; t < 4; t++) { s.F[t * S + i] = f0[t] + f[t]; s.T[t * S + i] = q[t]; s.T[(4 + t) * S + i] = c[t]; }
    s.site_q[(size_t)(3 * d) * s.P + slot] = q[1]; s.site_q[(size_t)(3 * d + 1) * s.P + slot] = q[0]; s.site_q[(size_t)(3 * d + 2) * s.P + slot] = q[3];
}
HD void sum_nodes(const View& s, int i) {                                       // (unknown, lane)
    const int w = s.w_, u = i / w, k = i % w; const size_t S = s.stride; R f = 0, q = 0, c = 0;
    for (int p = s.at_start[u]; p < s.at_start[u + 1]; p++) { const size_t e = (size_t)(s.at_item[p] / 4) * w + k, t = s.at_item[p] % 4; f += s.F[t * S + e]; q += s.T[t * S + e]; c += s.T[(4 + t) * S + e]; }
    s.stat[i] = f; s.shift[i] = c; s.Q[(size_t)u * s.P + s.r->slot[k]] = q;
}
HD R pull(const View& s, const int* start, const int* item, int e, int k) {
    R t = 0; for (int p = start[e]; p < start[e + 1]; p++) { const int v = item[p] >> 1; const R o = s.out[(size_t)(v % OUT) * s.stride + (size_t)(v / OUT) * s.w_ + k]; t += item[p] & 1 ? -o : o; } return t;
}
HD void sum_entries(const View& s, int i) { const int e = i / s.w_, k = i % s.w_; s.G[i] = pull(s, s.g_start, s.g_item, e, k); s.C[i] = pull(s, s.c_start, s.c_item, e, k); }
HD void invert(const View& s, int i) {                                          // (block, lane)
    const int w = s.w_, b = i / w, k = i % w, u[2] = {s.block[2 * b], s.block[2 * b + 1]}; R m[4] = {0, 0, 0, u[1] < 0 ? 1. : 0.}, c[4] = {0, 0, 0, 0};
    for (int r = 0; r < 2; r++) if (u[r] >= 0) for (int p = s.start[u[r]]; p < s.start[u[r] + 1]; p++) for (int o = 0; o < 2; o++) if (s.column[p] == u[o]) { const size_t e = (size_t)p * w + k; c[2 * r + o] = s.C[e]; m[2 * r + o] = s.G[e] + s.r->a[k] * s.C[e]; }
    const R d = 1 / (m[0] * m[3] - m[1] * m[2]); Half *v = s.inverse + 4 * (size_t)i, *h = s.within + 4 * (size_t)i;
    const R y[4] = {m[3] * d, -m[1] * d, -m[2] * d, m[0] * d};
    for (int t = 0; t < 4; t++) { v[t] = y[t]; h[t] = c[t & 2] * y[t & 1] + c[(t & 2) + 1] * y[2 + (t & 1)]; }
}
HD void right_side(const View& s, int i, R rel, R volt) {                       // one unknown
    const Round& r = *s.r; const int w = s.w_, u = i / TOGETHER; const size_t row = (size_t)u * s.P; R q0 = s.Q[row + r.one[0]], i0 = s.I[row + r.one[0]], c0 = 0, j0 = 0;
    STEPS(w) {
        const size_t e = (size_t)u * w + k, p = (size_t)s.diagonal[u] * w + k; const R now = through(r, w, k, s.Q[row + r.slot[k]], q0, i0).now, moved = through(r, w, k, s.shift[e], c0, j0).now;
        s.I[row + r.slot[k]] = now; s.scale[e] = 1 / (fabs(s.G[p] + r.a[k] * s.C[p]) * (rel * fabs(s.x[(size_t)s.node_of[u] * s.P + r.slot[k]]) + volt)); s.w[e] = -(s.stat[e] + now + moved) * s.scale[e];
    }
}
HD void sites(const View& s, int i, R rel, R amps, R least_q, R factor, int w, int with_bound) {   // one charge
    const Round& r = *s.r; const size_t row = (size_t)(i / TOGETHER) * s.P; const R* q = s.site_q + row; R *held = s.site_i + row, c0 = q[r.one[0]], j0 = held[r.one[0]];
    STEPS(w) {
        const R q0 = q[r.slot[k]], qa = q[r.one[k]], qb = q[r.two[k]], qc = q[r.three[k]]; const Current<R> c = through(r, w, k, q0, c0, j0); held[r.slot[k]] = c.now;
        if (with_bound) {
        const R tolerance = factor * larger(amps + rel * larger(fabs(c.now), fabs(c.past)), rel * larger(larger(fabs(q0), fabs(qa)), least_q) * r.per[0][k]);
        const R d0 = (q0 - qa) * r.per[0][k], d1 = (qa - qb) * r.per[1][k], d2 = (qb - qc) * r.per[2][k], e0 = (d0 - d1) * r.per[3][k], e1 = (d1 - d2) * r.per[4][k];
        least(s.bound + 2 * k, tolerance, larger(amps, .5 * fabs(e0)), 0);
        least(s.bound + 2 * k + 1, tolerance, larger(amps, .08333333333 * fabs((e0 - e1) * r.per[5][k])), 1);
        }
    }
}
// Z_j = P^-1 (V_j / scale), one block of unknowns. Step k gets b from the one before, leaves m (x - b), and hands on A b + g.
HD void precondition(const View& s, int j, int i) {
    const Round& r = *s.r; const int w = s.w_, b = i / TOGETHER, u = s.block[2 * b], v = s.block[2 * b + 1]; const R* from = s.V + (size_t)j * s.n * w; const Half* m; Half *z = s.Z + (size_t)j * s.n * w, x0, x1, A[4], g0, g1;
    auto load = [&](int k) {
        const size_t at = 4 * ((size_t)b * w + k), e = (size_t)u * w + k, f = (size_t)v * w + k; const Half *d = s.within + at, t = k + 1 < w ? r.i1[k + 1] : 0, h = k + 1 < w ? r.q1[k + 1] + r.i1[k + 1] * r.a[k] : 0;
        m = s.inverse + at; x0 = (Half)from[e] / s.scale[e]; x1 = v < 0 ? 0 : (Half)from[f] / s.scale[f];
        g0 = h * (d[0] * x0 + d[1] * x1); g1 = h * (d[2] * x0 + d[3] * x1); A[0] = t - h * d[0]; A[1] = -h * d[1]; A[2] = -h * d[2]; A[3] = t - h * d[3];
    };
    auto leave = [&](int k, Half b0, Half b1) { z[(size_t)u * w + k] = m[0] * (x0 - b0) + m[1] * (x1 - b1); if (v >= 0) z[(size_t)v * w + k] = m[2] * (x0 - b0) + m[3] * (x1 - b1); };
#ifdef __CUDA_ARCH__                    // all steps at once: after d = 1, 2, 4, ... a thread holds what the last 2 d steps hand on
    const int k = i % 32; if (k >= w) return; const unsigned all = ~0u >> (32 - w); load(k);
    for (int d = 1; d < w; d *= 2) {
        const Half p0 = __shfl_up_sync(all, A[0], d), p1 = __shfl_up_sync(all, A[1], d), p2 = __shfl_up_sync(all, A[2], d), p3 = __shfl_up_sync(all, A[3], d), h0 = __shfl_up_sync(all, g0, d), h1 = __shfl_up_sync(all, g1, d);
        if (k < d) continue;
        g0 += A[0] * h0 + A[1] * h1; g1 += A[2] * h0 + A[3] * h1; const Half a0 = A[0], a2 = A[2]; A[0] = a0 * p0 + A[1] * p2; A[1] = a0 * p1 + A[1] * p3; A[2] = a2 * p0 + A[3] * p2; A[3] = a2 * p1 + A[3] * p3;
    }
    const Half b0 = __shfl_up_sync(all, g0, 1), b1 = __shfl_up_sync(all, g1, 1); leave(k, k ? b0 : 0, k ? b1 : 0);
#else
    Half b0 = 0, b1 = 0; for (int k = 0; k < w; k++) { load(k); leave(k, b0, b1); const Half c = b0; b0 = g0 + A[0] * c + A[1] * b1; b1 = g1 + A[2] * c + A[3] * b1; }
#endif
}
HD void product(const View& s, const Half* z, int i) {                          // w = scale (G z + d/dt C z), one row
    const int w = s.w_, u = i / TOGETHER; Half c0 = 0, i0 = 0;
    STEPS(w) {
        const size_t at = (size_t)u * w + k; Half g = 0, c = 0; for (int p = s.start[u]; p < s.start[u + 1]; p++) { const Half x = z[(size_t)s.column[p] * w + k]; const size_t e = (size_t)p * w + k; g += s.G[e] * x; c += s.C[e] * x; }
        s.w[at] = (g + through(*s.r, w, k, c, c0, i0).now) * s.scale[at];
    }
}
HD void solution(const View& s, int used, R rel, R volt, int i) {
    R t = 0; for (int j = 0; j < used; j++) t += s.r->solution[j] * s.Z[(size_t)j * s.n * s.w_ + i];
    const int u = i / s.w_, k = i % s.w_; const R x = s.x[(size_t)s.node_of[u] * s.P + s.r->slot[k]]; s.dx[i] = t;
    most(s.worst + k, fabs(t) / (rel * larger(fabs(x + t), fabs(x)) + volt));
}
HD void after_solve(const View& s, const int* unknown_of, R rel, R amps, int i) { // (device, lane): b4cvtest.c; currents and charges at x + dx
    const int w = s.w_, d = i / w, k = i % w, slot = s.r->slot[k]; const size_t S = s.stride; const R* o = s.out + i; R m[4], away = 0;
    for (int t = 0; t < 4; t++) { const int n = s.node[4 * d + t], u = unknown_of[n]; m[t] = u < 0 ? 0 : s.dx[(size_t)u * w + k]; away = larger(away, fabs(s.x[(size_t)n * s.P + slot] - s.in[t * S + i])); }
    if (away > 1e-12) for (int t = 0; t < 4; t += 3) { const R here = o[(t ? 1 : 0) * S], there = s.F[t * S + i]; if (fabs(there - here) > rel * larger(fabs(there), fabs(here)) + amps) s.limited[256 + k] = 1; }
    R f[4], c[4]; currents(o, S, m[0] - m[2], m[1] - m[2], m[3] - m[2], f); charges(o, S, m[0] - m[2], m[1] - m[2], m[3] - m[2], c);
    for (int t = 0; t < 4; t++) { s.F[t * S + i] += f[t]; s.T[t * S + i] += s.T[(4 + t) * S + i] + c[t]; }
}
HD void source_parts(const View& s, int i) {
    const int w = s.w_, c = i / w, k = i % w; const size_t S = s.stride; R f = 0, q = 0;
    for (int p = s.chunk_start[c]; p < s.chunk_start[c + 1]; p++) { const size_t e = (size_t)(s.chunk_item[p] / 4) * w + k, t = s.chunk_item[p] % 4; f += s.F[t * S + e]; q += s.T[t * S + e]; }
    s.part[2 * i] = f; s.part[2 * i + 1] = q;
}
HD void source_sums(const View& s, int i) { const int w = s.w_, c = i / w, k = i % w; R f = 0, q = 0; for (int p = s.source_chunk[c]; p < s.source_chunk[c + 1]; p++) { f += s.part[2 * (p * w + k)]; q += s.part[2 * (p * w + k) + 1]; } s.sums[2 * i] = f; s.sums[2 * i + 1] = q; }
HD void publish_devices(const View& s, int retired, int i) {                    // accepted steps stand at x + dx, their charges moved there
    const int d = i / retired, k = i % retired, slot = s.r->slot[k]; const size_t S = s.stride, e = (size_t)d * s.w_ + k; const int gate[3] = {1, 0, 3};
    for (int c = 0; c < 3; c++) s.site_q[(size_t)(3 * d + c) * s.P + slot] = s.T[gate[c] * S + e];
    for (int t = 0; t < 4; t++) s.point[(size_t)(4 * d + t) * s.P + slot] = s.x[(size_t)s.node[4 * d + t] * s.P + slot];
}
HD void publish_unknowns(const View& s, int retired, int i) {
    const Round& r = *s.r; const int u = i / TOGETHER; const size_t S = s.stride, row = (size_t)u * s.P; R q0 = s.Q[row + r.one[0]], i0 = s.I[row + r.one[0]];
    STEPS(retired) {
        R q = 0; for (int p = s.at_start[u]; p < s.at_start[u + 1]; p++) q += s.T[(size_t)(s.at_item[p] % 4) * S + (size_t)(s.at_item[p] / 4) * s.w_ + k];
        s.I[row + r.slot[k]] = through(r, retired, k, q, q0, i0).now; s.Q[row + r.slot[k]] = q;
    }
}
HD void keep(const View& s, int n) { for (int k = 0; k < s.r->retired; k++) s.kept[(size_t)n * s.kept_steps + s.r->from_step + k] = s.x[(size_t)n * s.P + s.r->slot[k]]; }
HD void move(const View& s, int newest, R low, R high, int n) {                 // one node: the window's new places in time
    const Round& r = *s.r; R* x = s.x + (size_t)n * s.P; const int source = s.source_of[n]; const R at = x[newest]; R old[272];
    for (int i = 0; i < r.ops; i++) if (r.op[i].kind == 0) x[r.op[i].slot] = smaller(larger(x[r.op[i].slot], low - high), 2 * high);
    for (int p = 0; p < s.P; p++) old[p] = x[p];
    for (int i = 0; i < r.ops; i++) {
        const Op& o = r.op[i]; if (o.kind == 0) continue;
        R v = 0; if (o.kind == 1) for (int j = 0; j < o.count; j++) v += o.weight[j] * old[o.from[j]]; else v = x[o.from[0]] + o.weight[0] * (x[o.from[0]] - x[o.from[1]]);
        if (n) v = smaller(larger(v, smaller(low - .1, at)), larger(high + .1, at));
        x[o.slot] = source >= 0 ? s.source_x[source * 512 + i] : n ? v : 0;
    }
}
HD void join_devices(const View& s, int c) { const Round& r = *s.r; R* p = s.point + (size_t)c * s.P; for (int i = 0; i < r.ops; i++) if (r.op[i].kind == 2) p[r.op[i].slot] = p[r.op[i].from[0]]; }

// ---- sums in one fixed order, on both machines ----
#ifdef __CUDACC__
__global__ void dots_(View s, int j, R* out) {
    __shared__ R cell[PER]; const int part = blockIdx.x % PARTS, i = blockIdx.x / PARTS; const size_t size = (size_t)s.n * s.w_, from = size * part / PARTS, to = size * (part + 1) / PARTS;
    const R* v = i <= j ? s.V + i * size : s.w; R t = 0; for (size_t e = from + threadIdx.x; e < to; e += PER) t += v[e] * s.w[e];
    cell[threadIdx.x] = t; for (int d = PER / 2; d; d >>= 1) { __syncthreads(); if (threadIdx.x < d) cell[threadIdx.x] += cell[threadIdx.x + d]; }
    if (threadIdx.x == 0) out[i * PARTS + part] = cell[0];
}
__global__ void leave_(View s, int j, const R* parts) {
    __shared__ R h[PER]; const int i = threadIdx.x; if (i <= j + 1) { R t = 0; for (int p = 0; p < PARTS; p++) t += parts[i * PARTS + p]; h[i] = t; } __syncthreads();
    if (i == 0) { R left = h[j + 1]; for (int k = 0; k <= j; k++) left -= h[k] * h[k]; h[j + 1] = left > 0 ? 1 / sqrt(left) : 0; } __syncthreads();
    const size_t size = (size_t)s.n * s.w_, e = (size_t)blockIdx.x * PER + threadIdx.x; if (e >= size) return;
    R t = s.w[e]; for (int k = 0; k <= j; k++) t -= h[k] * s.V[k * size + e];
    s.V[(j + 1) * size + e] = t * h[j + 1];
}
static void dots(const View& s, int j) { dots_<<<(j + 2) * PARTS, PER>>>(s, j, s.parts); mark("dots"); }
static void leave(const View& s, int j) { leave_<<<(int)(((size_t)s.n * s.w_ + PER - 1) / PER), PER>>>(s, j, s.parts); mark("leave"); }
#else
static void dots(const View& s, int j) {
    const size_t size = (size_t)s.n * s.w_;
    for (int i = 0; i <= j + 1; i++) for (int part = 0; part < PARTS; part++) {
        const size_t from = size * part / PARTS, to = size * (part + 1) / PARTS; const R* v = i <= j ? s.V + i * size : s.w; R cell[PER] = {};
        for (size_t e = from; e < to; e++) cell[(e - from) % PER] += v[e] * s.w[e];
        for (int d = PER / 2; d; d >>= 1) for (int t = 0; t < d; t++) cell[t] += cell[t + d];
        s.parts[i * PARTS + part] = cell[0];
    }
}
static void leave(const View& s, int j) {
    const size_t size = (size_t)s.n * s.w_; std::vector<R> h(j + 2); for (int i = 0; i <= j + 1; i++) for (int p = 0; p < PARTS; p++) h[i] += s.parts[i * PARTS + p];
    R left = h[j + 1]; for (int k = 0; k <= j; k++) left -= h[k] * h[k];
    for (size_t e = 0; e < size; e++) { R t = s.w[e]; for (int k = 0; k <= j; k++) t -= h[k] * s.V[k * size + e]; s.V[(j + 1) * size + e] = left > 0 ? t / std::sqrt(left) : 0; }
}
#endif

// ---- the clock: dctran.c as the testbed holds it (baseline.cpp, r5w-W with strict=1) ----
struct Bound { R first = 1e300, second = 1e300; R at(int o) const { return o == 1 ? first : second; } };
struct Clock { R time = 0, next = 0, saved = 0; int order = 1, breakpoint = 0; bool first = true; };
struct Step { R h = 0; int order = 1; };
struct Lane { Clock before; Step step; R time = 0; int iterations = 0, slot = 0; bool evaluated = false, limited = false; R worst = 0; Bound bound; std::vector<R> current; };
struct Point { R time, h; Bound bound; int slot; };
struct Grid {
    R end, longest, least, gap; std::vector<R> breaks;
    static bool same(R a, R b) { return std::fabs(a - b) <= 100 * 2.3e-16 * std::max(std::fabs(a), std::fabs(b)); }
    Step propose(Clock& c) const {
        const int last = breaks.size() - 1; c.next = std::min(c.next, longest);
        while (c.breakpoint < last && c.time > breaks[c.breakpoint] && !same(c.time, breaks[c.breakpoint])) c.breakpoint++;
        if (same(c.time, breaks[c.breakpoint]) || breaks[c.breakpoint] - c.time <= least) {
            c.order = 1; const R next = c.breakpoint < last ? breaks[c.breakpoint + 1] : end, restart = .1 * std::min(c.saved, next - breaks[c.breakpoint]);
            if (restart < c.next) c.next = restart;
            if (c.first) c.next /= 10;
        }
        while (c.breakpoint < last && (breaks[c.breakpoint] <= c.time + gap || same(breaks[c.breakpoint], c.time)) && breaks[c.breakpoint] < end) c.breakpoint++;
        if (c.time + c.next > breaks[c.breakpoint]) { c.saved = c.next; c.next = breaks[c.breakpoint] - c.time; }
        return {c.next, c.order};
    }
    static bool judge(Clock& c, const Step& s, const Bound& b) {
        const R h = s.h; if (c.first) { c.first = false; c.time += h; return true; }
        R next = std::min(2 * h, b.at(c.order)); if (next <= .9 * h) { c.next = next; return false; }
        if (c.order == 1) { next = std::min(2 * h, b.second); c.order = next <= 1.05 * h ? 1 : 2; }
        c.time += h; c.next = next; return true;
    }
};

struct Problem { int head[8]; R real[10]; std::vector<int> node_of, partner, start, column, device; std::vector<R> source, words, breaks, x, threshold; };
static bool read(const char* path, Problem& p) {
    FILE* f = std::fopen(path, "rb"); if (!f) return false; bool good = true;
    auto take = [&](auto* to, size_t c) { good = good && std::fread(to, sizeof *to, c, f) == c; }; auto fill = [&](auto& v, size_t c) { v.resize(c); take(v.data(), c); };
    take(p.head, 8); take(p.real, 10); const int *h = p.head; fill(p.node_of, h[1]); fill(p.partner, h[1]); fill(p.start, h[1] + 1); fill(p.column, h[7]); fill(p.device, 6 * (size_t)h[2]);
    fill(p.source, 10 * (size_t)h[3]); fill(p.words, (size_t)h[4] * h[5]); fill(p.breaks, h[6]); fill(p.x, h[0]); fill(p.threshold, h[4]); good = good && std::fgetc(f) == EOF; std::fclose(f); return good;
}
static R source_at(const R* s, R t) {
    if (s[1]) return s[2]; R x = t - s[5]; const R low = s[3], high = s[4], rise = s[6], fall = s[7], width = s[8], period = s[9];
    if (x > period) x -= period * std::floor(x / period);
    if (x <= 0 || x >= rise + width + fall) return low; if (x >= rise && x <= rise + width) return high;
    return x < rise ? low + (high - low) * x / rise : high + (low - high) * (x - rise - width) / fall;
}
// One of the four by four partials as the kernel's outputs, its source row and column written out.
static void outputs_of(bool charge, int r, int k, std::vector<std::pair<int, int>>& to) {
    static const int G[4][4] = {{2, 3, -1, 4}, {-1, -1, -1, -1}, {-1, -1, -1, -1}, {5, -1, -1, 6}}, C[4][4] = {{10, 11, -1, 12}, {13, 14, -1, 15}, {-1, -1, -1, -1}, {16, 17, -1, 18}};
    const auto& M = charge ? C : G; to.clear();
    for (int a = 0; a < 4; a++) for (int b = 0; b < 4; b++) if (M[a][b] >= 0 && (r == 2 || a == r) && (k == 2 || b == k)) to.push_back({M[a][b], (r == 2) != (k == 2)});
}

int main(int argc, char** argv) {
    const double began = now();
    if (argc < 4) { std::fprintf(stderr, "loop <problem> <width> <image> [waveform]\n"); return 2; }
    Problem p; if (!read(argv[1], p)) { std::fprintf(stderr, "not a problem file\n"); return 2; }
    const int W = std::atoi(argv[2]), N = p.head[0], n = p.head[1], D = p.head[2], S = p.head[3], cards = p.head[4], words = p.head[5], entries = p.head[7], P = W + KEEP + 2;
    if (W < 1 || W > (TOGETHER > 1 ? TOGETHER : 256)) return 2;
    const R rel = p.real[4], volt = p.real[5], amps = p.real[6], least_q = p.real[7], factor = p.real[8], stop = 1e-3;
    Grid grid{p.real[0], p.real[1], p.real[2], p.real[3], p.breaks};
    const double parsed = now();
#ifdef __CUDACC__
    ok(cudaSetDeviceFlags(cudaDeviceScheduleSpin)); ok(cudaSetDevice(0)); CUmodule module; CUfunction bsim4; ok(cuModuleLoad(&module, argv[3])); ok(cuModuleGetFunction(&bsim4, module, "bsim4_transient"));
#endif
    const double ready = now();

    // Devices of one card together; the lists that pull their outputs into nodes and entries.
    std::vector<int> order(D), first_of(cards + 1), node(4 * D), sign(D), card_of(D), unknown_of(N, -1), source_of(N, -1), diagonal(n), block;
    for (int d = 0; d < D; d++) { order[d] = d; first_of[p.device[6 * d] + 1]++; }
    for (int c = 0; c < cards; c++) first_of[c + 1] += first_of[c];
    std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return p.device[6 * a] < p.device[6 * b]; });
    for (int d = 0; d < D; d++) { const int* v = &p.device[6 * order[d]]; card_of[d] = v[0]; sign[d] = v[5]; for (int t = 0; t < 4; t++) node[4 * d + t] = v[1 + t]; }
    for (int u = 0; u < n; u++) unknown_of[p.node_of[u]] = u;
    for (int s = 0; s < S; s++) source_of[(int)p.source[10 * s]] = s;
    for (int u = 0; u < n; u++) { for (int q = p.start[u]; q < p.start[u + 1]; q++) if (p.column[q] == u) diagonal[u] = q; if (p.partner[u] < 0 || u < p.partner[u]) { block.push_back(u); block.push_back(p.partner[u]); } }
    std::vector<std::vector<int>> at(n), gs(entries), cs(entries), of_source(S); std::vector<std::pair<int, int>> to;
    for (int d = 0; d < D; d++) for (int r = 0; r < 4; r++) {
        const int a = node[4 * d + r], u = unknown_of[a]; if (source_of[a] >= 0) of_source[source_of[a]].push_back(4 * d + r); if (u < 0) continue; at[u].push_back(4 * d + r);
        for (int k = 0; k < 4; k++) { const int v = unknown_of[node[4 * d + k]]; if (v < 0) continue; const int e = std::lower_bound(&p.column[p.start[u]], &p.column[p.start[u]] + (p.start[u + 1] - p.start[u]), v) - p.column.data();
            outputs_of(false, r, k, to); for (auto& o : to) gs[e].push_back(2 * (d * OUT + o.first) + o.second); outputs_of(true, r, k, to); for (auto& o : to) cs[e].push_back(2 * (d * OUT + o.first) + o.second); }
    }
    std::vector<int> chunk_start{0}, chunk_item, source_chunk{0};
    for (auto& l : of_source) { for (size_t i = 0; i < l.size(); i++) { chunk_item.push_back(l[i]); if (i % 64 == 63 || i + 1 == l.size()) chunk_start.push_back(chunk_item.size()); } source_chunk.push_back(chunk_start.size() - 1); }
    auto put = [&](const auto& v) { using T = typename std::decay_t<decltype(v)>::value_type; T* q = room<T>(v.size() + 1); up(q, v.data(), v.size()); wait(); return q; };
    auto lists = [&](const std::vector<std::vector<int>>& l, const int*& start, const int*& item) { std::vector<int> a{0}, b; for (auto& v : l) { b.insert(b.end(), v.begin(), v.end()); a.push_back(b.size()); } start = put(a); item = put(b); };
    View s{}; s.N = N; s.n = n; s.D = D; s.S = S; s.P = P; s.blocks = block.size() / 2; s.entries = entries; s.stride = D * W; s.chunks = chunk_start.size() - 1; s.kept_steps = 1 << 14;
    if ((size_t)N * s.kept_steps > (size_t)1 << 28) s.kept_steps = ((size_t)1 << 28) / N;
    s.node = put(node); s.sign = put(sign); s.threshold_of = put(card_of); s.threshold = put(p.threshold); s.node_of = put(p.node_of); s.start = put(p.start); s.column = put(p.column); s.diagonal = put(diagonal); s.block = put(block); s.source_of = put(source_of);
    lists(at, s.at_start, s.at_item); lists(gs, s.g_start, s.g_item); lists(cs, s.c_start, s.c_item); s.chunk_start = put(chunk_start); s.chunk_item = put(chunk_item); s.source_chunk = put(source_chunk);
    const int* card_unknown_of = put(unknown_of); const size_t size = (size_t)n * W, wide = s.stride;
    s.x = room<R>((size_t)N * P); s.Q = room<R>((size_t)n * P); s.I = room<R>((size_t)n * P); s.site_q = room<R>((size_t)3 * D * P); s.site_i = room<R>((size_t)3 * D * P); s.point = room<R>((size_t)4 * D * P);
    s.in = room<R>(IN * wide); s.out = room<R>(OUT * wide); s.F = room<R>(4 * wide); s.T = room<R>(8 * wide); s.stat = room<R>(size); s.shift = room<R>(size); s.G = room<Half>((size_t)entries * W); s.C = room<Half>((size_t)entries * W);
    s.inverse = room<Half>((size_t)4 * s.blocks * W); s.within = room<Half>((size_t)4 * s.blocks * W); s.scale = room<Half>(size); s.dx = room<Half>(size); s.source_x = room<R>((size_t)512 * S); s.part = room<R>((size_t)2 * s.chunks * W + 2); s.sums = room<R>((size_t)2 * S * W + 2);
    s.V = room<R>((MOST + 1) * size); s.Z = room<Half>(MOST * size); s.w = room<R>(size); s.parts = room<R>(PARTS * (MOST + 2)); s.worst = room<R>(256); s.bound = room<R>(512); s.limited = room<int>(512);
    s.kept = room<R>((size_t)N * s.kept_steps); Round* far = room<Round>(1); s.r = far;
    Round* r = near<Round>(1); R *parts = near<R>(PARTS * (MOST + 2)), *worst = near<R>(256), *bound = near<R>(512), *sums = near<R>((size_t)2 * S * W + 2), *source_x = near<R>((size_t)512 * S); int *limited = near<int>(512);
    { std::vector<R> ones(wide, 1); up(s.in + 4 * wide, ones.data(), wide); wait(); }
#ifdef __CUDACC__
    // The constants the kernel's image was made for, one table a card in the deck's order (logic_10k_cards.f64).
    std::vector<R*> tables; { std::vector<R> t((size_t)cards * TABLE); FILE* f = std::getenv("LOOP_TABLES") ? std::fopen(std::getenv("LOOP_TABLES"), "rb") : nullptr;
        if (!f || std::fread(t.data(), 8, t.size(), f) != t.size() || std::fgetc(f) != EOF) { std::fprintf(stderr, "LOOP_TABLES does not name one table for each of %d cards\n", cards); return 2; }
        std::fclose(f); for (int c = 0; c < cards; c++) tables.push_back(put(std::vector<R>(t.begin() + (size_t)c * TABLE, t.begin() + (size_t)(c + 1) * TABLE))); }
#endif
    auto evaluate_all = [&](int w) {
        for (int c = 0; c < cards; c++) {
            const int from = first_of[c] * w; unsigned count = (first_of[c + 1] - first_of[c]) * w; if (!count) continue;
#ifdef __CUDACC__
            CUdeviceptr table = (CUdeviceptr)tables[c], in = (CUdeviceptr)(s.in + from), out = (CUdeviceptr)(s.out + from); unsigned stride = s.stride; void* args[] = {&table, &in, &out, &stride, &count};
            turn(); ok(cuLaunchKernel(bsim4, (count + 127) / 128, 1, 1, 128, 1, 1, 0, nullptr, args, nullptr)); mark("(transistors)");
#else
            static std::vector<double> x, o; x.resize(4 * count); o.resize(40 * count); for (unsigned i = 0; i < count; i++) for (int t = 0; t < 4; t++) x[4 * i + t] = s.in[t * wide + from + i];
            static std::vector<double*> aligned(cards); if (!aligned[c]) { aligned[c] = (double*)std::aligned_alloc(64, (words * 8 + 127) / 64 * 64); std::memcpy(aligned[c], &p.words[(size_t)c * words], 8 * words); }
            static const int kind = std::getenv("LOOP_KIND") ? std::atoi(std::getenv("LOOP_KIND")) : 1;   // the testbed's: 1 the straight-line kernel, 0 VerA's own
            evaluate(aligned[c], kind, count, (const double(*)[4])x.data(), (double(*)[40])o.data());
            const int where[OUT] = {0, 3, 4, 5, 7, 16, 19, 20, 21, 23, 24, 25, 27, 28, 29, 31, 36, 37, 39};
            for (unsigned i = 0; i < count; i++) for (int k = 0; k < OUT; k++) s.out[k * wide + from + i] = o[40 * i + where[k]];
#endif
        }
    };

    // The start: one point, taken as six earlier ones.
    std::vector<int> free_slots; for (int k = P - 1; k > 0; k--) free_slots.push_back(k);
    std::deque<Point> history(6, Point{0, grid.longest, {}, 0}); std::vector<std::vector<R>> charge_of(P, std::vector<R>(S)), current_of = charge_of;
    { std::vector<R> x((size_t)N * P), q((size_t)4 * D * P); for (int i = 0; i < N; i++) x[(size_t)i * P] = p.x[i]; for (int i = 0; i < 4 * D; i++) q[(size_t)i * P] = p.x[node[i]]; up(s.x, x.data(), x.size()); up(s.point, q.data(), q.size()); wait(); }
    s.w_ = 1; std::memset(r, 0, sizeof *r); up(far, r, 1);
    EACH(D, take_point(s, i)); evaluate_all(1); EACH(D, carry_to_iterate(s, i)); EACH(n, sum_nodes(s, i)); EACH(s.chunks, source_parts(s, i)); EACH(S, source_sums(s, i)); down(sums, s.sums, 2 * S); wait();
    for (int k = 0; k < S; k++) charge_of[0][k] = sums[2 * k + 1];

    std::vector<Lane> window; std::vector<R> times; Clock clock; clock.next = std::min(grid.end / 100, p.real[9]) / 10; clock.saved = grid.end / 50;
    R low = 0, high = -1e9; for (int k = 0; k < S; k++) { const R* v = &p.source[10 * k]; low = std::min(low, v[1] ? v[2] : std::min(v[3], v[4])); high = std::max(high, v[1] ? v[2] : std::max(v[3], v[4])); }
    auto forecast = [&](const Lane& l, bool known) { Clock c = l.before; Bound b{1e300, std::max(history.front().bound.second, l.step.h)}; if (known) b = l.bound; b.first = std::max(b.first, .91 * l.step.h); Grid::judge(c, l.step, b); return c; };
    long rounds = 0, applications = 0, lanes_in_all = 0, rejected = 0; const double loop_from = now();
    r->ops = 0; tally(0);
    auto sources_for = [&](int op, R t) { for (int k = 0; k < S; k++) source_x[k * 512 + op] = source_at(&p.source[10 * k], t); };
    for (;;) {
        // Steps join behind the window.
        for (;;) {
            const R reached = window.empty() ? clock.time : window.back().before.time + window.back().step.h;
            if ((int)window.size() >= W || reached >= grid.end * (1 - 1e-12) || Grid::same(reached, grid.end)) break;
            Lane l; l.before = window.empty() ? clock : forecast(window.back(), window.back().evaluated); l.step = grid.propose(l.before); l.time = l.before.time + l.step.h; l.current.assign(S, 0); l.slot = free_slots.back(); free_slots.pop_back();
            auto behind = [&](size_t j) { return j < window.size() ? std::pair<int, R>{window[window.size() - 1 - j].slot, window[window.size() - 1 - j].step.h} : std::pair<int, R>{history[j - window.size()].slot, history[j - window.size()].h}; };
            Op& o = r->op[r->ops]; o.kind = 2; o.slot = l.slot; o.from[0] = behind(0).first; o.from[1] = behind(1).first; o.weight[0] = l.step.h / behind(0).second; sources_for(r->ops++, l.time); window.push_back(l);
        }
        if (window.empty()) break;
        const int w = window.size(); s.w_ = w; rounds++; lanes_in_all += w;
        for (int k = 0; k < w; k++) {
            const Lane& l = window[k]; const R h = l.step.h; auto past = [&](int j) { return j <= k ? std::pair<int, R>{window[k - j].slot, window[k - j].step.h} : std::pair<int, R>{history[j - k - 1].slot, history[j - k - 1].h}; };
            r->slot[k] = l.slot; r->one[k] = past(1).first; r->two[k] = past(2).first; r->three[k] = past(3).first; 
            const R h1 = past(1).second, h2 = past(2).second, over[6] = {h, h1, h2, h + h1, h1 + h2, h + h1 + h2}; for (int q = 0; q < 6; q++) r->per[q][k] = 1 / over[q];
            const bool order1 = l.step.order == 1; r->a[k] = (order1 ? 1 : 2) / h; r->q1[k] = -r->a[k]; r->i1[k] = order1 ? 0 : -1;
        }
        up(far, r, 1); if (r->ops) { up(s.source_x, source_x, (size_t)512 * S); const int newest = history.front().slot; EACH(N, move(s, newest, low, high, i)); EACH(4 * D, join_devices(s, i)); }
        { R* z = s.worst; EACH(256, z[i] = 0); R* b = s.bound; EACH(512, b[i] = 1e300); int* l = s.limited; EACH(512, l[i] = 0); }
        EACH(D * w, take_point(s, i)); evaluate_all(w); EACH(D * w, carry_to_iterate(s, i)); EACH(n * w, sum_nodes(s, i)); EACH(entries * w, sum_entries(s, i)); EACH(s.blocks * w, invert(s, i));
        EACH(3 * D * TOGETHER, sites(s, i, rel, amps, least_q, factor, w, 1)); EACH(n * TOGETHER, right_side(s, i, rel, volt));

        // GMRES over all steps.
        std::vector<std::vector<R>> H; std::vector<R> g, cosine, sine; int used = 0; R start = 0;
        dots(s, -1); leave(s, -1); down(parts, s.parts, PARTS); wait(); for (int k = 0; k < PARTS; k++) start += parts[k]; start = std::sqrt(start); g.push_back(start);
        while (start > 0 && std::fabs(g.back()) > stop * start && used < MOST) {
            const int j = used; const Half* z = s.Z + j * (size_t)n * w;
            EACH(s.blocks * TOGETHER, precondition(s, j, i)); EACH(n * TOGETHER, product(s, z, i));
            dots(s, j); leave(s, j); down(parts, s.parts, PARTS * (j + 2)); wait();
            std::vector<R> c(j + 2); R left = 0; for (int k = 0; k < PARTS; k++) left += parts[(j + 1) * PARTS + k];
            for (int i = 0; i <= j; i++) { R b = 0; for (int k = 0; k < PARTS; k++) b += parts[i * PARTS + k]; c[i] = b; left -= b * b; }
            c[j + 1] = std::sqrt(std::max(left, 0.)); for (int i = 0; i < j; i++) { const R t = cosine[i] * c[i] + sine[i] * c[i + 1]; c[i + 1] = cosine[i] * c[i + 1] - sine[i] * c[i]; c[i] = t; }
            const R l = std::hypot(c[j], c[j + 1]); cosine.push_back(c[j] / l); sine.push_back(c[j + 1] / l); c[j] = l; g.push_back(-sine[j] * g[j]); g[j] *= cosine[j]; H.push_back(c); used++;
        }
        for (int j = used - 1; j >= 0; j--) { for (int i = j + 1; i < used; i++) g[j] -= H[i][j] * g[i]; g[j] /= H[j][j]; r->solution[j] = g[j]; }
        applications += used; up(far, r, 1);
        EACH(n * w, solution(s, used, rel, volt, i)); const int* uo = card_unknown_of; EACH(D * w, after_solve(s, uo, rel, amps, i)); EACH(s.chunks * w, source_parts(s, i)); EACH(S * w, source_sums(s, i));
        down(worst, s.worst, w); down(bound, s.bound, 2 * w); down(limited, s.limited, 512); down(sums, s.sums, 2 * (size_t)S * w); wait();

        // Which steps leave in front: niconv.c, b4cvtest.c, dctran.c.
        int retired = 0; bool in_front = true, was_rejected = false;
        for (int k = 0; k < w; k++) {
            Lane& l = window[k]; l.iterations++; l.evaluated = true; l.worst = worst[k]; l.limited = limited[k]; l.bound = {bound[2 * k], bound[2 * k + 1]}; bool settled = true;
            for (int c = 0; c < S; c++) {
                const R q = sums[2 * (c * w + k) + 1], i = r->a[k] * q + r->q1[k] * charge_of[r->one[k]][c] + r->i1[k] * current_of[r->one[k]][c], now_ = -(sums[2 * (c * w + k)] + i); charge_of[l.slot][c] = q; current_of[l.slot][c] = i;
                if (!(std::fabs(now_ - l.current[c]) <= rel * std::max(std::fabs(now_), std::fabs(l.current[c])) + amps)) settled = false; l.current[c] = now_;
            }
            const bool accepted = l.iterations >= 2 && !l.limited && l.worst <= 1 && settled && !limited[256 + k];
            if (!in_front) continue;
            if (!accepted) { in_front = false; if (l.iterations > 100) { std::fprintf(stderr, "no convergence at %g s\n", l.time); return 3; } continue; }
            Clock c = l.before; const bool good = Grid::judge(c, l.step, l.bound); clock = c;
            if (!good) { rejected++; was_rejected = true; in_front = false; continue; }
            retired = k + 1; times.push_back(l.time);
            if (k + 1 < w) { Clock t = clock; if (t.time >= grid.end || Grid::same(t.time, grid.end)) { in_front = false; continue; } const Step q = grid.propose(t); Lane& b = window[k + 1]; const bool same = std::fabs(t.time + q.h - (b.before.time + b.step.h)) <= 1e-9 * q.h && q.order == b.step.order; if (same) b.before = t; else in_front = false; }
        }
        // x takes the update; what was accepted is published.
        { const int* no = s.node_of; R* x = s.x; const Half* d = s.dx; const Round* q = s.r; const int pool = P; EACH(n * w, x[(size_t)no[i / w] * pool + q->slot[i % w]] += d[i]); }
        r->retired = retired; r->from_step = (int)times.size() - retired; r->ops = 0; if ((int)times.size() > s.kept_steps) { std::fprintf(stderr, "more steps than room\n"); return 3; }
        if (retired) { up(far, r, 1); EACH(D * retired, publish_devices(s, retired, i)); EACH(n * TOGETHER, publish_unknowns(s, retired, i)); EACH(3 * D * TOGETHER, sites(s, i, rel, amps, least_q, factor, retired, 0)); EACH(N, keep(s, i)); wait(); }
        for (int k = 0; k < retired; k++) history.push_front({window[k].time, window[k].step.h, window[k].bound, window[k].slot});
        window.erase(window.begin(), window.begin() + retired);
        while (history.size() > (size_t)KEEP) { const int gone = history.back().slot; history.pop_back(); bool still = false; for (auto& q : history) still = still || q.slot == gone; if (!still) free_slots.push_back(gone); }

        // What stays gets its new times: a line past the end of the window's own trajectory, else the cubic around.
        if (window.empty()) continue;
        std::vector<std::pair<R, int>> path; auto add = [&](R t, int slot) { if (path.empty() || t > path.back().first) path.push_back({t, slot}); };
        for (int j = std::min<int>(history.size() - 1, 12); j >= 0; j--) add(history[j].time, history[j].slot); for (auto& l : window) add(l.time, l.slot);
        for (size_t i = 1; i < window.size(); i++) { Op& o = r->op[r->ops++]; o.kind = 0; o.slot = window[i].slot; }
        bool changed = false;
        for (size_t i = 0; i < window.size(); i++) {
            Lane& l = window[i]; Clock want = i ? forecast(window[i - 1], window[i - 1].evaluated) : clock; bool go = changed || (i == 0 && was_rejected); Clock probe = want; const Step q = grid.propose(probe);
            if (!go && i == 0 && retired > 0) go = std::fabs(probe.time + q.h - l.time) > 1e-9 * q.h || q.order != l.step.order;
            if (!go && i > 0 && std::fabs(q.h - l.step.h) > 1e-3 * l.step.h && window[i - 1].worst < 30) go = true;
            if (go) {
                const R time = l.time; const int order_ = l.step.order; l.before = want; l.step = grid.propose(l.before); l.time = l.before.time + l.step.h;
                if (std::fabs(l.time - time) > 1e-9 * l.step.h || order_ != l.step.order) {
                    Op& o = r->op[r->ops]; o.kind = 1; o.slot = l.slot; const int m = path.size(); const R t = l.time;
                    if (t > path[m - 1].first) { const R u = (t - path[m - 1].first) / (path[m - 1].first - path[m - 2].first); o.count = 2; o.from[0] = path[m - 1].second; o.weight[0] = 1 + u; o.from[1] = path[m - 2].second; o.weight[1] = -u; }
                    else { int k = 1; while (k < m - 1 && path[k].first < t) k++; const int from = std::max(0, k - 2), end = std::min(m - 1, from + 3); o.count = 0; for (int a = from; a <= end; a++) { R f = 1; for (int b = from; b <= end; b++) if (a != b) f *= (t - path[b].first) / (path[a].first - path[b].first); o.from[o.count] = path[a].second; o.weight[o.count++] = f; } }
                    sources_for(r->ops++, l.time); l.evaluated = false;
                }
                changed = true;
            } else if (q.order == l.step.order && std::fabs(probe.time + q.h - l.time) <= 1e-9 * l.step.h && std::fabs(q.h - l.step.h) <= 1e-9 * l.step.h) l.before = probe;
            if (l.time > grid.end * (1 + 1e-12) || (i > 0 && window[i - 1].time >= grid.end * (1 - 1e-12))) { for (size_t k = i; k < window.size(); k++) { const int gone = window[k].slot; free_slots.push_back(gone); int kept = 0; for (int o = 0; o < r->ops; o++) if (r->op[o].slot != gone) { if (kept != o) { r->op[kept] = r->op[o]; for (int c = 0; c < S; c++) source_x[c * 512 + kept] = source_x[c * 512 + o]; } kept++; } r->ops = kept; } window.resize(i); break; }
        }
    }
    wait(); const double loop_to = now(); tally(rounds); const size_t steps = times.size(); std::vector<R> answer((size_t)N * s.kept_steps); down(answer.data(), s.kept, answer.size()); wait(); const double done = now();
    std::printf("%zu steps, %ld rejected, %ld rounds, %.1f evaluations a device, %ld applications\nms: read %.1f, card ready %.1f, lists and upload %.1f, LOOP %.2f, answer back %.1f, ALL %.1f\n", steps, rejected, rounds, (double)lanes_in_all, applications, parsed - began, ready - parsed, loop_from - ready, loop_to - loop_from, done - loop_to, done - began);
    if (argc > 4) {
        FILE* f = std::fopen(argv[4], "rb"); long h[2]; if (!f || std::fread(h, 8, 2, f) != 2) return 2; std::vector<double> v((size_t)h[0] * (h[1] + 1)); if (std::fread(v.data(), 8, v.size(), f) != v.size()) return 2;
        if (h[0] != (long)steps || h[1] != N - 1) { std::printf("DIFFERENT: the testbed has %ld steps\n", h[0]); return 4; }
        R apart = 0, late = 0; for (size_t k = 0; k < steps; k++) { const double* row = &v[k * (h[1] + 1)]; late = std::max(late, std::fabs(row[0] - times[k])); for (int i = 1; i < N; i++) apart = std::max(apart, std::fabs(row[i] - answer[(size_t)i * s.kept_steps + k])); }
        std::printf("against the testbed: every step there; largest difference in time %.3g s, in voltage %.3g V\n", late, apart);
    }
    return 0;
}
