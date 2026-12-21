#include <hip/hip_runtime.h>
// The backend gives this LDS barrier slot 0, so the signal and the wait
// must name 0 too. Naming 1 would set up one barrier and use another.
__device__ __shared__ int bar;
extern "C" __global__ void nb_good(int *out) {
  out[threadIdx.x] = threadIdx.x;
  __builtin_amdgcn_s_barrier_init(&bar, 256);
  __builtin_amdgcn_s_barrier_signal(0);
  __builtin_amdgcn_s_barrier_wait(0);
  out[threadIdx.x] += 1;
}
