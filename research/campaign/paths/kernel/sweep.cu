// The kept polynomial's sweep on a card: `degree` products of one window of logic_10k queued in one go, then one test and one
// wait, in place of as many GMRES applications that each wait for the host. Reads cg-couple's snapshot, as ../../card/kernel/
// solve.cu does, and learns the polynomial on the host by GMRES on that same system. In f64 and in f32.
//   nvcc -O3 -std=c++17 --extended-lambda -o sweep sweep.cu         sweep <snapshot> [aim=1e-3] [repeats=60]
//   g++ -O2 -std=c++17 -x c++ -o sweep sweep.cu                     the same arithmetic without a card, to check it
// Line, before its first run on a card, width 32 on an H100, beside solve.cu in the same process group: PASS if a product in
// f32 costs at most two thirds of an application of solve.cu there and at most 45 us, and the residual left by the card, taken
// again on the host in f64, is at most 1.1 times the host's own. (Priced: 29 us a product against 66 us an application.)
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
const int PER = 256;
#ifdef __CUDACC__
#include <cuda_runtime.h>
#define HD __host__ __device__ __forceinline__
#define ok(e) do { cudaError_t c_ = (e); if (c_ != cudaSuccess) { std::fprintf(stderr, "%s: %s\n", #e, cudaGetErrorString(c_)); std::exit(1); } } while (0)
template <class F> __global__ void each_(F f, int count) { const int i = blockIdx.x * PER + threadIdx.x; if (i < count) f(i); }
#define EACH(count, body) do { const int c__ = (count); auto f__ = [=] __device__(int i) { body; }; each_<<<(c__ + PER - 1) / PER, PER>>>(f__, c__); } while (0)
template <class T> T* put(const std::vector<T>& v) { void* p; ok(cudaMalloc(&p, v.size() * sizeof(T))); ok(cudaMemcpy(p, v.data(), v.size() * sizeof(T), cudaMemcpyHostToDevice)); return (T*)p; }
template <class T> void get(std::vector<T>& v, const T* p) { ok(cudaMemcpy(v.data(), p, v.size() * sizeof(T), cudaMemcpyDeviceToHost)); }
static void wait() { ok(cudaDeviceSynchronize()); }
// The square of the residual, a part a block, added up on the host in one order.
template <class T> __global__ void square_(const T* v, size_t size, double* out) {
    __shared__ double cell[PER]; const size_t from = size * blockIdx.x / gridDim.x, to = size * (blockIdx.x + 1) / gridDim.x; double t = 0;
    for (size_t e = from + threadIdx.x; e < to; e += PER) t += (double)v[e] * v[e];
    cell[threadIdx.x] = t; for (int d = PER / 2; d; d >>= 1) { __syncthreads(); if (threadIdx.x < d) cell[threadIdx.x] += cell[threadIdx.x + d]; }
    if (threadIdx.x == 0) out[blockIdx.x] = cell[0];
}
#else
#define HD inline
#define EACH(count, body) do { const int c__ = (count); for (int i = 0; i < c__; i++) { body; } } while (0)
template <class T> T* put(const std::vector<T>& v) { T* p = (T*)std::malloc(v.size() * sizeof(T)); std::memcpy(p, v.data(), v.size() * sizeof(T)); return p; }
template <class T> void get(std::vector<T>& v, const T* p) { std::memcpy(v.data(), p, v.size() * sizeof(T)); }
static void wait() {}
#endif
static double now() { return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

// Lanes of an unknown (or entry) adjacent: [row * W + lane]. t: the vector the sweep carries; r: the scaled right side.
template <class T> struct View { int n, W, blocks; const int *start, *column, *block; const T *G, *C, *a, *q1, *i1, *scale, *inverse, *within, *r; T *t, *z, *gz, *cz, *w; };

template <class T> HD void precondition(const View<T>& s, int b) {          // one block, step after step: z = P^-1 (t / scale)
    const int u = s.block[2 * b], v = s.block[2 * b + 1]; T q0 = 0, c0 = 0, q1 = 0, c1 = 0;
    for (int k = 0; k < s.W; k++) {
        const T *m = s.inverse + 4 * ((size_t)b * s.W + k), *c = s.within + 4 * ((size_t)b * s.W + k); const size_t e = (size_t)u * s.W + k, f = (size_t)v * s.W + k;
        const T before0 = s.q1[k] * q0 + s.i1[k] * c0, before1 = s.q1[k] * q1 + s.i1[k] * c1, r0 = s.t[e] / s.scale[e] - before0, r1 = v < 0 ? T(0) : s.t[f] / s.scale[f] - before1;
        const T z0 = m[0] * r0 + m[1] * r1, z1 = m[2] * r0 + m[3] * r1; s.z[e] = z0; if (v >= 0) s.z[f] = z1;
        q0 = c[0] * z0 + c[1] * z1; c0 = before0 + s.a[k] * q0; q1 = c[2] * z0 + c[3] * z1; c1 = before1 + s.a[k] * q1;
    }
}
template <class T> HD void product(const View<T>& s, int i) {
    const int u = i / s.W, k = i % s.W; T g = 0, c = 0;
    for (int p = s.start[u]; p < s.start[u + 1]; p++) { const size_t e = (size_t)p * s.W + k; const T x = s.z[(size_t)s.column[p] * s.W + k]; g += s.G[e] * x; c += s.C[e] * x; }
    s.gz[i] = g; s.cz[i] = c;
}
template <class T> HD void next(const View<T>& s, T c, int last, int u) {   // through time, and Horner's step on the way: t = B t - t + c r
    T charge = 0, current = 0;
    for (int k = 0; k < s.W; k++) {
        const size_t e = (size_t)u * s.W + k; const T q = s.cz[e], before = s.q1[k] * charge + s.i1[k] * current; current = before + s.a[k] * q; charge = q;
        const T b = (s.gz[e] + current) * s.scale[e]; if (last) s.w[e] = s.r[e] - b; else s.t[e] = b - s.t[e] + c * s.r[e];
    }
}

struct System {
    int n, W, blocks; std::vector<int> start, column, block; std::vector<double> G, C, a, q1, i1, scale, inverse, within, r;
    template <class T> std::vector<T> as(const std::vector<double>& v) const { return std::vector<T>(v.begin(), v.end()); }
    template <class T> View<T> view() const {
        const std::vector<T> none((size_t)n * W);
        return {n, W, blocks, put(start), put(column), put(block), put(as<T>(G)), put(as<T>(C)), put(as<T>(a)), put(as<T>(q1)), put(as<T>(i1)), put(as<T>(scale)), put(as<T>(inverse)), put(as<T>(within)), put(as<T>(r)), put(none), put(none), put(none), put(none), put(none)};
    }
};

// On the host, in f64 and by the same bodies: w = B t.
static void apply(const System& s, const std::vector<double>& t, std::vector<double>& z, std::vector<double>& w) {
    static std::vector<double> gz, cz, zero; const size_t size = t.size(); gz.resize(size); cz.resize(size); zero.assign(size, 0); z.assign(size, 0); w.assign(size, 0);
    std::vector<double> in = t;
    View<double> v{s.n, s.W, s.blocks, s.start.data(), s.column.data(), s.block.data(), s.G.data(), s.C.data(), s.a.data(), s.q1.data(), s.i1.data(), s.scale.data(), s.inverse.data(), s.within.data(), zero.data(), in.data(), z.data(), gz.data(), cz.data(), w.data()};
    for (int b = 0; b < s.blocks; b++) precondition(v, b);
    for (size_t i = 0; i < size; i++) product(v, (int)i);
    for (int u = 0; u < s.n; u++) next(v, 0., 1, u);
    for (double& x : w) x = -x;
}
static double dot(const std::vector<double>& a, const std::vector<double>& b) { double t = 0; for (size_t i = 0; i < a.size(); i++) t += a[i] * b[i]; return t; }

// GMRES to `aim`, and its polynomial in B - 1, lowest power first (ideas/cp-apply.cpp).
static std::vector<double> learn(const System& s, double aim, double& leaves) {
    const double first = std::sqrt(dot(s.r, s.r)); std::vector<std::vector<double>> V{s.r}, H, T; std::vector<double> g{first}, cosine, sine, z, w; for (double& v : V[0]) v /= first;
    int used = 0;
    for (double left = first; left > aim * first && used < 24; used++) {
        apply(s, V[used], z, w); std::vector<double> h(used + 2);
        for (int pass = 0; pass < 2; pass++) for (int j = 0; j <= used; j++) { const double f = dot(w, V[j]); h[j] += f; for (size_t i = 0; i < w.size(); i++) w[i] -= f * V[j][i]; }
        h[used + 1] = std::sqrt(dot(w, w)); for (double& v : w) v /= h[used + 1]; H.push_back(h); V.push_back(w);
        for (int j = 0; j < used; j++) { const double t = cosine[j] * h[j] + sine[j] * h[j + 1]; h[j + 1] = cosine[j] * h[j + 1] - sine[j] * h[j]; h[j] = t; }
        const double l = std::hypot(h[used], h[used + 1]); cosine.push_back(h[used] / l); sine.push_back(h[used + 1] / l); h[used] = l; T.push_back(h); g.push_back(-sine[used] * g[used]); g[used] *= cosine[used]; left = std::fabs(g[used + 1]);
    }
    for (int j = used - 1; j >= 0; j--) { for (int i = j + 1; i < used; i++) g[j] -= T[i][j] * g[i]; g[j] /= T[j][j]; }
    leaves = std::fabs(g[used]) / first; std::vector<double> c(used); std::vector<std::vector<double>> K{{1 / first}};
    for (int j = 0; j < used; j++) {
        for (size_t p = 0; p < K[j].size(); p++) c[p] += g[j] * K[j][p];
        std::vector<double> next(j + 2); for (size_t p = 0; p < K[j].size(); p++) { next[p] += K[j][p]; next[p + 1] += K[j][p]; }
        for (int i = 0; i <= j; i++) for (size_t p = 0; p < K[i].size(); p++) next[p] -= H[j][i] * K[i][p];
        for (double& v : next) v /= H[j][j + 1];
        K.push_back(next);
    }
    return c;
}

template <class T> void measure(const System& s, const std::vector<double>& c, int repeats, const char* name) {
    const View<T> v = s.view<T>(); const int degree = c.size(), size = s.n * s.W; const double first = std::sqrt(dot(s.r, s.r)); std::vector<double> times;
#ifdef __CUDACC__
    const int parts = 64; double *far, *near; ok(cudaMalloc(&far, 8 * parts)); ok(cudaHostAlloc(&near, 8 * parts, 0));
#endif
    double left = 0;
    for (int rep = 0; rep < repeats; rep++) {
        wait(); const double began = now(); { const T top = c[degree - 1]; EACH(size, v.t[i] = top * v.r[i]); }
        for (int j = degree - 1; j >= 0; j--) { const T low = j ? c[j - 1] : 0; const int last = j == 0; EACH(v.blocks, precondition(v, i)); EACH(size, product(v, i)); EACH(v.n, next(v, low, last, i)); }
#ifdef __CUDACC__
        square_<<<parts, PER>>>(v.w, (size_t)size, far); ok(cudaMemcpyAsync(near, far, 8 * parts, cudaMemcpyDeviceToHost)); wait(); left = 0; for (int p = 0; p < parts; p++) left += near[p];
#else
        left = 0; for (int i = 0; i < size; i++) left += (double)v.w[i] * v.w[i];
#endif
        if (rep * 6 >= repeats) times.push_back(now() - began);
    }
    std::sort(times.begin(), times.end()); std::vector<T> z(size); get(z, v.z);
    // z against the system itself, on the host in f64: r - S A z.
    std::vector<double> x(z.begin(), z.end()); double again = 0; std::vector<double> q(s.n), i_(s.n);
    for (int k = 0; k < s.W; k++) for (int u = 0; u < s.n; u++) {
        double g = 0, h = 0; for (int p = s.start[u]; p < s.start[u + 1]; p++) { const double y = x[(size_t)s.column[p] * s.W + k]; g += s.G[(size_t)p * s.W + k] * y; h += s.C[(size_t)p * s.W + k] * y; }
        const double before = s.q1[k] * q[u] + s.i1[k] * i_[u]; i_[u] = before + s.a[k] * h; q[u] = h; const size_t e = (size_t)u * s.W + k; const double d = s.r[e] - (g + i_[u]) * s.scale[e]; again += d * d;
    }
    const double middle = times[times.size() / 2]; std::printf("sweep %s: %d products queued, one test, %.1f us (p10 %.1f, p90 %.1f): %.1f us a product; left %.3e by its own test, %.3e on the host in f64\n", name, degree, middle, times[times.size() / 10], times[times.size() * 9 / 10], middle / degree, std::sqrt(left) / first, std::sqrt(again) / first);
}

int main(int argc, char** argv) {
    FILE* f = argc > 1 ? std::fopen(argv[1], "rb") : nullptr; if (!f) return 2;
    System s; int head[4]; double stop; bool good = std::fread(head, 4, 4, f) == 4 && std::fread(&stop, 8, 1, f) == 1; s.n = head[0]; s.W = head[1]; const int entries = head[2]; const size_t size = (size_t)s.n * s.W;
    auto fill = [&](auto& v, size_t c) { v.resize(c); good = good && std::fread(v.data(), sizeof v[0], c, f) == c; };
    std::vector<int> inside, partner(s.n, -1); std::vector<double> b, host; fill(s.start, s.n + 1); fill(s.column, entries); fill(inside, entries); fill(s.a, s.W); fill(s.q1, s.W); fill(s.i1, s.W); fill(s.G, (size_t)entries * s.W); fill(s.C, (size_t)entries * s.W); fill(b, size); fill(s.scale, size); fill(host, size);
    if (!good || std::fgetc(f) != EOF) { std::fprintf(stderr, "the snapshot is not what this program reads\n"); return 2; }
    for (int r = 0; r < s.n; r++) for (int p = s.start[r]; p < s.start[r + 1]; p++) if (inside[p] && s.column[p] != r) { if (partner[r] >= 0 && partner[r] != s.column[p]) { std::fprintf(stderr, "a block of over two unknowns\n"); return 2; } partner[r] = s.column[p]; partner[s.column[p]] = r; }
    for (int r = 0; r < s.n; r++) if (partner[r] < 0 || r < partner[r]) { s.block.push_back(r); s.block.push_back(partner[r]); }
    s.blocks = s.block.size() / 2; s.inverse.resize(4 * (size_t)s.blocks * s.W); s.within.resize(s.inverse.size());
    for (int i = 0; i < s.blocks; i++) for (int k = 0; k < s.W; k++) {
        const int u[2] = {s.block[2 * i], s.block[2 * i + 1]}; double m[4] = {0, 0, 0, u[1] < 0 ? 1. : 0.}, c[4] = {};
        for (int r = 0; r < 2; r++) if (u[r] >= 0) for (int p = s.start[u[r]]; p < s.start[u[r] + 1]; p++) for (int o = 0; o < 2; o++) if (s.column[p] == u[o]) { c[2 * r + o] = s.C[(size_t)p * s.W + k]; m[2 * r + o] = s.G[(size_t)p * s.W + k] + s.a[k] * c[2 * r + o]; }
        const double d = 1 / (m[0] * m[3] - m[1] * m[2]), v[4] = {m[3] * d, -m[1] * d, -m[2] * d, m[0] * d}; for (int t = 0; t < 4; t++) { s.inverse[4 * ((size_t)i * s.W + k) + t] = v[t]; s.within[4 * ((size_t)i * s.W + k) + t] = c[t]; }
    }
    s.r.resize(size); for (size_t e = 0; e < size; e++) s.r[e] = b[e] * s.scale[e];
    const double aim = argc > 2 ? std::atof(argv[2]) : 1e-3; const int repeats = argc > 3 ? std::atoi(argv[3]) : 60; double leaves = 0; const std::vector<double> c = learn(s, aim, leaves);
    std::printf("%d unknowns, %d steps, %d blocks; a polynomial of %d products, learned to %g, leaves %.3e on the host; the host's GMRES took %d applications to %g\n", s.n, s.W, s.blocks, (int)c.size(), aim, leaves, head[3], stop);
    measure<double>(s, c, repeats, "f64"); measure<float>(s, c, repeats, "f32");
}
