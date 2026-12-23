// The driver calls of ../kernel/loop.cu under HIP's names. See cuda_runtime.h.
#pragma once
#include "cuda_runtime.h"
#define CUmodule hipModule_t
#define CUfunction hipFunction_t
#define CUdeviceptr hipDeviceptr_t
#define cuModuleLoad hipModuleLoad
#define cuModuleGetFunction hipModuleGetFunction
#define cuLaunchKernel hipModuleLaunchKernel
#define cudaSetDevice hipSetDevice
