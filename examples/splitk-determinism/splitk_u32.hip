// The same shape, with an integer add. Integer addition commutes exactly,
// so every order gives one answer.
#include <hip/hip_runtime.h>
extern "C" __global__ void splitk_u32(unsigned *out, const unsigned *in,
                                      int n) {
  unsigned acc = 0u;
  for (int i = blockIdx.x * blockDim.x + threadIdx.x; i < n;
       i += gridDim.x * blockDim.x)
    acc += in[i];
  atomicAdd(&out[0], acc);
}
