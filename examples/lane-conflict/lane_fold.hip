#include <hip/hip_runtime.h>

// The counterexample the documentation cites. `t / 1000` reads the lane id,
// so dependence calls it lane-varying, and it is 0 for every lane of a
// 64-lane wavefront, so every lane stores the same thing. Calling this a
// fault because it reads a lane id would blame a correct kernel.
//
// P0-6 compares the two values rather than their dependence, finds them
// equal, and passes.
extern "C" __global__ void lane_fold_kernel(int* out, int n) {
  __shared__ int s[64];
  const int t = threadIdx.x;

  s[0] = t / 1000;
  __syncthreads();

  out[t] = s[t & 31];
}
