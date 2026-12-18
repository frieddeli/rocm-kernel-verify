/* A stub of the few HIP declarations rkv_capture.cpp uses.
 *
 * It exists so the capture library can be compiled and type-checked on a
 * machine with no ROCm installed, such as a continuous-integration runner.
 * It is NOT used when the library is built for real: that uses the HIP
 * headers from $(ROCM)/include, and `make -C host` points there.
 *
 * `dim3` is declared exactly as HIP declares its layout: three uint32_t in
 * order. The library passes one by value across the interposed call, so the
 * layout has to agree.
 */
#pragma once

#include <cstddef>
#include <cstdint>

typedef enum {
  hipSuccess = 0,
  hipErrorNotSupported = 801,
} hipError_t;

typedef void *hipStream_t;
typedef void *hipDeviceptr_t;

typedef enum {
  HIP_POINTER_ATTRIBUTE_RANGE_START_ADDR = 9,
  HIP_POINTER_ATTRIBUTE_RANGE_SIZE = 10,
} hipPointer_attribute;

struct dim3 {
  uint32_t x, y, z;
};
