#include <hip/hip_runtime.h>
__device__ __shared__ int bar;
extern "C" __global__ void nb_imm(int *out) {
  out[threadIdx.x] = threadIdx.x;
  __builtin_amdgcn_s_barrier_init(&bar, 256);
  __builtin_amdgcn_s_barrier_signal(1);
  __builtin_amdgcn_s_barrier_wait(1);
  out[threadIdx.x] += 1;
}
