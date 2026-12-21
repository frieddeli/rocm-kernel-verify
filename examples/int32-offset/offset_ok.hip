#include <hip/hip_runtime.h>

#define BS 64
#define STRIDE 1048576

// The same kernel with the offset computed in 64 bits. Nothing wraps.
extern "C" __global__ void offset_kernel(float* out, int n) {
  int i = blockIdx.x * BS + threadIdx.x;
  long off = (long)i * STRIDE;
  if (i < n) out[off] = 1.0f;
}
