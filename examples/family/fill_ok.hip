#include <hip/hip_runtime.h>

#define BS 64

// The same kernel with the guard written correctly.
//
// The block size is a compile-time constant, as a tiled kernel's is. Reading
// `blockDim.x` instead would compile to a load from the dispatch packet,
// and the slicer refuses an address that depends on a load.
extern "C" __global__ void fill_kernel(float* out, int n) {
  int i = blockIdx.x * BS + threadIdx.x;
  if (i < n) out[i] = 1.0f;
}
