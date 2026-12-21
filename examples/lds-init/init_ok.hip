#include <hip/hip_runtime.h>
#define BS 64

// Every work item writes its LDS slot, with the identity for the tail, so
// the reduction never reads a slot nobody wrote.
extern "C" __global__ void reduce_kernel(float* out, const float* in, int n) {
  __shared__ float s[BS];
  int t = threadIdx.x;
  int i = blockIdx.x * BS + t;
  s[t] = (i < n) ? in[i] : 0.0f;
  __syncthreads();
  for (int k = BS / 2; k > 0; k >>= 1) {
    if (t < k) s[t] += s[t + k];
    __syncthreads();
  }
  if (t == 0) out[blockIdx.x] = s[0];
}
