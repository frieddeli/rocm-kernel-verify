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

/* A module function is an opaque runtime handle. The library never
 * dereferences it; it only hands it back to the real entry point.
 *
 * This is deliberately a pointer to an incomplete struct, exactly as HIP
 * declares it, and NOT `void *`. A `void *` typedef accepts a declaration
 * that real HIP rejects, so the library would compile here and fail to
 * build against ROCm. It did: the first version of the module hook took
 * `void *f` and broke on the real header. */
struct ihipModuleSymbol_t;
typedef struct ihipModuleSymbol_t *hipFunction_t;

/* Likewise an opaque handle, passed straight through. */
struct ihipEvent_t;
typedef struct ihipEvent_t *hipEvent_t;

struct ihipGraph;
typedef struct ihipGraph *hipGraph_t;
struct hipGraphNode;
typedef struct hipGraphNode *hipGraphNode_t;
struct hipGraphExec;
typedef struct hipGraphExec *hipGraphExec_t;

/* The direction of a memory copy. The library records the value and does
 * not act on it, so only the names and their order have to agree with
 * HIP's; the library never compares against a particular one.
 */
typedef enum hipMemcpyKind {
  hipMemcpyHostToHost = 0,
  hipMemcpyHostToDevice = 1,
  hipMemcpyDeviceToHost = 2,
  hipMemcpyDeviceToDevice = 3,
  hipMemcpyDefault = 4
} hipMemcpyKind;

/* Declared in the order HIP declares it, which is alphabetical by field
 * name rather than logical: blockDim comes BEFORE gridDim. The library
 * reads this struct through a pointer the application owns, so the order
 * has to agree exactly or every field would be read from the wrong place.
 */
/* Stream capture. The mode and the status are enums in HIP, not plain
   integers: a hook declared with `unsigned` conflicts with the real
   declaration and will not compile against the real header. */
typedef enum hipStreamCaptureMode {
  hipStreamCaptureModeGlobal = 0,
  hipStreamCaptureModeThreadLocal,
  hipStreamCaptureModeRelaxed
} hipStreamCaptureMode;

typedef enum hipStreamCaptureStatus {
  hipStreamCaptureStatusNone = 0,
  hipStreamCaptureStatusActive,
  hipStreamCaptureStatusInvalidated
} hipStreamCaptureStatus;

/* Enough of the pool properties for the allocation node's layout to match
   the real one. The library reads `bytesize` and `dptr`, so every field
   before them has to be the right size. */
typedef struct hipMemLocation {
  int type;
  int id;
} hipMemLocation;

typedef struct hipMemPoolProps {
  int allocType;
  int handleTypes;
  hipMemLocation location;
  void *win32SecurityAttributes;
  size_t maxSize;
  unsigned short reserved[56];
} hipMemPoolProps;

typedef struct hipMemAccessDesc {
  hipMemLocation location;
  int flags;
} hipMemAccessDesc;

/* A graph allocation node. `dptr` is filled in by the call: the device
   pointer the node will produce when the graph runs. `bytesize` is how big
   it will be, which is an extent the runtime cannot be asked for yet. */
typedef struct hipMemAllocNodeParams {
  hipMemPoolProps poolProps;
  const hipMemAccessDesc *accessDescs;
  size_t accessDescCount;
  size_t bytesize;
  void *dptr;
} hipMemAllocNodeParams;

/* The 3D copy parameters. A copy stated this way is only sometimes a flat
   one, and only the flat case can be bounded exactly from these fields. */
typedef struct hipPitchedPtr {
  void *ptr;
  size_t pitch;
  size_t xsize;
  size_t ysize;
} hipPitchedPtr;

typedef struct hipPos {
  size_t x;
  size_t y;
  size_t z;
} hipPos;

typedef struct hipExtent {
  size_t width;
  size_t height;
  size_t depth;
} hipExtent;

typedef struct hipMemcpy3DParms {
  void *srcArray;
  hipPos srcPos;
  hipPitchedPtr srcPtr;
  void *dstArray;
  hipPos dstPos;
  hipPitchedPtr dstPtr;
  hipExtent extent;
  hipMemcpyKind kind;
} hipMemcpy3DParms;

/* A host callback node. The callback is arbitrary host code, so nothing
   here says what it reads or writes. */
/* What hipGraphExecUpdate reports. Only "success" means the exec took the
   source graph's parameters. */
typedef enum hipGraphExecUpdateResult {
  hipGraphExecUpdateSuccess = 0,
  hipGraphExecUpdateError = 1,
  hipGraphExecUpdateErrorTopologyChanged = 2,
  hipGraphExecUpdateErrorNodeTypeChanged = 3,
  hipGraphExecUpdateErrorFunctionChanged = 4,
  hipGraphExecUpdateErrorParametersChanged = 5,
  hipGraphExecUpdateErrorNotSupported = 6,
  hipGraphExecUpdateErrorUnsupportedFunctionChange = 7
} hipGraphExecUpdateResult;

typedef struct hipHostNodeParams {
  void (*fn)(void *userData);
  void *userData;
} hipHostNodeParams;

/* A memset node. Unlike a host callback this has an extent, so it can be
   checked against its buffer. */
typedef struct hipMemsetParams {
  void *dst;
  unsigned int elementSize;
  size_t height;
  size_t pitch;
  unsigned int value;
  size_t width;
} hipMemsetParams;

typedef struct hipKernelNodeParams {
  dim3 blockDim;
  void **extra;
  void *func;
  dim3 gridDim;
  void **kernelParams;
  unsigned int sharedMemBytes;
} hipKernelNodeParams;
