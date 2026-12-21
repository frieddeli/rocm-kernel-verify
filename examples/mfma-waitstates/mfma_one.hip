#include <hip/hip_runtime.h>
typedef float f32x16 __attribute__((ext_vector_type(16)));
typedef _Float16 f16x4 __attribute__((ext_vector_type(4)));

// One matrix instruction, then a read of its result. The compiler inserts
// the wait states the hazard needs.
extern "C" __global__ void mfma_one(f32x16 *out, const f16x4 *a,
                                    const f16x4 *b) {
  f32x16 c = {0};
  c = __builtin_amdgcn_mfma_f32_32x32x8f16(a[0], b[0], c, 0, 0, 0);
  out[threadIdx.x] = c;
}
