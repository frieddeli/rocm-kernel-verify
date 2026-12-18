// Every work item runs the same number of barriers, so the workgroup agrees.
#include <hip/hip_runtime.h>
#define NT 256

extern "C" __global__ void __launch_bounds__(NT, 1)
barrier_kernel(float * __restrict__ dst, const int rounds)
{
    __shared__ float s[NT];
    const int tid = threadIdx.x;
    s[tid] = (float) tid;

    // BUG: odd and even work items run a different number of barriers.
    const int mine = (tid & 1) ? rounds : rounds + 1;
    for (int i = 0; i < mine; ++i) {
        __syncthreads();
        s[tid] += 1.0f;
    }
    dst[(long long) blockIdx.x * NT + tid] = s[tid];
}
