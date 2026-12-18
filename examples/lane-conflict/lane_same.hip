#include <hip/hip_runtime.h>

// Every lane writes the same integer to the same LDS byte. The value is an
// argument, so it is translatable AND equal in every lane: P0-6 compares the
// two values rather than their dependence, finds them equal, and passes.
extern "C" __global__ void lane_same_kernel(int* out, int n) {
  __shared__ int s[64];
  const int t = threadIdx.x;

  s[0] = n;
  __syncthreads();

  out[t] = s[t & 31];
}
