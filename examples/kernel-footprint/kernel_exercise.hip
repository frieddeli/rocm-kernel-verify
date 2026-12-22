// A kernel and a copy on two streams, so P0-17 has a launch to bound.
//
// P0-14 and P0-16 order the operations whose footprint the capture can
// state. A kernel was refused, because a trace does not carry what a
// kernel touches. P0-17 takes that from the kernel's own accesses, which
// P0-1 already walks, so the pair can be judged.
//
// Pass "ok" for the ordered case and "bug" for the unordered one. The two
// differ by an event.
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstring>

// The block size is a constant, as it is in every other example here.
// `blockDim` would be read from the implicit-argument block, whose layout
// this model does not know, and P0-1 refuses a kernel it cannot read
// rather than guess at the offsets.
static const int NT = 64;

__global__ void scale(float *out, const float *in, int n) {
  int i = blockIdx.x * NT + threadIdx.x;
  if (i < n) out[i] = in[i] * 2.0f;
}

#define OK(x)                                                              \
  do {                                                                     \
    hipError_t e_ = (x);                                                   \
    if (e_ != hipSuccess) {                                                \
      printf("FAIL %s: %s\n", #x, hipGetErrorString(e_));                  \
      return 1;                                                            \
    }                                                                      \
  } while (0)

static const int N = 256;
static const size_t BYTES = N * sizeof(float);

int main(int argc, char **argv) {
  const bool bug = argc > 1 && strcmp(argv[1], "bug") == 0;

  hipStream_t s1, s2;
  OK(hipStreamCreateWithFlags(&s1, hipStreamDefault));
  OK(hipStreamCreateWithFlags(&s2, hipStreamDefault));

  float *a, *b, *src;
  OK(hipMalloc(&a, BYTES));
  OK(hipMalloc(&b, BYTES));
  OK(hipMalloc(&src, BYTES));

  // The kernel writes `a` on s1. The copy reads `a` on s2.
  hipLaunchKernelGGL(scale, dim3(4), dim3(64), 0, s1, a, src, N);

  if (!bug) {
    hipEvent_t e;
    OK(hipEventCreate(&e));
    OK(hipEventRecord(e, s1));
    OK(hipStreamWaitEvent(s2, e, 0));
    OK(hipMemcpyAsync(b, a, BYTES, hipMemcpyDeviceToDevice, s2));
    OK(hipStreamSynchronize(s2));
    OK(hipEventDestroy(e));
    printf("ok: the event orders the kernel and the copy\n");
  } else {
    OK(hipMemcpyAsync(b, a, BYTES, hipMemcpyDeviceToDevice, s2));
    OK(hipStreamSynchronize(s2));
    printf("bug: nothing orders the kernel and the copy\n");
  }

  OK(hipStreamSynchronize(s1));
  OK(hipFree(a));
  OK(hipFree(b));
  OK(hipFree(src));
  OK(hipStreamDestroy(s1));
  OK(hipStreamDestroy(s2));
  return 0;
}
