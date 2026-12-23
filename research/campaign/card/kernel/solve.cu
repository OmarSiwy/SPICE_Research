// Card run 2: the linear system of one window of logic_10k, solved on the card as cg-couple does on the host: GMRES over
// all steps at once, preconditioned by blocks of at most two unknowns, each coupled in time. Input: cg-couple's snapshot.
//   solve <snapshot> [repeats]       g++ -O2 -std=c++17 -x c++ -o solve solve.cu checks it on a processor: the same kernels, thread after thread
// Kill line, before the first run: over 100 us an application on an H100 at width 32; or another number of iterations than
// the host's by more than one, or a true residual over 1.1 times the stop.
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
typedef double R;
#ifdef __CUDACC__
#include <cuda_runtime.h>
#define ok(e) do { cudaError_t c_ = (e); if (c_ != cudaSuccess) { std::fprintf(stderr, "%s: %s\n", #e, cudaGetErrorString(c_)); std::exit(1); } } while (0)
#define RUN(kernel, groups, ...) kernel<<<groups, PER>>>(__VA_ARGS__)
#else       // a kernel's body once for every thread of every block; what a block does together is written out below
struct Place { int x; }; static Place blockIdx, threadIdx, blockDim{256};
#define __global__ static
#define __device__ static
#define __forceinline__ inline
#define ok(e) do { e; } while (0)
#define RUN(kernel, groups, ...) do { const int g_ = groups; for (blockIdx.x = 0; blockIdx.x < g_; blockIdx.x++) for (threadIdx.x = 0; threadIdx.x < PER; threadIdx.x++) kernel(__VA_ARGS__); } while (0)
enum { cudaMemcpyHostToDevice, cudaMemcpyDeviceToHost };
struct cudaDeviceProp { const char* name; };
static int cudaGetDeviceProperties(cudaDeviceProp* p, int) { p->name = "processor (a check, its times mean nothing)"; return 0; }
template <class T> static int cudaMalloc(T** p, size_t bytes) { *p = (T*)std::calloc(bytes + 8, 1); return 0; }
template <class T> static int cudaHostAlloc(T** p, size_t bytes, int) { return cudaMalloc(p, bytes); }
static int cudaMemcpy(void* to, const void* from, size_t bytes, int) { std::memcpy(to, from, bytes); return 0; }
static int cudaMemcpyAsync(void* to, const void* from, size_t bytes, int way) { return cudaMemcpy(to, from, bytes, way); }
static int cudaDeviceSynchronize() { return 0; }
#endif
const int PARTS = 64, MOST = 48, PER = 256;   // partial sums a dot product, in one order so that the bits repeat; basis; threads a block

struct View {                            // lanes of an unknown (or entry) adjacent: [row * W + lane]
    int n, W, blocks;
    const int *start, *column, *block;   // block: two unknowns, the second -1 if alone
    const R *G, *C, *a, *q1, *i1, *scale;
    const R *inverse, *within;           // by block and lane: 4 of (G + aC)^-1, 4 of C
    R *V, *Z, *w, *gz, *cz;
};
__device__ __forceinline__ int me() { return blockIdx.x * blockDim.x + threadIdx.x; }

// Z_j = P^-1 (V_j / scale): one thread a block, step after step.
__global__ void precondition(View s, int j) {
    const int b = me(); if (b >= s.blocks) return;
    const int u = s.block[2 * b], v = s.block[2 * b + 1];
    const R *from = s.V + (size_t)j * s.n * s.W; R *z = s.Z + (size_t)j * s.n * s.W;
    R q0 = 0, c0 = 0, q1 = 0, c1 = 0;    // charge and current handed on
    for (int k = 0; k < s.W; k++) {
        const R *m = s.inverse + 4 * ((size_t)b * s.W + k), *c = s.within + 4 * ((size_t)b * s.W + k);
        const R before0 = s.q1[k] * q0 + s.i1[k] * c0, before1 = s.q1[k] * q1 + s.i1[k] * c1;
        const size_t e = (size_t)u * s.W + k, f = (size_t)v * s.W + k;
        const R r0 = from[e] / s.scale[e] - before0, r1 = v < 0 ? 0 : from[f] / s.scale[f] - before1;
        const R z0 = m[0] * r0 + m[1] * r1, z1 = m[2] * r0 + m[3] * r1;
        z[e] = z0; if (v >= 0) z[f] = z1;
        q0 = c[0] * z0 + c[1] * z1; c0 = before0 + s.a[k] * q0;
        q1 = c[2] * z0 + c[3] * z1; c1 = before1 + s.a[k] * q1;
    }
}
__global__ void product(View s, int j) { // one thread a row and lane
    const int t = me(); if (t >= s.n * s.W) return;
    const int r = t / s.W, k = t % s.W; const R *z = s.Z + (size_t)j * s.n * s.W; R g = 0, c = 0;
    for (int p = s.start[r]; p < s.start[r + 1]; p++) { const R x = z[(size_t)s.column[p] * s.W + k]; g += s.G[(size_t)p * s.W + k] * x; c += s.C[(size_t)p * s.W + k] * x; }
    s.gz[t] = g; s.cz[t] = c;
}
__global__ void through_time(View s) {   // one thread a row
    const int r = me(); if (r >= s.n) return;
    R charge = 0, current = 0;
    for (int k = 0; k < s.W; k++) {
        const size_t e = (size_t)r * s.W + k; const R q = s.cz[e], before = s.q1[k] * charge + s.i1[k] * current;
        current = before + s.a[k] * q; charge = q;
        s.w[e] = (s.gz[e] + current) * s.scale[e];
    }
}
#ifdef __CUDACC__
// Dot products of w with vectors 0..j and, when `self`, with itself as vector j + 1: a block for each (vector, part).
__global__ void dots(View s, int j, R *out) {
    __shared__ R cell[PER];
    const int part = blockIdx.x % PARTS, i = blockIdx.x / PARTS; const size_t size = (size_t)s.n * s.W, from = size * part / PARTS, to = size * (part + 1) / PARTS;
    const R *v = i <= j ? s.V + i * size : s.w; R t = 0;
    for (size_t e = from + threadIdx.x; e < to; e += PER) t += v[e] * s.w[e];
    cell[threadIdx.x] = t;
    for (int d = PER / 2; d; d >>= 1) { __syncthreads(); if (threadIdx.x < d) cell[threadIdx.x] += cell[threadIdx.x + d]; }
    if (threadIdx.x == 0) out[i * PARTS + part] = cell[0];
}
// w -= sum of h_i V_i; every block adds the parts up itself. `last`: the result, at length one, is vector j + 1.
__global__ void leave(View s, int j, const R *parts, int last) {
    __shared__ R h[PER]; const int i = threadIdx.x;
    if (i <= j + last) { R t = 0; for (int p = 0; p < PARTS; p++) t += parts[i * PARTS + p]; h[i] = t; }
    __syncthreads();
    const size_t size = (size_t)s.n * s.W, e = me(); if (e >= size) return;
    R t = s.w[e]; for (int k = 0; k <= j; k++) t -= h[k] * s.V[k * size + e];
    if (last) { R left = h[j + 1]; for (int k = 0; k <= j; k++) left -= h[k] * h[k]; s.V[(j + 1) * size + e] = left > 0 ? t / sqrt(left) : 0; }
    else s.w[e] = t;
}
__global__ void nothing() {}
#define DOTS(groups, ...) RUN(dots, groups, __VA_ARGS__)
#define LEAVE(...) RUN(leave, groups(size), __VA_ARGS__)
#else
static void dots(int groups, View s, int j, R *out) {
    const size_t size = (size_t)s.n * s.W;
    for (int g = 0; g < groups; g++) { const int part = g % PARTS, i = g / PARTS; const R *v = i <= j ? s.V + i * size : s.w; R t = 0; for (size_t e = size * part / PARTS; e < size * (part + 1) / PARTS; e++) t += v[e] * s.w[e]; out[g] = t; }
}
static void leave(View s, int j, const R *parts, int last) {
    const size_t size = (size_t)s.n * s.W; std::vector<R> h(j + 2);
    for (int i = 0; i <= j + last; i++) for (int p = 0; p < PARTS; p++) h[i] += parts[i * PARTS + p];
    R left = h[j + 1]; for (int k = 0; k <= j; k++) left -= h[k] * h[k];
    for (size_t e = 0; e < size; e++) { R t = s.w[e]; for (int k = 0; k <= j; k++) t -= h[k] * s.V[k * size + e]; if (last) s.V[(j + 1) * size + e] = left > 0 ? t / sqrt(left) : 0; else s.w[e] = t; }
}
#define DOTS(groups, ...) dots(groups, __VA_ARGS__)
#define LEAVE(...) leave(__VA_ARGS__)
#endif

int main(int argc, char **argv) {
    FILE *f = argc > 1 ? std::fopen(argv[1], "rb") : nullptr; if (!f) return 2;
    int head[4]; double stop; bool good = std::fread(head, 4, 4, f) == 4 && std::fread(&stop, 8, 1, f) == 1;
    const int n = head[0], W = head[1], entries = head[2], used_host = head[3]; const size_t size = (size_t)n * W;
    auto ints = [&](size_t c) { std::vector<int> v(c); good = good && std::fread(v.data(), 4, c, f) == c; return v; };
    auto reals = [&](size_t c) { std::vector<R> v(c); good = good && std::fread(v.data(), 8, c, f) == c; return v; };
    auto start = ints(n + 1), column = ints(entries), inside = ints(entries);
    auto a = reals(W), q1 = reals(W), i1 = reals(W), G = reals((size_t)entries * W), C = reals((size_t)entries * W), b = reals(size), scale = reals(size), x_host = reals(size);
    if (!good || std::fgetc(f) != EOF) { std::fprintf(stderr, "the snapshot is not what this program reads\n"); return 2; }
    std::vector<int> partner(n, -1), block;
    for (int r = 0; r < n; r++) for (int p = start[r]; p < start[r + 1]; p++) if (inside[p] && column[p] != r) {
        const int o = column[p]; if ((partner[r] >= 0 && partner[r] != o) || (partner[o] >= 0 && partner[o] != r)) { std::fprintf(stderr, "a block of over two unknowns\n"); return 2; }
        partner[r] = o; partner[o] = r;
    }
    for (int r = 0; r < n; r++) if (partner[r] < 0 || r < partner[r]) { block.push_back(r); block.push_back(partner[r]); }
    const int blocks = block.size() / 2; std::vector<R> inverse(4 * (size_t)blocks * W), within(4 * (size_t)blocks * W);
    for (int i = 0; i < blocks; i++) for (int k = 0; k < W; k++) {
        const int u[2] = {block[2 * i], block[2 * i + 1]}; R m[4] = {0, 0, 0, u[1] < 0 ? 1. : 0.}, c[4] = {};
        for (int r = 0; r < 2; r++) if (u[r] >= 0) for (int p = start[u[r]]; p < start[u[r] + 1]; p++) for (int o = 0; o < 2; o++)
            if (column[p] == u[o]) { c[2 * r + o] = C[(size_t)p * W + k]; m[2 * r + o] = G[(size_t)p * W + k] + a[k] * C[(size_t)p * W + k]; }
        const R d = 1 / (m[0] * m[3] - m[1] * m[2]), v[4] = {m[3] * d, -m[1] * d, -m[2] * d, m[0] * d};
        for (int t = 0; t < 4; t++) { inverse[4 * ((size_t)i * W + k) + t] = v[t]; within[4 * ((size_t)i * W + k) + t] = c[t]; }
    }
#ifdef __CUDACC__
    ok(cudaSetDeviceFlags(cudaDeviceScheduleSpin));
#endif
    auto up = [&](const void *p, size_t bytes) { void *d; ok(cudaMalloc(&d, bytes)); ok(cudaMemcpy(d, p, bytes, cudaMemcpyHostToDevice)); return d; };
    auto room = [&](size_t c) { void *d; ok(cudaMalloc(&d, c * 8)); return (R *)d; };
    View s{}; s.n = n; s.W = W; s.blocks = blocks; s.start = (int *)up(start.data(), 4 * start.size()); s.column = (int *)up(column.data(), 4 * column.size()); s.block = (int *)up(block.data(), 4 * block.size());
    s.G = (R *)up(G.data(), 8 * G.size()); s.C = (R *)up(C.data(), 8 * C.size()); s.a = (R *)up(a.data(), 8 * W); s.q1 = (R *)up(q1.data(), 8 * W); s.i1 = (R *)up(i1.data(), 8 * W); s.scale = (R *)up(scale.data(), 8 * size);
    s.inverse = (R *)up(inverse.data(), 8 * inverse.size()); s.within = (R *)up(within.data(), 8 * within.size());
    s.V = room((MOST + 1) * size); s.Z = room(MOST * size); s.w = room(size); s.gz = room(size); s.cz = room(size);
    R *first_parts = room(PARTS * (MOST + 2)), *second_parts = room(PARTS * (MOST + 2)), *near_first, *near_second;
    ok(cudaHostAlloc(&near_first, 8 * PARTS * (MOST + 2), 0)); ok(cudaHostAlloc(&near_second, 8 * PARTS * (MOST + 2), 0));
    std::vector<R> r0(size); R first = 0; for (size_t e = 0; e < size; e++) { r0[e] = b[e] * scale[e]; first += r0[e] * r0[e]; } first = std::sqrt(first); for (R &v : r0) v /= first;
    cudaDeviceProp prop; ok(cudaGetDeviceProperties(&prop, 0));
    std::printf("%s: %d unknowns, %d steps, %d entries, %d blocks; the host took %d applications at stop %g\n", prop.name, n, W, entries, blocks, used_host, stop);
    auto groups = [&](size_t c) { return (int)((c + PER - 1) / PER); };
    auto now = [] { return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
    int used = 0; std::vector<R> y; std::vector<double> times;
    auto solve = [&] {
        std::vector<std::vector<R>> H; std::vector<R> g{first}, cosine, sine; used = 0;
        while (std::fabs(g.back()) > stop * first && used < MOST) {
            const int j = used;
            RUN(precondition, groups(blocks), s, j);
            RUN(product, groups(size), s, j);
            RUN(through_time, groups(n), s);
            DOTS((j + 1) * PARTS, s, j, first_parts);
            LEAVE(s, j, first_parts, 0);
            DOTS((j + 2) * PARTS, s, j, second_parts);
            LEAVE(s, j, second_parts, 1);
            ok(cudaMemcpyAsync(near_first, first_parts, 8 * PARTS * (j + 1), cudaMemcpyDeviceToHost)); ok(cudaMemcpyAsync(near_second, second_parts, 8 * PARTS * (j + 2), cudaMemcpyDeviceToHost));
            ok(cudaDeviceSynchronize());
            std::vector<R> c(j + 2); R left = 0; for (int k = 0; k < PARTS; k++) left += near_second[(j + 1) * PARTS + k];
            for (int i = 0; i <= j; i++) { R p = 0, q = 0; for (int k = 0; k < PARTS; k++) { p += near_first[i * PARTS + k]; q += near_second[i * PARTS + k]; } c[i] = p + q; left -= q * q; }
            c[j + 1] = std::sqrt(std::max(left, 0.0));
            for (int i = 0; i < j; i++) { const R t = cosine[i] * c[i] + sine[i] * c[i + 1]; c[i + 1] = cosine[i] * c[i + 1] - sine[i] * c[i]; c[i] = t; }
            const R l = std::hypot(c[j], c[j + 1]); cosine.push_back(c[j] / l); sine.push_back(c[j + 1] / l); c[j] = l;
            g.push_back(-sine[j] * g[j]); g[j] *= cosine[j]; H.push_back(c); used++;
        }
        for (int j = used - 1; j >= 0; j--) { for (int i = j + 1; i < used; i++) g[j] -= H[i][j] * g[i]; g[j] /= H[j][j]; }
        y.assign(g.begin(), g.begin() + used);
    };
#ifdef __CUDACC__
    const int repeats = argc > 2 ? std::atoi(argv[2]) : 60;
#else
    const int repeats = 11;
#endif
    for (int rep = 0; rep < repeats; rep++) { ok(cudaMemcpy(s.V, r0.data(), 8 * size, cudaMemcpyHostToDevice)); ok(cudaDeviceSynchronize()); const double t = now(); solve(); if (rep >= 10) times.push_back(now() - t); }
    std::sort(times.begin(), times.end()); const double middle = times[times.size() / 2];
    std::printf("solve: %d applications, %.1f us (p10 %.1f, p90 %.1f): %.1f us an application\n", used, middle, times[times.size() / 10], times[times.size() * 9 / 10], middle / used);
    // The card's solution against the system itself, in plain arithmetic on the host.
    std::vector<R> Z(size * used), x(size); ok(cudaMemcpy(Z.data(), s.Z, 8 * Z.size(), cudaMemcpyDeviceToHost));
    for (int j = 0; j < used; j++) for (size_t e = 0; e < size; e++) x[e] += y[j] * Z[j * size + e];
    auto residual = [&](const std::vector<R> &v) { R sum = 0; std::vector<R> q(n), c(n); for (int k = 0; k < W; k++) for (int r = 0; r < n; r++) {
        R gz = 0, cz = 0; for (int p = start[r]; p < start[r + 1]; p++) { const R z = v[(size_t)column[p] * W + k]; gz += G[(size_t)p * W + k] * z; cz += C[(size_t)p * W + k] * z; }
        const R before = q1[k] * q[r] + i1[k] * c[r]; c[r] = before + a[k] * cz; q[r] = cz; const R d = (b[(size_t)r * W + k] - gz - c[r]) * scale[(size_t)r * W + k]; sum += d * d; } return std::sqrt(sum) / first; };
    R apart = 0, large = 0; for (size_t e = 0; e < size; e++) { apart = std::max(apart, std::fabs(x[e] - x_host[e])); large = std::max(large, std::fabs(x_host[e])); }
    std::printf("true residual over the start: card %.3e, host %.3e; largest difference %.3e V where the largest update is %.3e V\n", residual(x), residual(x_host), apart, large);
#ifdef __CUDACC__
    auto each = [&](const char *name, auto launch) { std::vector<double> alone; for (int i = 0; i < 120; i++) { const double t = now(); launch(); ok(cudaDeviceSynchronize()); if (i >= 20) alone.push_back(now() - t); }
        std::sort(alone.begin(), alone.end()); const double t = now(); for (int i = 0; i < 200; i++) launch(); ok(cudaDeviceSynchronize()); std::printf("  %-18s launch and wait %6.2f us, queued %6.2f us\n", name, alone[50], (now() - t) / 200); };
    const int j = used / 2;
    each("nothing", [&] { nothing<<<1, 1>>>(); }); each("precondition", [&] { precondition<<<groups(blocks), PER>>>(s, 0); }); each("product", [&] { product<<<groups(size), PER>>>(s, 0); });
    each("through_time", [&] { through_time<<<groups(n), PER>>>(s); }); each("dots, half way", [&] { dots<<<(j + 1) * PARTS, PER>>>(s, j, first_parts); }); each("leave, half way", [&] { leave<<<groups(size), PER>>>(s, j, first_parts, 0); });
#endif
    return 0;
}
