// The same kernel without the setup. Nothing initialises barrier 1, so the
// wait has nothing that can release it.
#include <hip/hip_runtime.h>
extern "C" __global__ void nb_bug(int *out) {
  out[threadIdx.x] = threadIdx.x;
  __builtin_amdgcn_s_barrier_signal(1);
  __builtin_amdgcn_s_barrier_wait(1);
  out[threadIdx.x] += 1;
}
