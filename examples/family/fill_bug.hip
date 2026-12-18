#include <hip/hip_runtime.h>

#define BS 64

// An off-by-one guard. `i <= n` should be `i < n`.
//
// At n = 64 with a block of 64 the bug is invisible: the grid is one block,
// so `i` never reaches 64 and the guard is never asked the question it gets
// wrong. The kernel writes elements 0 to 63 and passes.
//
// At n = 65 the grid is two blocks, `i` reaches 65, and the kernel writes
// one element past the region.
//
// The block size is a compile-time constant, as a tiled kernel's is. Reading
// `blockDim.x` instead would compile to a load from the dispatch packet,
// and the slicer refuses an address that depends on a load.
extern "C" __global__ void fill_kernel(float* out, int n) {
  int i = blockIdx.x * BS + threadIdx.x;
  if (i <= n) out[i] = 1.0f;
}
