// Read before a source that asks for __CUDACC__: HIP's own headers must not see that name.
#pragma once
#include <hip/hip_runtime.h>
#define __CUDACC__ 1
#ifdef __HIP_DEVICE_COMPILE__
#define __CUDA_ARCH__ 900
#endif
