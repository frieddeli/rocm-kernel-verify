#include <hip/hip_runtime.h>

#define BS 64
#define STRIDE 1048576

// The offset is computed in 32 bits. For i >= 2048 the product
// i * STRIDE passes INT32_MAX and wraps to a negative number, so the
// store lands far outside the buffer.
//
// This is the shape of PyTorch issue 190857: FlexAttention's backward
// kernel computed its K/V pointer offsets in int32, and the access became
// illegal once the flattened address passed INT32_MAX. The kernel is right
// for every small shape, which is why tests pass.
extern "C" __global__ void offset_kernel(float* out, int n) {
  int i = blockIdx.x * BS + threadIdx.x;
  int off = i * STRIDE;
  if (i < n) out[off] = 1.0f;
}
