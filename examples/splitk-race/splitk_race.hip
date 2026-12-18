// Test kernel for rocm-kernel-verify.
// It copies the index shape of a split-K GEMM epilogue:
//   - split-K over blockIdx.z, with an int64 slice stride;
//   - a 4x4 micro-tile per thread, so 256 threads tile BM x BN exactly;
//   - int64 store addresses;
//   - LDS staging with barriers;
//   - a K loop whose trip count is only known at run time.
#include <hip/hip_runtime.h>

#define BM 64
#define BN 64
#define BK 32
#define TM 4
#define TN 4
#define NT 256

extern "C" __global__ void __launch_bounds__(NT, 1)
splitk_kernel(const float * __restrict__ A, const float * __restrict__ B,
              float * __restrict__ dst, const int M, const int N, const int K,
              const long long ldd, const int kt_per, const long long dst_z_stride)
{
    __shared__ float As[BM * BK];
    __shared__ float Bs[BK * BN];

    const int row0 = blockIdx.y * BM;
    const int col0 = blockIdx.x * BN;

    // Split-K: block z handles K tiles [z*kt_per, (z+1)*kt_per).
    const int kbeg = blockIdx.z * kt_per * BK;
    const int kend = min(K, kbeg + kt_per * BK);

    dst += blockIdx.z * dst_z_stride;

    const int tid = threadIdx.x;
    const int ty  = tid / 16;   // row group,    0..15
    const int tx  = tid % 16;   // column group, 0..15
    const int i0  = ty * TM;    // 0..60
    const int j0  = tx * TN;    // 0..60

    float acc[TM][TN];
#pragma unroll
    for (int m = 0; m < TM; ++m) {
#pragma unroll
        for (int n = 0; n < TN; ++n) {
            acc[m][n] = 0.f;
        }
    }

    for (int k = kbeg; k < kend; k += BK) {
        for (int t = tid; t < BM * BK; t += NT) {
            As[t] = A[(long long) (row0 + t / BK) * K + (k + t % BK)];
        }
        for (int t = tid; t < BK * BN; t += NT) {
            Bs[t] = B[(long long) (col0 + t / BK) * K + (k + t % BK)];
        }
        __syncthreads();
        for (int kk = 0; kk < BK; ++kk) {
#pragma unroll
            for (int m = 0; m < TM; ++m) {
#pragma unroll
                for (int n = 0; n < TN; ++n) {
                    acc[m][n] += As[(i0 + m) * BK + kk] * Bs[(j0 + n) * BK + kk];
                }
            }
        }
        // BUG: no __syncthreads() here. The next tile overwrites As and Bs
        // while other work items are still reading them.
    }

    // Epilogue. Each thread writes a TM x TN micro-tile.
#pragma unroll
    for (int n = 0; n < TN; ++n) {
#pragma unroll
        for (int m = 0; m < TM; ++m) {
            const int r = row0 + i0 + m;
            const int c = col0 + j0 + n;
            if (r < M && c < N) {
                dst[(long long) c * ldd + r] = acc[m][n];
            }
        }
    }
}
