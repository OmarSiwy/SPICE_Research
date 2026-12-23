// The same kernel three ways on logic_10k's window: nvcc with shuffles, nvcc with shared memory, Zig with shared memory (row.ptx).
#include <cuda.h>
#include <cuda_runtime.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>
#define ok(e) do { if (int c_ = (int)(e)) { std::printf("%s: %d\n", #e, c_); std::exit(1); } } while (0)
static double now() { return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
#define ARGS int rows, const int *start, const int *column, const float *G, const float *C, const float *a, const float *q1, const float *i1, const float *scale, const float *z, double *w
#define SUM const int i = blockIdx.x * 256 + threadIdx.x, u = i / 32, k = i % 32; if (u >= rows) return; float g = 0, c = 0; for (int p = start[u]; p < start[u + 1]; p++) { const float x = z[(size_t)column[p] * 32 + k]; g += G[(size_t)p * 32 + k] * x; c += C[(size_t)p * 32 + k] * x; }
__global__ void warp(ARGS) { SUM
    const float last = __shfl_up_sync(~0u, c, 1); float t = k ? i1[k] : 0, n = a[k] * c + (k ? q1[k] * last : 0);
    for (int d = 1; d < 32; d *= 2) { const float t1 = __shfl_up_sync(~0u, t, d), b = __shfl_up_sync(~0u, n, d); if (k >= d) { n += t * b; t *= t1; } } w[i] = (g + n) * scale[i]; }
__global__ void shared(ARGS) { __shared__ float q[256], T[2][256], S[2][256]; SUM
    const int m = threadIdx.x; q[m] = c; __syncthreads(); float t = k ? i1[k] : 0, n = a[k] * c + (k ? q1[k] * q[m - 1] : 0);
    for (int d = 1, side = 0; d < 32; d *= 2, side ^= 1) { T[side][m] = t; S[side][m] = n; __syncthreads(); if (k >= d) { n += t * S[side][m - d]; t *= T[side][m - d]; } } w[i] = (g + n) * scale[i]; }
int main(int argc, char** argv) {
    std::ifstream f(argv[1], std::ios::binary); int head[4]; double stop; f.read((char*)head, 16); f.read((char*)&stop, 8); const int n = head[0], W = head[1], E = head[2]; if (W != 32) return 2;
    ok(cudaSetDeviceFlags(cudaDeviceScheduleSpin)); auto put = [&](auto& v) { void* d; ok(cudaMalloc(&d, v.size() * sizeof v[0])); ok(cudaMemcpy(d, v.data(), v.size() * sizeof v[0], cudaMemcpyHostToDevice)); return d; };
    auto ints = [&](size_t c) { std::vector<int> v(c); f.read((char*)v.data(), 4 * c); return v; }; auto half = [&](size_t c) { std::vector<double> v(c); f.read((char*)v.data(), 8 * c); return std::vector<float>(v.begin(), v.end()); };
    auto st = ints(n + 1), co = ints(E), in = ints(E); auto a = half(W), q1 = half(W), i1 = half(W), G = half((size_t)E * W), C = half((size_t)E * W), b = half((size_t)n * W), sc = half((size_t)n * W); std::vector<float> z(b.size()); for (size_t i = 0; i < z.size(); i++) z[i] = std::sin(.1 * i);
    int *S = (int*)put(st), *K = (int*)put(co); float *A = (float*)put(a), *Q = (float*)put(q1), *I = (float*)put(i1), *g = (float*)put(G), *c = (float*)put(C), *s = (float*)put(sc), *Z = (float*)put(z); double* w[3]; for (auto& p : w) ok(cudaMalloc(&p, 8 * z.size()));
    std::ifstream pf(argv[2]); std::string ptx((std::istreambuf_iterator<char>(pf)), {}); CUmodule mod; CUfunction zig; ok(cuModuleLoadData(&mod, ptx.c_str())); ok(cuModuleGetFunction(&zig, mod, "product_zig")); int regs; ok(cuFuncGetAttribute(&regs, CU_FUNC_ATTRIBUTE_NUM_REGS, zig));
    const int groups = (n * 32 + 255) / 256; void* args[] = {(void*)&n, &S, &K, &g, &c, &A, &Q, &I, &s, &Z, &w[2]};
    auto run = [&](int which) { if (which == 0) warp<<<groups, 256>>>(n, S, K, g, c, A, Q, I, s, Z, w[0]); else if (which == 1) shared<<<groups, 256>>>(n, S, K, g, c, A, Q, I, s, Z, w[1]); else ok(cuLaunchKernel(zig, groups, 1, 1, 256, 1, 1, 0, 0, args, 0)); };
    std::vector<double> t[3]; for (int r = 0; r < 60; r++) for (int k = 0; k < 3; k++) { ok(cudaDeviceSynchronize()); const double b0 = now(); for (int j = 0; j < 20; j++) run(k); ok(cudaDeviceSynchronize()); t[k].push_back((now() - b0) / 20); }
    std::vector<double> got[3]; for (int k = 0; k < 3; k++) { got[k].resize(z.size()); ok(cudaMemcpy(got[k].data(), w[k], 8 * z.size(), cudaMemcpyDeviceToHost)); }
    const char* name[] = {"nvcc, warp shuffles", "nvcc, shared memory", "Zig, shared memory"}; for (int k = 0; k < 3; k++) { std::sort(t[k].begin(), t[k].end()); size_t other = 0; double most = 0, far = 0; for (size_t i = 0; i < z.size(); i++) { other += got[k][i] != got[0][i]; most = std::max(most, std::fabs(got[0][i])); far = std::max(far, std::fabs(got[k][i] - got[0][i])); } std::printf("%-20s %.2f us (p10 %.2f, p90 %.2f), %zu of %zu values differ, by at most %.1e of the largest\n", name[k], t[k][30], t[k][6], t[k][54], other, z.size(), far / most); }
    std::printf("registers of the Zig kernel %d\n", regs);
}
