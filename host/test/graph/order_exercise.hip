// Build two graphs that differ only in one edge, and let the capture
// record both.
//
// This is the shape of CUTLASS issue 2760: SM90 array and grouped GEMMs
// never called `wait_on_dependent_grids()`, so under programmatic
// dependent launch they could read their inputs before the previous
// kernel's writes were visible. Rare wrong results.
//
// ROCm has no programmatic dependent launch. Ordering between launches
// comes from stream order, from events, or -- in a graph -- from an edge.
// A node that reads a buffer another node writes, with no path between
// them, is the same defect in the form this hardware has.
#include <hip/hip_runtime.h>
#include <cstdio>

#define OK(x)                                                              \
  do {                                                                     \
    hipError_t e_ = (x);                                                   \
    if (e_ != hipSuccess) {                                                \
      printf("FAIL %s: %s\n", #x, hipGetErrorString(e_));                  \
      return 1;                                                            \
    }                                                                      \
  } while (0)

static int buildGraph(bool withEdge, const char *label) {
  void *a = nullptr, *b = nullptr;
  OK(hipMalloc(&a, 1024));
  OK(hipMalloc(&b, 1024));

  hipGraph_t g = nullptr;
  OK(hipGraphCreate(&g, 0));

  // Node 1 writes a.
  hipGraphNode_t writer = nullptr;
  hipMemsetParams ms = {};
  ms.dst = a;
  ms.elementSize = 1;
  ms.height = 1;
  ms.pitch = 0;
  ms.value = 7;
  ms.width = 1024;
  OK(hipGraphAddMemsetNode(&writer, g, nullptr, 0, &ms));

  // Node 2 reads a and writes b.
  hipGraphNode_t reader = nullptr;
  const hipGraphNode_t deps[1] = {writer};
  OK(hipGraphAddMemcpyNode1D(&reader, g, withEdge ? deps : nullptr,
                             withEdge ? 1 : 0, b, a, 1024,
                             hipMemcpyDeviceToDevice));

  size_t nodes = 0, edges = 0;
  OK(hipGraphGetNodes(g, nullptr, &nodes));
  hipError_t ge = hipGraphGetEdges(g, nullptr, nullptr, &edges);
  printf("%s: nodes=%zu edges=%zu (getEdges %s)\n", label, nodes, edges,
         ge == hipSuccess ? "ok" : hipGetErrorString(ge));

  hipGraphExec_t exec = nullptr;
  OK(hipGraphInstantiate(&exec, g, nullptr, nullptr, 0));
  OK(hipGraphLaunch(exec, 0));
  OK(hipStreamSynchronize(0));

  OK(hipGraphExecDestroy(exec));
  OK(hipGraphDestroy(g));
  OK(hipFree(a));
  OK(hipFree(b));
  return 0;
}

int main() {
  // The ordered graph: the reader declares the writer as a dependency.
  if (buildGraph(true, "ordered")) return 1;
  // The same graph with that one edge left out.
  if (buildGraph(false, "unordered")) return 1;

  // An edge added after the fact, which the add-node hooks never see.
  void *a = nullptr, *b = nullptr;
  OK(hipMalloc(&a, 1024));
  OK(hipMalloc(&b, 1024));
  hipGraph_t g = nullptr;
  OK(hipGraphCreate(&g, 0));
  hipGraphNode_t w = nullptr, r = nullptr;
  hipMemsetParams ms = {};
  ms.dst = a; ms.elementSize = 1; ms.height = 1; ms.pitch = 0;
  ms.value = 3; ms.width = 1024;
  OK(hipGraphAddMemsetNode(&w, g, nullptr, 0, &ms));
  OK(hipGraphAddMemcpyNode1D(&r, g, nullptr, 0, b, a, 1024,
                             hipMemcpyDeviceToDevice));
  OK(hipGraphAddDependencies(g, &w, &r, 1));
  size_t edges = 0;
  OK(hipGraphGetEdges(g, nullptr, nullptr, &edges));
  printf("addedLater: edges=%zu\n", edges);
  hipGraphExec_t exec = nullptr;
  OK(hipGraphInstantiate(&exec, g, nullptr, nullptr, 0));
  OK(hipGraphExecDestroy(exec));
  OK(hipGraphDestroy(g));
  OK(hipFree(a));
  OK(hipFree(b));

  printf("done\n");
  return 0;
}
