#include <hip/hip_runtime.h>

// Every lane writes the same value, and the value is not a constant: it is
// a kernel argument, which is the same for every work item by definition.
// The read is at a lane-varying index, so the compiler cannot forward the
// write and delete the array.
extern "C" __global__ void lane_uniform_kernel(float* out, int n) {
  __shared__ float s[64];
  const int t = threadIdx.x;

  s[0] = (float)n;
  __syncthreads();

  out[t] = s[t & 31];
}
