#include <hip/hip_runtime.h>
#define BS 64

// Only the work items with a live input write their LDS slot. The tail
// slots are never written by anybody, and the reduction reads them.
//
// LDS is not zeroed between dispatches, so those reads return whatever the
// last kernel left. This is the shape of FlashAttention PR 2906, where a
// tile with no live key block never wrote its accumulator and the epilogue
// zeroed the leftover by scaling it by 0.0: zeros most of the time, and a
// NaN whenever an earlier kernel had left an infinity there.
extern "C" __global__ void reduce_kernel(float* out, const float* in, int n) {
  __shared__ float s[BS];
  int t = threadIdx.x;
  int i = blockIdx.x * BS + t;
  if (i < n) s[t] = in[i];
  __syncthreads();
  for (int k = BS / 2; k > 0; k >>= 1) {
    if (t < k) s[t] += s[t + k];
    __syncthreads();
  }
  if (t == 0) out[blockIdx.x] = s[0];
}
