#include <hip/hip_runtime.h>
#define BS 64

// The row comes from an index tensor where -1 marks an invalid slot, and
// nothing checks for it. This is the shape of FlashAttention PR 2755: a
// scatter-reduce epilogue adding atomically at rows read from a top-k index
// tensor, with -1 for an empty slot, giving atomic adds at row -1.
extern "C" __global__ void scatter_kernel(float* out, const int* idx,
                                          const float* val, int n) {
  int i = blockIdx.x * BS + threadIdx.x;
  if (i < n) {
    int row = idx[i];
    atomicAdd(&out[row], val[i]);
  }
}
