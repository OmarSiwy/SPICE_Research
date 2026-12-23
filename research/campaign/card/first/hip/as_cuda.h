// Read before a source that asks for __CUDACC__: HIP's own headers must not see that name.
#pragma once
#include <hip/hip_runtime.h>
#define __CUDACC__ 1
#ifdef __HIP_DEVICE_COMPILE__
#define __CUDA_ARCH__ 900
#endif
// Shuffles among 32 threads that all take part; an AMD wave of 64 holds two such groups.
#define __shfl_sync(all, value, from) __shfl(value, from, 32)
#define __shfl_up_sync(all, value, by) __shfl_up(value, by, 32)
