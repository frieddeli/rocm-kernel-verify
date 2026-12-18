#include <hip/hip_runtime.h>

// Every lane writes LDS slot 0 in ONE instruction. The hardware fixes no
// order between lanes inside one instruction, so which value survives is
// unspecified.
//
// There is no barrier problem here and no cross-wavefront race, so P0-4
// passes. The conflict is between lanes of one wavefront, at one
// instruction, which is exactly what P0-6 looks for.
extern "C" __global__ void lane_conflict_kernel(float* out, int n) {
  __shared__ float slot[64];
  const int t = threadIdx.x;

  // Each lane writes a different value to the SAME byte.
  slot[0] = (float)t;
  __syncthreads();

  if (t < n) out[t] = slot[0];
}
