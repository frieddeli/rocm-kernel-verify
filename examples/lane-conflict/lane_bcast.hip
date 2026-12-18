#include <hip/hip_runtime.h>

// Every lane writes the SAME value to the same LDS byte. The hardware fixes
// no order between lanes inside one instruction, and it does not need to:
// whichever lane wins, the byte holds 1.0f.
//
// This is the legal broadcast the docs cite as the reason P0-6 cannot say
// FAIL on a lane conflict. The stored value reads no lane id, so it can be
// proved the same in every lane without modelling floats at all.
extern "C" __global__ void lane_bcast_kernel(float* out, int n) {
  __shared__ float slot[64];
  const int t = threadIdx.x;

  slot[0] = 1.0f;
  __syncthreads();

  if (t < n) out[t] = slot[0];
}
