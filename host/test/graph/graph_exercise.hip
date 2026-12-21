// Exercise every graph entry point the capture library interposes.
//
// The library has twenty-five hooks and none had ever been run: `make check`
// compiles it against a stub and says so. This runs them.
//
// Every call reports its own result. A call the runtime refuses is a fact
// about the runtime, not a failure of this program, so nothing aborts.
#include <hip/hip_runtime.h>
#include <cstdio>

#define TRY(call)                                                        \
  do {                                                                   \
    hipError_t _e = (call);                                              \
    printf("%-44s %s\n", #call, hipGetErrorName(_e));                    \
    fflush(stdout);                                                      \
  } while (0)

extern "C" __global__ void fill_kernel(float *out, int n) {
  int i = blockIdx.x * blockDim.x + threadIdx.x;
  if (i < n) out[i] = (float)i;
}

static void hostCallback(void *userData) {
  printf("    host callback ran, userData=%p\n", userData);
  fflush(stdout);
}

int main() {
  int devs = 0;
  TRY(hipGetDeviceCount(&devs));
  printf("devices: %d\n", devs);
  if (devs < 1) { printf("no device; stopping\n"); return 0; }

  const size_t N = 256, BYTES = N * sizeof(float);
  float *dA = nullptr, *dB = nullptr;
  TRY(hipMalloc(&dA, BYTES));
  TRY(hipMalloc(&dB, BYTES));

  hipGraph_t graph = nullptr, child = nullptr;
  TRY(hipGraphCreate(&graph, 0));
  TRY(hipGraphCreate(&child, 0));

  hipGraphNode_t nKernel = nullptr, nCopy = nullptr, nMemset = nullptr;
  hipGraphNode_t nEmpty = nullptr, nEvent = nullptr, nHost = nullptr;
  hipGraphNode_t nChild = nullptr, nAlloc = nullptr, nFree = nullptr;
  hipGraphNode_t nCopy3D = nullptr, nChildCopy = nullptr;

  printf("\n-- node kinds --\n");

  // A kernel node.
  int n = (int)N;
  void *args[] = {(void *)&dA, (void *)&n};
  hipKernelNodeParams kp{};
  kp.func = (void *)fill_kernel;
  kp.gridDim = dim3(1, 1, 1);
  kp.blockDim = dim3(256, 1, 1);
  kp.sharedMemBytes = 0;
  kp.kernelParams = args;
  kp.extra = nullptr;
  TRY(hipGraphAddKernelNode(&nKernel, graph, nullptr, 0, &kp));

  // A 1D copy node.
  TRY(hipGraphAddMemcpyNode1D(&nCopy, graph, nullptr, 0, dB, dA, BYTES,
                              hipMemcpyDeviceToDevice));

  // A memset node.
  hipMemsetParams ms{};
  ms.dst = dB;
  ms.elementSize = 4;
  ms.width = N;
  ms.height = 1;
  ms.value = 0;
  TRY(hipGraphAddMemsetNode(&nMemset, graph, nullptr, 0, &ms));

  // An empty node.
  TRY(hipGraphAddEmptyNode(&nEmpty, graph, nullptr, 0));

  // An event node.
  hipEvent_t ev = nullptr;
  TRY(hipEventCreate(&ev));
  TRY(hipGraphAddEventRecordNode(&nEvent, graph, nullptr, 0, ev));

  // A host callback node.
  hipHostNodeParams hp{};
  hp.fn = hostCallback;
  hp.userData = (void *)0x1234;
  TRY(hipGraphAddHostNode(&nHost, graph, nullptr, 0, &hp));

  // A child graph, with a node of its own.
  TRY(hipGraphAddMemcpyNode1D(&nChildCopy, child, nullptr, 0, dA, dB, BYTES,
                              hipMemcpyDeviceToDevice));
  TRY(hipGraphAddChildGraphNode(&nChild, graph, nullptr, 0, child));

  // A 3D copy node, stated flat.
  hipMemcpy3DParms cp{};
  cp.srcPtr = make_hipPitchedPtr(dA, BYTES, BYTES, 1);
  cp.dstPtr = make_hipPitchedPtr(dB, BYTES, BYTES, 1);
  cp.extent = make_hipExtent(BYTES, 1, 1);
  cp.kind = hipMemcpyDeviceToDevice;
  TRY(hipGraphAddMemcpyNode(&nCopy3D, graph, nullptr, 0, &cp));

  // A graph allocation, and its free.
  hipMemAllocNodeParams ap{};
  ap.poolProps.allocType = hipMemAllocationTypePinned;
  ap.poolProps.location.type = hipMemLocationTypeDevice;
  ap.poolProps.location.id = 0;
  ap.bytesize = BYTES;
  TRY(hipGraphAddMemAllocNode(&nAlloc, graph, nullptr, 0, &ap));
  printf("    alloc node gave dptr=%p bytes=%zu\n", ap.dptr, ap.bytesize);
  if (ap.dptr)
    TRY(hipGraphAddMemFreeNode(&nFree, graph, &nAlloc, 1, ap.dptr));

  // How many nodes the runtime says this graph holds.
  size_t numNodes = 0;
  TRY(hipGraphGetNodes(graph, nullptr, &numNodes));
  printf("    hipGraphGetNodes says %zu\n", numNodes);

  printf("\n-- instantiate, update, launch --\n");
  hipGraphExec_t exec = nullptr;
  TRY(hipGraphInstantiate(&exec, graph, nullptr, nullptr, 0));

  if (exec) {
    // Replace a memset extent in the exec.
    hipMemsetParams ms2 = ms;
    ms2.width = N / 2;
    TRY(hipGraphExecMemsetNodeSetParams(exec, nMemset, &ms2));
    // Replace a 1D copy's extents in the exec.
    TRY(hipGraphExecMemcpyNodeSetParams1D(exec, nCopy, dB, dA, BYTES / 2,
                                          hipMemcpyDeviceToDevice));
    // And update the whole exec from the same graph.
    hipGraphNode_t errNode = nullptr;
    hipGraphExecUpdateResult res = hipGraphExecUpdateSuccess;
    TRY(hipGraphExecUpdate(exec, graph, &errNode, &res));
    printf("    update result = %d\n", (int)res);

    TRY(hipGraphLaunch(exec, 0));
    TRY(hipStreamSynchronize(0));
  }

  printf("\n-- stream capture --\n");
  hipStream_t stream = nullptr;
  hipGraph_t captured = nullptr;
  TRY(hipStreamCreate(&stream));
  TRY(hipStreamBeginCapture(stream, hipStreamCaptureModeGlobal));
  hipLaunchKernelGGL(fill_kernel, dim3(1), dim3(256), 0, stream, dA, n);
  TRY(hipMemcpyAsync(dB, dA, BYTES, hipMemcpyDeviceToDevice, stream));
  TRY(hipStreamEndCapture(stream, &captured));
  if (captured) {
    size_t capNodes = 0;
    TRY(hipGraphGetNodes(captured, nullptr, &capNodes));
    printf("    captured graph holds %zu node(s)\n", capNodes);
    hipGraphExec_t capExec = nullptr;
    TRY(hipGraphInstantiate(&capExec, captured, nullptr, nullptr, 0));
    if (capExec) {
      TRY(hipGraphLaunch(capExec, stream));
      TRY(hipStreamSynchronize(stream));
      TRY(hipGraphExecDestroy(capExec));
    }
    TRY(hipGraphDestroy(captured));
  }

  printf("\n-- an ordinary launch, for comparison --\n");
  hipLaunchKernelGGL(fill_kernel, dim3(1), dim3(256), 0, 0, dA, n);
  TRY(hipStreamSynchronize(0));

  printf("\nall calls made\n");
  return 0;
}
