// Split-K: every workgroup adds its partial sum into one element with a
// floating-point atomic. The rounding depends on which workgroup lands
// first, so the result is not determined by the kernel alone.
#include <hip/hip_runtime.h>
extern "C" __global__ void splitk_f32(float *out, const float *in, int n) {
  float acc = 0.0f;
  for (int i = blockIdx.x * blockDim.x + threadIdx.x; i < n;
       i += gridDim.x * blockDim.x)
    acc += in[i];
  atomicAdd(&out[0], acc);
}
