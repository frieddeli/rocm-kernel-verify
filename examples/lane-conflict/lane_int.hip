#include <hip/hip_runtime.h>

// An integer store, so the value is one the slicer can translate. Every lane
// writes a different value to the same LDS byte, and the read is at a
// lane-varying index so the write cannot be forwarded away.
extern "C" __global__ void lane_int_kernel(int* out, int n) {
  __shared__ int s[64];
  const int t = threadIdx.x;

  s[0] = t;
  __syncthreads();

  out[t] = s[t & 31];
}
