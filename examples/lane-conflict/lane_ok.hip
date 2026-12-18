#include <hip/hip_runtime.h>

// The same shape, with each lane writing its own slot. Nothing is shared
// inside an instruction, so P0-6 passes.
extern "C" __global__ void lane_ok_kernel(float* out, int n) {
  __shared__ float slot[64];
  const int t = threadIdx.x;

  slot[t] = (float)t;
  __syncthreads();

  if (t < n) out[t] = slot[63 - t];
}
