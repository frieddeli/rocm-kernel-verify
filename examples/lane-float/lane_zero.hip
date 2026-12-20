// Two lanes of one wavefront write one LDS byte at one instruction, with
// two bit patterns of ONE number: +0.0 and -0.0.
//
// The value is built from the lane id as a bit pattern and bitcast, so the
// compiler cannot fold the two cases together: `__uint_as_float` is a
// reinterpretation, not arithmetic.
#include <hip/hip_runtime.h>

extern "C" __global__ void lane_zero_kernel(float *out) {
  __shared__ float s[1];
  const int t = threadIdx.x;
  // Lane 0 builds 0x00000000 (+0.0); lane 1 builds 0x80000000 (-0.0).
  const unsigned bits = ((unsigned)(t & 1)) << 31;
  s[0] = __uint_as_float(bits);
  __syncthreads();
  out[t] = s[0];
}
