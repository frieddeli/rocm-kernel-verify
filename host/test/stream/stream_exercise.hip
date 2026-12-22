// Order work with streams and events, and let the capture record it.
//
// P0-14 reads a graph's edges. A graph is not the only thing that orders
// work: stream order, an event recorded in one stream and waited on in
// another, the null stream's implicit synchronisation, and a host-side
// synchronise all do it too.
//
// Each case gets its own pair of buffers, so the only conflicting pairs
// are inside a case. Pass "ok" for the three ordered cases and "bug" for
// the unordered one.
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstring>

#define OK(x)                                                              \
  do {                                                                     \
    hipError_t e_ = (x);                                                   \
    if (e_ != hipSuccess) {                                                \
      printf("FAIL %s: %s\n", #x, hipGetErrorString(e_));                  \
      return 1;                                                            \
    }                                                                      \
  } while (0)

static const size_t N = 1024;

int main(int argc, char **argv) {
  const bool bug = argc > 1 && strcmp(argv[1], "bug") == 0;

  hipStream_t s1, s2;
  OK(hipStreamCreateWithFlags(&s1, hipStreamDefault));
  OK(hipStreamCreateWithFlags(&s2, hipStreamDefault));

  void *a[4], *b[4];
  for (int i = 0; i < 4; ++i) {
    OK(hipMalloc(&a[i], N));
    OK(hipMalloc(&b[i], N));
  }

  if (!bug) {
    // Case 1: an event orders two streams.
    hipEvent_t e;
    OK(hipEventCreate(&e));
    OK(hipMemsetAsync(a[0], 0, N, s1));
    OK(hipEventRecord(e, s1));
    OK(hipStreamWaitEvent(s2, e, 0));
    OK(hipMemcpyAsync(b[0], a[0], N, hipMemcpyDeviceToDevice, s2));

    // Case 2: one stream orders itself.
    OK(hipMemsetAsync(a[1], 0, N, s1));
    OK(hipMemcpyAsync(b[1], a[1], N, hipMemcpyDeviceToDevice, s1));

    // Case 3: a host-side synchronise orders what follows it.
    OK(hipMemsetAsync(a[2], 0, N, s1));
    OK(hipStreamSynchronize(s1));
    OK(hipMemcpyAsync(b[2], a[2], N, hipMemcpyDeviceToDevice, s2));

    OK(hipStreamSynchronize(s2));
    OK(hipEventDestroy(e));
    printf("ok: three ordered cases issued\n");
  } else {
    // Case 4: two streams, a shared buffer, and nothing between them.
    OK(hipMemsetAsync(a[3], 0, N, s1));
    OK(hipMemcpyAsync(b[3], a[3], N, hipMemcpyDeviceToDevice, s2));
    OK(hipStreamSynchronize(s1));
    OK(hipStreamSynchronize(s2));
    printf("bug: one unordered case issued\n");
  }

  for (int i = 0; i < 4; ++i) {
    OK(hipFree(a[i]));
    OK(hipFree(b[i]));
  }
  OK(hipStreamDestroy(s1));
  OK(hipStreamDestroy(s2));
  return 0;
}
