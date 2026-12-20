// The contrast: two lanes write one byte with two DIFFERENT numbers,
// +0.0 and 2.0. This one must stay a fault.
#include <hip/hip_runtime.h>

extern "C" __global__ void lane_two_kernel(float *out) {
  __shared__ float s[1];
  const int t = threadIdx.x;
  // Lane 0 builds 0x00000000 (+0.0); lane 1 builds 0x40000000 (2.0).
  const unsigned bits = ((unsigned)(t & 1)) << 30;
  s[0] = __uint_as_float(bits);
  __syncthreads();
  out[t] = s[0];
}
