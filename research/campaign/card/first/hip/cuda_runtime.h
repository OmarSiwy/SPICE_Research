// HIP's names for the few calls of CUDA's runtime that the programs of this folder and ../kernel use, so that the same source
// compiles for an AMD card: hipcc -x hip -I hip. Compiled only: none has run on one.
#pragma once
#include <hip/hip_runtime.h>
#define cudaError_t hipError_t
#define cudaSuccess hipSuccess
#define cudaGetErrorString hipGetErrorString
#define cudaMalloc hipMalloc
#define cudaMemset hipMemset
#define cudaMemcpy hipMemcpy
#define cudaMemcpyAsync hipMemcpyAsync
#define cudaMemcpyHostToDevice hipMemcpyHostToDevice
#define cudaMemcpyDeviceToHost hipMemcpyDeviceToHost
#define cudaHostAlloc hipHostMalloc
#define cudaDeviceSynchronize hipDeviceSynchronize
#define cudaSetDeviceFlags hipSetDeviceFlags
#define cudaDeviceScheduleSpin hipDeviceScheduleSpin
#define cudaDeviceProp hipDeviceProp_t
#define cudaGetDeviceProperties hipGetDeviceProperties
