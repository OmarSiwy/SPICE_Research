// One source for three builds: NVIDIA's compiler, HIP (its names stand in for CUDA's, hip/), and the processor, where the same
// bodies run in plain loops so that every program is checked before it is ever sent to a card.
#pragma once
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
const int PER = 256;                    // threads a block
#if defined(__CUDACC__) || defined(__HIPCC__)
#define CARD 1
#include <cuda_runtime.h>
#define HD __host__ __device__ __forceinline__
#define ok(e) do { cudaError_t c_ = (e); if (c_ != cudaSuccess) { std::fprintf(stderr, "%s: %s\n", #e, cudaGetErrorString(c_)); std::exit(1); } } while (0)
template <class F> __global__ void each_(F f, int count) { const int i = blockIdx.x * PER + threadIdx.x; if (i < count) f(i); }
#define EACH(count, body) do { const int c__ = (count); if (c__ > 0) { auto f__ = [=] __device__(int i) { body; }; each_<<<(c__ + PER - 1) / PER, PER>>>(f__, c__); } } while (0)
// A body in two halves around a meeting of the block: every thread leaves a number in `cell`, then some add them up.
template <class F> __global__ void team_(F f) { __shared__ float cell[PER]; f.first(blockIdx.x, threadIdx.x, cell); __syncthreads(); f.second(blockIdx.x, threadIdx.x, cell); }
template <class F> void team(int blocks, const F& f) { if (blocks > 0) team_<<<blocks, PER>>>(f); }
template <class T> T* room(size_t c) { void* p; ok(cudaMalloc(&p, (c + 1) * sizeof(T))); ok(cudaMemset(p, 0, c * sizeof(T))); return (T*)p; }
template <class T> T* put(const std::vector<T>& v) { T* p = room<T>(v.size()); if (!v.empty()) ok(cudaMemcpy(p, v.data(), v.size() * sizeof(T), cudaMemcpyHostToDevice)); return p; }
template <class T> void get(std::vector<T>& v, const T* p) { ok(cudaMemcpy(v.data(), p, v.size() * sizeof(T), cudaMemcpyDeviceToHost)); }
inline void wait() { ok(cudaDeviceSynchronize()); }
inline std::string card_name() { ok(cudaSetDeviceFlags(cudaDeviceScheduleSpin)); cudaDeviceProp p; ok(cudaGetDeviceProperties(&p, 0)); return p.name; }
#else
#define HD inline
#define EACH(count, body) do { const int c__ = (count); for (int i = 0; i < c__; i++) { body; } } while (0)
template <class F> void team(int blocks, const F& f) { for (int b = 0; b < blocks; b++) { float cell[PER]; for (int t = 0; t < PER; t++) f.first(b, t, cell); for (int t = 0; t < PER; t++) f.second(b, t, cell); } }
template <class T> T* room(size_t c) { return (T*)std::calloc(c + 1, sizeof(T)); }
template <class T> T* put(const std::vector<T>& v) { T* p = room<T>(v.size()); std::memcpy(p, v.data(), v.size() * sizeof(T)); return p; }
template <class T> void get(std::vector<T>& v, const T* p) { std::memcpy(v.data(), p, v.size() * sizeof(T)); }
inline void wait() {}
inline std::string card_name() { return "processor (a check, its times mean nothing)"; }
#endif
inline double now() { return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
struct Times { std::vector<double> t; void add(double v) { t.push_back(v); } double at(double share) { std::sort(t.begin(), t.end()); return t[std::min(t.size() - 1, (size_t)(share * t.size()))]; } };
