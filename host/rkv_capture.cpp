// rkv_capture -- record real HIP launches, so a case file can be captured
// instead of written by hand.
//
//     make -C host
//     export RKV_SIG=$(python3 rkv.py signature --ir k.ll)
//     RKV_TRACE=trace.jsonl LD_PRELOAD=$PWD/host/librkv_capture.so ./my_app
//     python3 rkv.py capture --trace trace.jsonl --ir k.ll --out case.json
//
// It interposes one entry point, `hipLaunchKernel`, and records the grid,
// the block and the argument values of every launch.
//
// It does NOT interpose hipMalloc. A buffer's base and size come from the
// runtime itself, through `hipPointerGetAttribute`, which answers for any
// device pointer and handles an interior pointer correctly. That keeps this
// library to one hook, keeps it stateless, and keeps it out of the way of
// any other library that interposes allocation. On a cluster that limits
// GPU memory by interposing hipMalloc, a second hook on the same symbol
// recurses without end, so there is none here.
//
// `hipLaunchKernel` is handed `void **args` with no count and no types, so
// the library has to be told the shape of the argument list. RKV_SIG gives
// it: one term per argument, `p` for a pointer and `iN` for an integer of N
// bytes, separated by commas. `rkv.py signature` prints the right value
// straight from the kernel's own IR, so the shape is exact and not guessed.
//
// Without RKV_SIG the library still records the grid, the block and the
// shared-memory size, and says that it read no arguments. It never guesses
// a width.
//
// One RKV_SIG describes one kernel. An application that launches several
// different kernels would have the wrong shape applied to the others, and
// reading an argument list by the wrong shape reads past its end. Set
// RKV_ONLY to the index of the launch to record, and every other launch is
// passed through untouched.
//
// It writes one JSON object per line, and it does not change what the
// application does. Set RKV_DEBUG to follow it step by step.
//
// Derived from the design of facebookresearch/lean_kernel_verify (MIT).

#include <dlfcn.h>
#include <unistd.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include <hip/hip_runtime_api.h>

namespace {

// A progress marker, for when a capture goes wrong. It uses write(2) and no
// buffering, so the last marker before a crash is always on screen. Set
// RKV_DEBUG to turn it on.
void mark(const char *s) {
  if (!getenv("RKV_DEBUG")) return;
  char buf[160] = "[rkv] ";
  size_t n = 6;
  for (const char *p = s; *p && n < sizeof(buf) - 2; ++p) buf[n++] = *p;
  buf[n++] = '\n';
  ssize_t ignored = write(2, buf, n);
  (void)ignored;
}

__attribute__((constructor)) void announce() {
  mark("library loaded");
}

// Everything with a constructor lives inside a function. A hook can run
// before this library's namespace-scope objects would be built, and after
// they would be destroyed. A function-local static is built on first use.
std::mutex &lock() {
  static std::mutex m;
  return m;
}

// Defined further down, with the rest of the symbol lookup.
void *resolveReal(const char *name);

// Record only this launch, when RKV_ONLY says so. One RKV_SIG describes one
// kernel, so an application with several kernels must be captured one launch
// at a time, or the wrong shape is read.
long onlyLaunch() {
  static long n = -1;
  static bool read = false;
  if (!read) {
    read = true;
    const char *v = getenv("RKV_ONLY");
    if (v && *v) n = strtol(v, nullptr, 10);
  }
  return n;
}

// Set once the process is tearing down, so nothing is recorded after the
// library's own objects have gone.
std::atomic<bool> g_closed{false};
std::atomic<unsigned long> g_launch{0};
std::atomic<bool> g_inside{false};

FILE *out() {
  static FILE *f = nullptr;
  if (f) return f;
  const char *path = getenv("RKV_TRACE");
  f = path && *path ? fopen(path, "w") : stderr;
  if (!f) f = stderr;
  return f;
}

void emitJsonString(FILE *f, const char *s) {
  fputc('"', f);
  for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
    if (*p == '"' || *p == '\\') fprintf(f, "\\%c", *p);
    else if (*p < 0x20) fprintf(f, "\\u%04x", *p);
    else fputc(*p, f);
  }
  fputc('"', f);
}

// ------------------------------------------------------- the argument list

struct ArgShape {
  bool isPtr;
  size_t width;
};

// Parse RKV_SIG, for example "p,p,p,i4,i4,i4". Returns false when it is
// absent or malformed, and then no argument is read at all.
bool shapeOfSig(std::vector<ArgShape> *out, std::string *why) {
  const char *sig = getenv("RKV_SIG");
  if (!sig || !*sig) {
    *why = "RKV_SIG is not set, so no argument was read; "
           "run `rkv.py signature` and set it";
    return false;
  }
  std::string s(sig), cur;
  std::vector<std::string> parts;
  for (char c : s) {
    if (c == ',') { parts.push_back(cur); cur.clear(); }
    else if (c != ' ') cur += c;
  }
  parts.push_back(cur);
  for (const std::string &t : parts) {
    if (t == "p") {
      out->push_back({true, sizeof(void *)});
    } else if (t.size() >= 2 && t[0] == 'i') {
      long w = strtol(t.c_str() + 1, nullptr, 10);
      if (w != 1 && w != 2 && w != 4 && w != 8) {
        *why = "RKV_SIG holds an integer width that is not 1, 2, 4 or 8: " + t;
        out->clear();
        return false;
      }
      out->push_back({false, (size_t)w});
    } else {
      *why = "RKV_SIG holds a term that is neither `p` nor `iN`: " + t;
      out->clear();
      return false;
    }
  }
  return true;
}

// The allocation a device pointer lies in, straight from the runtime.
// Returns false when the runtime will not say, and then the argument is
// recorded as refused rather than guessed at.
bool extentOf(uint64_t ptr, uint64_t *base, uint64_t *bytes) {
  typedef hipError_t (*AttrFn)(void *, hipPointer_attribute, hipDeviceptr_t);
  static AttrFn fn = (AttrFn)resolveReal("hipPointerGetAttribute");
  if (!fn) return false;
  hipDeviceptr_t p = (hipDeviceptr_t)(uintptr_t)ptr;
  if (fn(base, HIP_POINTER_ATTRIBUTE_RANGE_START_ADDR, p) != hipSuccess)
    return false;
  if (fn(bytes, HIP_POINTER_ATTRIBUTE_RANGE_SIZE, p) != hipSuccess)
    return false;
  return *bytes != 0;
}

// The launch stub's symbol, when the binary exports one. An executable
// usually does not, so this is a bonus and never a requirement.
const char *stubSymbol(const void *func) {
  // A module function is an opaque runtime handle, not a symbol in this
  // process, so there is nothing to look up and `dladdr` must not be asked.
  if (!func) return nullptr;
  Dl_info info;
  if (dladdr(const_cast<void *>(func), &info) && info.dli_sname)
    return info.dli_sname;
  return nullptr;
}

// --------------------------------------------------------- the real calls

// hipModuleLaunchKernel takes its grid in BLOCKS, the same unit as
// hipLaunchKernel's first dim3. The doc comment in hip_runtime_api.h calls
// gridDimX "X grid dimension specified as multiple of blockDimX", which
// reads either way, so it is worth saying where the unit comes from:
//   * HIP's own NVIDIA back end, in nvidia_detail/nvidia_hip_runtime_api.h,
//     passes gridDimX straight to cuLaunchKernel, whose grid is in blocks;
//   * two launch-parameter structs in the same HIP header document their
//     gridDimX as "Width(X) of grid in blocks";
//   * the note under the function computes total work items as
//     gridDim.x * blockDim.x, which only holds if gridDim counts blocks.
// So no conversion is applied here.
typedef hipError_t (*ModLaunchFn)(hipFunction_t, unsigned, unsigned, unsigned,
                                  unsigned, unsigned, unsigned, unsigned,
                                  hipStream_t, void **, void **);

// hipExtModuleLaunchKernel takes its grid in WORK ITEMS, not blocks. It is
// the one entry point here that does, and the HIP header says so outright:
// "globalWorkSizeX  X grid dimension specified in work-items", against
// hipModuleLaunchKernel's "X grid dimension specified as multiple of
// blockDimX". That contrast is also why the other one was read as blocks.
// So this one is divided by the block size, and refused when the division
// is not exact rather than rounded in a direction HIP may not share.
typedef hipError_t (*ExtModLaunchFn)(hipFunction_t, uint32_t, uint32_t,
                                     uint32_t, uint32_t, uint32_t, uint32_t,
                                     size_t, hipStream_t, void **, void **,
                                     hipEvent_t, hipEvent_t, uint32_t);

// A graph carries no kernel information at launch: hipGraphLaunch takes
// only an executable graph and a stream. The grid, the block and the
// arguments are fixed when a node is added, and may be replaced later, so
// those are the calls worth watching. Each is recorded as its own launch,
// because each is a set of parameters that may run.
//
// The handles tie a run back to those parameters. A node records the graph
// it was added to, hipGraphInstantiate records which graph an executable
// graph came from, and hipGraphLaunch records which executable graph ran.
// Joining the three says what a particular run executed, rather than only
// what some node was built with. The handles are pointers in this process
// and mean nothing outside it, which is why they are written as opaque
// numbers and never dereferenced.
//
// Kernels launched inside hipStreamBeginCapture need nothing here: HIP
// turns ordinary hipLaunchKernel calls into nodes, and that hook sees them.
// The library reads this struct through a pointer the application owns, so
// its layout has to agree with the HIP that built the application. These
// offsets were measured against ROCm 7.14 and hold for the test stub too.
// If HIP ever reorders the fields, this fails the build rather than reading
// every field from the wrong place.
static_assert(sizeof(hipKernelNodeParams) == 64, "node params size");
static_assert(offsetof(hipKernelNodeParams, blockDim) == 0, "blockDim");
static_assert(offsetof(hipKernelNodeParams, extra) == 16, "extra");
static_assert(offsetof(hipKernelNodeParams, func) == 24, "func");
static_assert(offsetof(hipKernelNodeParams, gridDim) == 32, "gridDim");
static_assert(offsetof(hipKernelNodeParams, kernelParams) == 48,
              "kernelParams");
static_assert(offsetof(hipKernelNodeParams, sharedMemBytes) == 56,
              "sharedMemBytes");

typedef hipError_t (*InstantiateFn)(hipGraphExec_t *, hipGraph_t,
                                    hipGraphNode_t *, char *, size_t);
typedef hipError_t (*InstantiateFlagsFn)(hipGraphExec_t *, hipGraph_t,
                                        unsigned long long);
typedef hipError_t (*GraphLaunchFn)(hipGraphExec_t, hipStream_t);
typedef hipError_t (*AddKernelNodeFn)(hipGraphNode_t *, hipGraph_t,
                                      const hipGraphNode_t *, size_t,
                                      const hipKernelNodeParams *);
typedef hipError_t (*SetNodeParamsFn)(hipGraphNode_t,
                                      const hipKernelNodeParams *);
typedef hipError_t (*SetExecNodeParamsFn)(hipGraphExec_t, hipGraphNode_t,
                                          const hipKernelNodeParams *);

typedef hipError_t (*LaunchFn)(const void *, dim3, dim3, void **, size_t,
                               hipStream_t);

// The real HIP runtime, opened by name, as one place to look for a symbol.
void *hipHandle() {
  static void *h = nullptr;
  if (h) return h;
  const char *names[] = {"libamdhip64.so.7", "libamdhip64.so.6",
                         "libamdhip64.so.5", "libamdhip64.so"};
  for (const char *n : names) {
    h = dlopen(n, RTLD_LAZY | RTLD_LOCAL | RTLD_NOLOAD);
    if (h) return h;                       // already in the process
  }
  for (const char *n : names) {
    h = dlopen(n, RTLD_LAZY | RTLD_LOCAL);
    if (h) return h;
  }
  return nullptr;
}

// HIP tags its exported symbols with a version. An application built
// against HIP imports `hipLaunchKernel@hip_4.2`, while this library exports
// a plain one, so each tag a release has used has to be tried.
const char *const kHipVersions[] = {"hip_4.2", "hip_4.3", "hip_5.0",
                                    "hip_6.0", "hip_7.0"};

// Which object a function address belongs to. This is how the library
// tells its own symbol from the real runtime's.
const char *ownerOf(const void *p) {
  Dl_info info;
  if (p && dladdr(const_cast<void *>(p), &info) && info.dli_fname)
    return info.dli_fname;
  return "<unknown>";
}

void markPtr(const char *what, const void *p) {
  if (!getenv("RKV_DEBUG")) return;
  fprintf(stderr, "[rkv] %s = %p in %s\n", what, p, ownerOf(p));
  fflush(stderr);
}

// Find the real function, and prove it is not this library's own.
//
// `dlsym(RTLD_DEFAULT, name)` returns the first definition in the global
// scope, which is this library, because it was preloaded. Any candidate
// equal to that one would call straight back into here, so it is rejected.
void *resolveReal(const char *name) {
  // This library's own file, so a candidate inside it can be rejected.
  Dl_info self;
  const char *selfFile = "";
  if (dladdr((void *)&resolveReal, &self) && self.dli_fname)
    selfFile = self.dli_fname;

  auto usable = [&](void *c, const char *how) -> bool {
    if (!c) return false;
    const char *owner = ownerOf(c);
    markPtr(how, c);
    return strcmp(owner, selfFile) != 0;
  };

  for (const char *v : kHipVersions) {
    void *c = dlvsym(RTLD_NEXT, name, v);
    if (usable(c, "by version tag")) return c;
  }
  void *h = hipHandle();
  if (h) {
    void *c = dlsym(h, name);
    if (usable(c, "by library handle")) return c;
  }
  void *c = dlsym(RTLD_NEXT, name);
  if (usable(c, "by RTLD_NEXT")) return c;

  fprintf(stderr,
          "[rkv] cannot reach the real %s; every lookup landed back in "
          "%s. Capture is off.\n", name, selfFile);
  fflush(stderr);
  return nullptr;
}

template <typename T>
T real(const char *name) {
  return (T)resolveReal(name);
}

// A graph handle, written as an opaque number. It is a pointer in this
// process and means nothing outside it, so it is never dereferenced: it
// exists only to join a run to the node parameters it will use.
void recordHandle(FILE *f, const char *key, const void *h) {
  if (!h) return;
  fprintf(f, ",\"%s\":%llu", key, (unsigned long long)(uintptr_t)h);
}

typedef hipError_t (*StreamIsCapturingFn)(hipStream_t,
                                          hipStreamCaptureStatus *);

// Is this stream capturing into a graph right now? Asked of the runtime,
// never tracked here: capture begins on one stream and spreads to another
// through an event, so our own bookkeeping would be a guess at something
// the runtime already knows.
//
// Returns false when the runtime will not say, which is the strict answer:
// a launch that is not tied to a graph counts towards no graph's node
// census, so the graph is refused rather than credited.
bool streamCapturing(const void *stream) {
  static StreamIsCapturingFn fn =
      real<StreamIsCapturingFn>("hipStreamIsCapturing");
  if (!fn) return false;
  hipStreamCaptureStatus status = hipStreamCaptureStatusNone;
  if (fn((hipStream_t)stream, &status) != hipSuccess) return false;
  // Only an active capture becomes a graph. An invalidated one produces
  // none, so a launch made during it belongs to no graph and must not be
  // credited to one.
  return status == hipStreamCaptureStatusActive;
}

void recordLaunch(const void *func, dim3 grid, dim3 block, void **args,
                  size_t shared, unsigned long seq, const char *entry,
                  const void *graph = nullptr, const void *node = nullptr,
                  const void *exec = nullptr,
                  const void *stream = nullptr, bool haveStream = false) {
  mark("launch: entered");
  std::vector<ArgShape> shape;
  std::string why;
  const bool haveShape = shapeOfSig(&shape, &why);
  mark(haveShape ? "launch: signature read" : "launch: no signature");
  const char *sym = stubSymbol(func);
  mark("launch: stub symbol looked up");

  FILE *f = out();
  mark("launch: trace file open");
  std::lock_guard<std::mutex> g(lock());

  fprintf(f, "{\"record\":\"launch\",\"n\":%lu", seq);
  fprintf(f, ",\"entry\":");
  emitJsonString(f, entry);
  fprintf(f, ",\"stub\":%llu", (unsigned long long)(uintptr_t)func);
  fprintf(f, ",\"symbol\":");
  if (sym) emitJsonString(f, sym); else fprintf(f, "null");
  fprintf(f, ",\"grid\":[%u,%u,%u],\"block\":[%u,%u,%u],\"shared\":%zu",
          grid.x, grid.y, grid.z, block.x, block.y, block.z, shared);
  // Only for a graph node, and only the handles the entry point knows.
  recordHandle(f, "graph", graph);
  recordHandle(f, "node", node);
  recordHandle(f, "exec", exec);
  // The stream a launch was issued on. P0-16 needs it to know what orders
  // the launch, and it was recorded only for a capturing stream before,
  // which left every ordinary launch with nothing to order it by.
  if (haveStream)
    fprintf(f, ",\"stream\":%llu", (unsigned long long)(uintptr_t)stream);
  // A launch on a capturing stream becomes a node of the graph that stream
  // is building. Which graph is not known until hipStreamEndCapture, so
  // the stream is recorded again under its own key and the two are joined
  // afterwards.
  if (haveStream && streamCapturing(stream))
    fprintf(f, ",\"capturing\":%llu",
            (unsigned long long)(uintptr_t)stream);

  if (!haveShape) {
    fprintf(f, ",\"refused\":");
    emitJsonString(f, why.c_str());
    fprintf(f, "}\n");
    fflush(f);
    return;
  }

  fprintf(f, ",\"args\":[");
  for (size_t i = 0; i < shape.size(); ++i) {
    if (i) fputc(',', f);
    if (args == nullptr || args[i] == nullptr) {
      fprintf(f, "{\"refused\":\"the launch passed no value here\"}");
      continue;
    }
    uint64_t raw = 0;
    memcpy(&raw, args[i], shape[i].width);   // exactly this argument's width
    if (shape[i].isPtr) {
      uint64_t base = 0, total = 0;
      fprintf(f, "{\"ptr\":%llu", (unsigned long long)raw);
      if (extentOf(raw, &base, &total) && raw >= base &&
          raw - base <= total) {
        // The room left from the pointer on, which is what a bounds spec
        // needs. A kernel handed `buf + offset` must not be credited with
        // the whole allocation.
        fprintf(f, ",\"bytes\":%llu,\"alloc_offset\":%llu}",
                (unsigned long long)(total - (raw - base)),
                (unsigned long long)(raw - base));
      } else {
        fprintf(f, ",\"refused\":\"the runtime would not give this "
                   "pointer's extent\"}");
      }
    } else {
      fprintf(f, "{\"value\":%llu,\"width\":%zu}", (unsigned long long)raw,
              shape[i].width);
    }
  }
  fprintf(f, "]}\n");
  fflush(f);
}

struct Closer {
  ~Closer() { g_closed.store(true); }
};
Closer g_closer;

void recordRefusal(unsigned long seq, const char *entry,
                   const char *why) {
  FILE *f = out();
  std::lock_guard<std::mutex> g(lock());
  fprintf(f, "{\"record\":\"launch\",\"n\":%lu,\"entry\":", seq);
  emitJsonString(f, entry);
  fprintf(f, ",\"refused\":");
  emitJsonString(f, why);
  fprintf(f, "}\n");
  fflush(f);
}

// Record one memory-copy node. A graph node need not be a kernel, and a
// copy that runs off the end of a buffer is as wrong as a store that does,
// while being invisible to every spec that reads a kernel's instructions:
// there are no instructions to read.
//
// Both pointers are resolved through the runtime, so an interior pointer
// arrives as a base and an offset rather than a bare address. A pointer the
// runtime will not answer for is recorded as refused, never guessed at: a
// host pointer in a host-to-device copy is the ordinary case, and its
// extent is not the runtime's to give.
void recordCopyOn(const char *entry, const void *graph, const void *exec,
                  const void *node, const void *dst, const void *src,
                  size_t bytes, unsigned kind) {
  uint64_t dbase = 0, dsize = 0, sbase = 0, ssize = 0;
  const bool dok = dst && extentOf((uint64_t)(uintptr_t)dst, &dbase, &dsize);
  const bool sok = src && extentOf((uint64_t)(uintptr_t)src, &sbase, &ssize);
  FILE *f = out();
  std::lock_guard<std::mutex> g(lock());
  fprintf(f, "{\"record\":\"copy\",\"entry\":");
  emitJsonString(f, entry);
  fprintf(f, ",\"bytes\":%zu,\"kind\":%u", bytes, kind);
  if (graph) fprintf(f, ",\"graph\":%llu",
                     (unsigned long long)(uintptr_t)graph);
  if (exec) fprintf(f, ",\"exec\":%llu",
                    (unsigned long long)(uintptr_t)exec);
  if (node) fprintf(f, ",\"node\":%llu",
                    (unsigned long long)(uintptr_t)node);
  if (dok)
    fprintf(f, ",\"dst\":{\"base\":%llu,\"size\":%llu,\"off\":%llu}",
            (unsigned long long)dbase, (unsigned long long)dsize,
            (unsigned long long)((uint64_t)(uintptr_t)dst - dbase));
  else
    // The pointer is given even when its extent is not. A graph allocation
    // node states the size of the pointer it will produce, and that is
    // where such an extent comes from; without the pointer the two could
    // not be joined.
    fprintf(f, ",\"dst\":{\"refused\":\"the runtime would not give this "
               "pointer's extent\",\"ptr\":%llu}",
            (unsigned long long)(uintptr_t)dst);
  if (sok)
    fprintf(f, ",\"src\":{\"base\":%llu,\"size\":%llu,\"off\":%llu}",
            (unsigned long long)sbase, (unsigned long long)ssize,
            (unsigned long long)((uint64_t)(uintptr_t)src - sbase));
  else
    fprintf(f, ",\"src\":{\"refused\":\"the runtime would not give this "
               "pointer's extent\",\"ptr\":%llu}",
            (unsigned long long)(uintptr_t)src);
  fprintf(f, "}\n");
  fflush(f);
}

// A copy node of a graph. Every existing caller means this one.
void recordCopy(const char *entry, const void *graph, const void *node,
                const void *dst, const void *src, size_t bytes,
                unsigned kind) {
  recordCopyOn(entry, graph, nullptr, node, dst, src, bytes, kind);
}

// Record one set of kernel-node parameters as a launch.
// A record that names handles and nothing else. Instantiating a graph and
// running one launch no kernels by themselves; they say which parameters a
// run will use, and that is what makes a per-run answer possible.
// A node kind that has no verdict, recorded so that it is at least seen.
// A graph node this library does not interpose is worse than one it
// refuses: a refusal is visible and a gap is not.
void recordOpaque(const char *entry, const char *kind, const void *graph,
                  const void *node, const void *fn) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"opaque\",\"entry\":");
    emitJsonString(f, entry);
    fprintf(f, ",\"kind\":");
    emitJsonString(f, kind);
    recordHandle(f, "graph", graph);
    recordHandle(f, "node", node);
    if (fn) recordHandle(f, "fn", fn);
    fprintf(f, "}\n");
    fflush(f);
  }
  g_inside.store(false);
}

// An executable graph whose parameters were replaced wholesale from
// another graph. Every verdict about that exec was about the graph it was
// instantiated from, and after this it runs a different graph's parameters.
// A verdict nobody retracted is worse than no verdict.
void recordUpdate(const char *entry, const void *exec, const void *graph,
                  unsigned result, bool took) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"update\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "exec", exec);
    recordHandle(f, "graph", graph);
    fprintf(f, ",\"result\":%u,\"took\":%s}\n", result,
            took ? "true" : "false");
    fflush(f);
  }
  g_inside.store(false);
}

// A buffer a graph allocates for itself, and how big it will be.
//
// This is an extent the runtime cannot be asked for. `hipPointerGetAttribute`
// answers for memory that exists; a graph allocation does not exist until
// the graph runs. So before this, every copy node using such a pointer was
// refused for want of an extent, and a graph that allocates and copies
// within itself could not be decided at all.
//
// The node states the size, so the extent comes from the node.
void recordAlloc(const char *entry, const void *graph, const void *node,
                 const void *ptr, size_t bytes) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"alloc\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "graph", graph);
    recordHandle(f, "node", node);
    if (ptr)
      fprintf(f, ",\"ptr\":%llu,\"bytes\":%zu",
              (unsigned long long)(uintptr_t)ptr, bytes);
    else
      fprintf(f, ",\"refused\":\"the call gave no device pointer\"");
    fprintf(f, "}\n");
    fflush(f);
  }
  g_inside.store(false);
}

// A stream capture, and the graph it produced. Every launch recorded with
// `capturing` set to this stream is a node of this graph; which graph was
// not knowable until now, so the two are joined here rather than guessed
// at earlier.
void recordCaptured(const char *entry, const void *stream,
                    const void *graph) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"capture\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "stream", stream);
    recordHandle(f, "graph", graph);
    fprintf(f, "}\n");
    fflush(f);
  }
  g_inside.store(false);
}

// How many nodes the runtime says a graph holds. Compared against how many
// this library recorded, it says whether the trace is complete. Without it
// a graph of five nodes with two recorded looks exactly like a graph of
// two.
void recordCensus(const char *entry, const void *graph, size_t nodes,
                  bool known) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"census\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "graph", graph);
    if (known)
      fprintf(f, ",\"nodes\":%zu", nodes);
    else
      fprintf(f, ",\"refused\":\"the runtime would not count the "
                 "graph's nodes\"");
    fprintf(f, "}\n");
    fflush(f);
  }
  g_inside.store(false);
}

// The dependencies declared for one node when it was added.
//
// A graph's edges are what order one launch against another, and ordering
// is the whole of spec P0-14. Without them a reader of a buffer and the
// writer of that buffer cannot be told apart from two nodes that run at
// once.
// Called from inside an interposer's re-entry guard, so it takes the
// output lock and not that guard, as `recordCopyOn` does.
void recordDeps(const char *entry, const void *graph, const void *node,
                const void *const *deps, size_t n) {
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"edge\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "graph", graph);
    recordHandle(f, "node", node);
    fprintf(f, ",\"deps\":[");
    // A null array with a nonzero count is the caller's bug, not this
    // library's; record the count as unread rather than reading it.
    if (deps) {
      for (size_t i = 0; i < n; ++i)
        fprintf(f, "%s%llu", i ? "," : "",
                (unsigned long long)(uintptr_t)deps[i]);
    }
    fprintf(f, "]");
    if (!deps && n)
      fprintf(f, ",\"refused\":\"the dependency array was null with a "
                 "nonzero count\"");
    fprintf(f, "}\n");
    fflush(f);
  }
}

// Take the re-entry guard and record one node's dependencies.
// Every graph-add interposer calls this, so the edge record is as complete
// as the node record is.
static void noteDeps(const char *entry, const void *graph, const void *node,
                     const hipGraphNode_t *deps, size_t n) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  recordDeps(entry, graph, node, (const void *const *)deps, n);
  g_inside.store(false);
}

// How many edges the runtime says the graph has.
//
// The node census exists because a node this library does not interpose is
// worse than one it refuses. The same holds for an edge, and more sharply:
// a missing node makes a verdict incomplete, while a missing edge makes a
// correct graph look unordered. Stream capture builds edges from stream
// order and never calls an add-node entry point with a dependency array,
// so the count the runtime reports is the only way to know whether this
// library saw them all.
void recordEdgeCensus(const char *entry, const void *graph, size_t edges,
                      bool known) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"edgecensus\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "graph", graph);
    if (known)
      fprintf(f, ",\"edges\":%zu", edges);
    else
      fprintf(f, ",\"refused\":\"the runtime would not count the "
                 "graph's edges\"");
    fprintf(f, "}\n");
    fflush(f);
  }
  g_inside.store(false);
}

// --- P0-16: stream and event ordering -------------------------------
//
// A graph is not the only thing that orders work. Two operations on one
// stream run in order, an event recorded in one stream and waited on in
// another orders them across streams, and the null stream synchronises
// with every blocking stream.
//
// These records carry the stream, the event and the footprint. They do
// not carry a kernel's footprint: a kernel node is marked unknown and
// P0-16 refuses it, exactly as P0-14 does.

// One operation on a stream, with what it touches when that is known.
void recordStreamOp(const char *entry, const char *kind,
                    const void *stream, const void *dst, const void *src,
                    size_t bytes, bool known) {
  uint64_t dbase = 0, dsize = 0, sbase = 0, ssize = 0;
  const bool dok = dst && extentOf((uint64_t)(uintptr_t)dst, &dbase, &dsize);
  const bool sok = src && extentOf((uint64_t)(uintptr_t)src, &sbase, &ssize);
  FILE *f = out();
  std::lock_guard<std::mutex> g(lock());
  fprintf(f, "{\"record\":\"streamop\",\"entry\":");
  emitJsonString(f, entry);
  fprintf(f, ",\"kind\":");
  emitJsonString(f, kind);
  fprintf(f, ",\"stream\":%llu", (unsigned long long)(uintptr_t)stream);
  fprintf(f, ",\"bytes\":%zu", bytes);
  fprintf(f, ",\"known\":%s", known ? "true" : "false");
  if (dok) fprintf(f, ",\"dst\":%llu,\"dstsize\":%llu",
                   (unsigned long long)dbase, (unsigned long long)dsize);
  if (sok) fprintf(f, ",\"src\":%llu,\"srcsize\":%llu",
                   (unsigned long long)sbase, (unsigned long long)ssize);
  fprintf(f, "}\n");
  fflush(f);
}

// An event recorded in a stream, or waited on from one.
void recordEventOp(const char *entry, const char *kind, const void *ev,
                   const void *stream) {
  FILE *f = out();
  std::lock_guard<std::mutex> g(lock());
  fprintf(f, "{\"record\":\"eventop\",\"entry\":");
  emitJsonString(f, entry);
  fprintf(f, ",\"kind\":");
  emitJsonString(f, kind);
  fprintf(f, ",\"event\":%llu", (unsigned long long)(uintptr_t)ev);
  fprintf(f, ",\"stream\":%llu", (unsigned long long)(uintptr_t)stream);
  fprintf(f, "}\n");
  fflush(f);
}

// A stream's creation flags. A stream the capture never saw created is
// read as blocking, because assuming it non-blocking would drop ordering
// the runtime may have.
void recordStreamFlags(const char *entry, const void *stream,
                       unsigned flags) {
  FILE *f = out();
  std::lock_guard<std::mutex> g(lock());
  fprintf(f, "{\"record\":\"streamflags\",\"entry\":");
  emitJsonString(f, entry);
  fprintf(f, ",\"stream\":%llu", (unsigned long long)(uintptr_t)stream);
  fprintf(f, ",\"flags\":%u}\n", flags);
  fflush(f);
}

void recordLink(const char *entry, const void *exec, const void *graph) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  FILE *f = out();
  {
    std::lock_guard<std::mutex> g(lock());
    fprintf(f, "{\"record\":\"graph\",\"entry\":");
    emitJsonString(f, entry);
    recordHandle(f, "exec", exec);
    recordHandle(f, "graph", graph);
    fprintf(f, "}\n");
    fflush(f);
  }
  g_inside.store(false);
}

void recordNode(const hipKernelNodeParams *p, const char *entry,
                const void *graph, const void *node, const void *exec) {
  bool expected = false;
  if (g_closed.load() ||
      !g_inside.compare_exchange_strong(expected, true))
    return;
  const unsigned long seq = g_launch.fetch_add(1);
  const long only = onlyLaunch();
  if (only < 0 || (unsigned long)only == seq) {
    if (!p) {
      recordRefusal(seq, entry, "the call passed no node parameters");
    } else if (!p->kernelParams) {
      recordRefusal(seq, entry,
                    p->extra ? "the node passed `extra` rather than "
                               "`kernelParams`; this library does not read "
                               "the packed argument buffer"
                             : "the node passed neither `kernelParams` "
                               "nor `extra`");
    } else {
      // gridDim is in blocks here, the same unit as hipLaunchKernel's
      // first dim3, and `func` is a stub symbol in this process.
      recordLaunch(p->func, p->gridDim, p->blockDim, p->kernelParams,
                   p->sharedMemBytes, seq, entry, graph, node, exec);
    }
  } else {
    mark("launch: skipped, RKV_ONLY names another one");
  }
  g_inside.store(false);
}

}  // namespace

extern "C" {

hipError_t hipLaunchKernel(const void *func, dim3 grid, dim3 block,
                           void **args, size_t shared, hipStream_t stream) {
  mark("hipLaunchKernel: entered");
  static LaunchFn fn = real<LaunchFn>("hipLaunchKernel");
  if (!fn) return hipErrorNotSupported;
  mark("hipLaunchKernel: real call resolved");
  // Another interposer may call hipLaunchKernel by name, which lands back
  // here. Record the outermost launch only, and never record while already
  // recording, so the trace cannot recurse.
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    const unsigned long seq = g_launch.fetch_add(1);
    const long only = onlyLaunch();
    if (only < 0 || (unsigned long)only == seq) {
      recordLaunch(func, grid, block, args, shared, seq,
                   "hipLaunchKernel", nullptr, nullptr, nullptr,
                   (const void *)stream, true);
    } else {
      mark("launch: skipped, RKV_ONLY names another one");
    }
    g_inside.store(false);
  }
  mark("hipLaunchKernel: handing on");
  return fn(func, grid, block, args, shared, stream);
}

hipError_t hipModuleLaunchKernel(hipFunction_t f, unsigned gridX,
                                 unsigned gridY,
                                 unsigned gridZ, unsigned blockX,
                                 unsigned blockY, unsigned blockZ,
                                 unsigned shared, hipStream_t stream,
                                 void **kernelParams, void **extra) {
  mark("hipModuleLaunchKernel: entered");
  static ModLaunchFn fn = real<ModLaunchFn>("hipModuleLaunchKernel");
  if (!fn) return hipErrorNotSupported;
  mark("hipModuleLaunchKernel: real call resolved");
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    const unsigned long seq = g_launch.fetch_add(1);
    const long only = onlyLaunch();
    if (only < 0 || (unsigned long)only == seq) {
      if (kernelParams) {
        // `kernelParams` has the same layout as hipLaunchKernel's `args`:
        // one pointer per argument, in order. The grid is in blocks in both.
        const dim3 grid{gridX, gridY, gridZ};
        const dim3 block{blockX, blockY, blockZ};
        recordLaunch(nullptr, grid, block, kernelParams, shared, seq,
                     "hipModuleLaunchKernel", nullptr, nullptr, nullptr,
                     (const void *)stream, true);
      } else {
        // The other form packs every argument into one buffer behind
        // HIP_LAUNCH_PARAM_BUFFER_POINTER. Reading it needs the ABI's
        // padding rules, which this library does not model, so it says so
        // rather than reading the wrong bytes.
        recordRefusal(seq, "hipModuleLaunchKernel",
                      extra ? "the launch passed `extra` rather than "
                              "`kernelParams`; this library does not read "
                              "the packed argument buffer"
                            : "the launch passed neither `kernelParams` "
                              "nor `extra`");
      }
    } else {
      mark("launch: skipped, RKV_ONLY names another one");
    }
    g_inside.store(false);
  }
  mark("hipModuleLaunchKernel: handing on");
  return fn(f, gridX, gridY, gridZ, blockX, blockY, blockZ, shared, stream,
            kernelParams, extra);
}

hipError_t hipExtModuleLaunchKernel(hipFunction_t f, uint32_t gwsX,
                                    uint32_t gwsY, uint32_t gwsZ,
                                    uint32_t lwsX, uint32_t lwsY,
                                    uint32_t lwsZ, size_t shared,
                                    hipStream_t stream, void **kernelParams,
                                    void **extra, hipEvent_t startEvent,
                                    hipEvent_t stopEvent, uint32_t flags) {
  mark("hipExtModuleLaunchKernel: entered");
  static ExtModLaunchFn fn =
      real<ExtModLaunchFn>("hipExtModuleLaunchKernel");
  if (!fn) return hipErrorNotSupported;
  mark("hipExtModuleLaunchKernel: real call resolved");
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    const unsigned long seq = g_launch.fetch_add(1);
    const long only = onlyLaunch();
    if (only < 0 || (unsigned long)only == seq) {
      if (!kernelParams) {
        recordRefusal(seq, "hipExtModuleLaunchKernel",
                      extra ? "the launch passed `extra` rather than "
                              "`kernelParams`; this library does not read "
                              "the packed argument buffer"
                            : "the launch passed neither `kernelParams` "
                              "nor `extra`");
      } else if (lwsX == 0 || lwsY == 0 || lwsZ == 0) {
        recordRefusal(seq, "hipExtModuleLaunchKernel",
                      "a block dimension is zero, so the grid cannot be "
                      "counted in blocks");
      } else if (gwsX % lwsX || gwsY % lwsY || gwsZ % lwsZ) {
        // A case file states a grid in blocks. Rounding here would put a
        // partial block into the launch the spec reasons about, so the
        // launch is reported as seen and not read.
        recordRefusal(seq, "hipExtModuleLaunchKernel",
                      "the global work size is not a whole number of "
                      "blocks, so it cannot be stated as a grid");
      } else {
        const dim3 grid{gwsX / lwsX, gwsY / lwsY, gwsZ / lwsZ};
        const dim3 block{lwsX, lwsY, lwsZ};
        recordLaunch(nullptr, grid, block, kernelParams, shared, seq,
                     "hipExtModuleLaunchKernel", nullptr, nullptr, nullptr,
                     (const void *)stream, true);
      }
    } else {
      mark("launch: skipped, RKV_ONLY names another one");
    }
    g_inside.store(false);
  }
  mark("hipExtModuleLaunchKernel: handing on");
  return fn(f, gwsX, gwsY, gwsZ, lwsX, lwsY, lwsZ, shared, stream,
            kernelParams, extra, startEvent, stopEvent, flags);
}

hipError_t hipGraphAddKernelNode(hipGraphNode_t *pGraphNode,
                                 hipGraph_t graph,
                                 const hipGraphNode_t *pDependencies,
                                 size_t numDependencies,
                                 const hipKernelNodeParams *pNodeParams) {
  mark("hipGraphAddKernelNode: entered");
  static AddKernelNodeFn fn =
      real<AddKernelNodeFn>("hipGraphAddKernelNode");
  if (!fn) return hipErrorNotSupported;
  // The node handle is an out-parameter, so it is not known until the real
  // call has run. Record after it, and pass the handle only when the call
  // succeeded and actually wrote one: a handle from a failed call would
  // join a run to parameters that were never installed.
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, pNodeParams);
  const void *node =
      (rc == hipSuccess && pGraphNode) ? (const void *)*pGraphNode : nullptr;
  recordNode(pNodeParams, "hipGraphAddKernelNode", graph, node, nullptr);
  noteDeps("hipGraphAddKernelNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

hipError_t hipGraphKernelNodeSetParams(
    hipGraphNode_t node, const hipKernelNodeParams *pNodeParams) {
  mark("hipGraphKernelNodeSetParams: entered");
  static SetNodeParamsFn fn =
      real<SetNodeParamsFn>("hipGraphKernelNodeSetParams");
  if (!fn) return hipErrorNotSupported;
  // The node's parameters are being replaced, so what was recorded when it
  // was added is no longer what will run.
  // Only the node is known here. Which graph holds it was recorded when it
  // was added.
  recordNode(pNodeParams, "hipGraphKernelNodeSetParams", nullptr, node,
             nullptr);
  return fn(node, pNodeParams);
}

typedef hipError_t (*AddMemcpyNode1DFn)(hipGraphNode_t *, hipGraph_t,
                                        const hipGraphNode_t *, size_t,
                                        void *, const void *, size_t,
                                        hipMemcpyKind);

hipError_t hipGraphAddMemcpyNode1D(hipGraphNode_t *pGraphNode,
                                   hipGraph_t graph,
                                   const hipGraphNode_t *pDependencies,
                                   size_t numDependencies, void *dst,
                                   const void *src, size_t count,
                                   hipMemcpyKind kind) {
  mark("hipGraphAddMemcpyNode1D: entered");
  static AddMemcpyNode1DFn fn =
      real<AddMemcpyNode1DFn>("hipGraphAddMemcpyNode1D");
  if (!fn) return hipErrorNotSupported;
  // As with a kernel node, the handle is an out-parameter, so record after
  // the real call and pass the handle only when it was written.
  const hipError_t rc = fn(pGraphNode, graph, pDependencies,
                           numDependencies, dst, src, count, kind);
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    const void *node =
        (rc == hipSuccess && pGraphNode) ? (const void *)*pGraphNode
                                         : nullptr;
    recordCopy("hipGraphAddMemcpyNode1D", graph, node, dst, src, count,
               (unsigned)kind);
    g_inside.store(false);
  }
  // `node` is scoped to the guard above, so the handle is read
  // again here under the same condition.
  noteDeps("hipGraphAddMemcpyNode1D", graph,
           (rc == hipSuccess && pGraphNode)
               ? (const void *)*pGraphNode
               : nullptr,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*AddHostNodeFn)(hipGraphNode_t *, hipGraph_t,
                                    const hipGraphNode_t *, size_t,
                                    const hipHostNodeParams *);

// A host callback node. It runs arbitrary host code, so no spec here can
// say what it reads or writes: there are no instructions to read, and the
// callback is a function pointer into the program. It is recorded so that
// a graph holding one is refused by name rather than passed over.
hipError_t hipGraphAddHostNode(hipGraphNode_t *pGraphNode, hipGraph_t graph,
                               const hipGraphNode_t *pDependencies,
                               size_t numDependencies,
                               const hipHostNodeParams *pNodeParams) {
  mark("hipGraphAddHostNode: entered");
  static AddHostNodeFn fn = real<AddHostNodeFn>("hipGraphAddHostNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, pNodeParams);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  recordOpaque("hipGraphAddHostNode", "host", graph, node,
               pNodeParams ? (const void *)pNodeParams->fn : nullptr);
  noteDeps("hipGraphAddHostNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*AddMemsetNodeFn)(hipGraphNode_t *, hipGraph_t,
                                      const hipGraphNode_t *, size_t,
                                      const hipMemsetParams *);

// A memset node. Unlike a host callback this has an extent, so it is
// recorded as a copy with one side: the destination it writes. P0-9 then
// decides it the same way.
hipError_t hipGraphAddMemsetNode(hipGraphNode_t *pGraphNode,
                                 hipGraph_t graph,
                                 const hipGraphNode_t *pDependencies,
                                 size_t numDependencies,
                                 const hipMemsetParams *pNodeParams) {
  mark("hipGraphAddMemsetNode: entered");
  static AddMemsetNodeFn fn = real<AddMemsetNodeFn>("hipGraphAddMemsetNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, pNodeParams);
  bool expected = false;
  if (!g_closed.load() && pNodeParams &&
      g_inside.compare_exchange_strong(expected, true)) {
    const void *node = (rc == hipSuccess && pGraphNode)
                           ? (const void *)*pGraphNode : nullptr;
    // A 2D memset writes `height` rows of `width` elements. The bytes it
    // touches run to the last row's end, which a pitch makes larger than
    // the product; the pitch is used when the runtime gave one, so the
    // extent is never understated.
    const size_t rows = pNodeParams->height ? pNodeParams->height : 1;
    const size_t row = (size_t)pNodeParams->elementSize * pNodeParams->width;
    const size_t stride = (rows > 1 && pNodeParams->pitch > row)
                              ? pNodeParams->pitch : row;
    const size_t bytes = (rows > 1) ? (stride * (rows - 1) + row) : row;
    recordCopy("hipGraphAddMemsetNode", graph, node, pNodeParams->dst,
               pNodeParams->dst, bytes, 0);
    g_inside.store(false);
  }
  // `node` is scoped to the guard above, so the handle is read
  // again here under the same condition.
  noteDeps("hipGraphAddMemsetNode", graph,
           (rc == hipSuccess && pGraphNode)
               ? (const void *)*pGraphNode
               : nullptr,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*AddEmptyNodeFn)(hipGraphNode_t *, hipGraph_t,
                                     const hipGraphNode_t *, size_t);

// An empty node carries a dependency and nothing else. It touches no
// memory, so it needs no verdict; it is recorded so the node census adds
// up.
hipError_t hipGraphAddEmptyNode(hipGraphNode_t *pGraphNode, hipGraph_t graph,
                                const hipGraphNode_t *pDependencies,
                                size_t numDependencies) {
  mark("hipGraphAddEmptyNode: entered");
  static AddEmptyNodeFn fn = real<AddEmptyNodeFn>("hipGraphAddEmptyNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  recordOpaque("hipGraphAddEmptyNode", "empty", graph, node, nullptr);
  noteDeps("hipGraphAddEmptyNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*GraphGetNodesFn)(hipGraph_t, hipGraphNode_t *,
                                      size_t *);

// Ask the runtime how many nodes a graph really holds. Compared against
// what was recorded, this is what turns "the trace saw two nodes" into
// "the graph has two nodes".
typedef hipError_t (*GraphGetEdgesFn)(hipGraph_t, hipGraphNode_t *,
                                      hipGraphNode_t *, size_t *);

// The runtime's own edge count, beside its node count.
//
// This is the check that keeps spec P0-14 honest. Stream capture builds a
// graph's edges from stream order without ever passing a dependency array,
// so a graph can be fully ordered and have no `deps` record at all. A
// verdict drawn from the records alone would call that graph unordered and
// fail a correct program. Comparing the records against this count turns
// that into a refusal.
static void edgeCensusOf(const char *entry, hipGraph_t graph) {
  static GraphGetEdgesFn fn = real<GraphGetEdgesFn>("hipGraphGetEdges");
  size_t n = 0;
  bool known = false;
  if (fn) {
    // Null arrays ask for the count alone, as with the node census.
    known = (fn(graph, nullptr, nullptr, &n) == hipSuccess);
  }
  recordEdgeCensus(entry, graph, n, known);
}

typedef hipError_t (*GraphAddDependenciesFn)(hipGraph_t,
                                             const hipGraphNode_t *,
                                             const hipGraphNode_t *, size_t);

// Edges added after the nodes were created. Without this hook an edge set
// this way is invisible, and a correctly ordered graph reads as unordered.
hipError_t hipGraphAddDependencies(hipGraph_t graph,
                                   const hipGraphNode_t *from,
                                   const hipGraphNode_t *to,
                                   size_t numDependencies) {
  mark("hipGraphAddDependencies: entered");
  static GraphAddDependenciesFn fn =
      real<GraphAddDependenciesFn>("hipGraphAddDependencies");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(graph, from, to, numDependencies);
  bool expected = false;
  if (rc == hipSuccess && !g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    // One record per edge, each naming the node that must wait and the
    // node it waits for, so the shape matches the `deps` records.
    if (from && to) {
      for (size_t i = 0; i < numDependencies; ++i) {
        const void *one = (const void *)to[i];
        const void *dep = (const void *)from[i];
        recordDeps("hipGraphAddDependencies", graph, one, &dep, 1);
      }
    }
    g_inside.store(false);
  }
  return rc;
}

typedef hipError_t (*GraphRemoveDependenciesFn)(hipGraph_t,
                                                const hipGraphNode_t *,
                                                const hipGraphNode_t *,
                                                size_t);

// Removing an edge makes every earlier record of it stale. There is no
// sound way to subtract one record from another here, so the removal is
// recorded as a refusal and P0-14 declines the graph.
hipError_t hipGraphRemoveDependencies(hipGraph_t graph,
                                      const hipGraphNode_t *from,
                                      const hipGraphNode_t *to,
                                      size_t numDependencies) {
  mark("hipGraphRemoveDependencies: entered");
  static GraphRemoveDependenciesFn fn =
      real<GraphRemoveDependenciesFn>("hipGraphRemoveDependencies");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(graph, from, to, numDependencies);
  // `recordOpaque` takes the re-entry guard itself, so none is taken here.
  recordOpaque("hipGraphRemoveDependencies", "edgeRemoved", graph, nullptr,
               nullptr);
  return rc;
}

static void censusOf(const char *entry, hipGraph_t graph) {
  static GraphGetNodesFn fn = real<GraphGetNodesFn>("hipGraphGetNodes");
  size_t n = 0;
  bool known = false;
  if (fn) {
    // Passing a null array asks for the count alone.
    known = (fn(graph, nullptr, &n) == hipSuccess);
  }
  recordCensus(entry, graph, n, known);
}

hipError_t hipGraphExecKernelNodeSetParams(
    hipGraphExec_t hGraphExec, hipGraphNode_t node,
    const hipKernelNodeParams *pNodeParams) {
  mark("hipGraphExecKernelNodeSetParams: entered");
  static SetExecNodeParamsFn fn =
      real<SetExecNodeParamsFn>("hipGraphExecKernelNodeSetParams");
  if (!fn) return hipErrorNotSupported;
  // This one replaces the parameters in an executable graph, so it names
  // the exec as well as the node. A run of that exec uses these.
  recordNode(pNodeParams, "hipGraphExecKernelNodeSetParams", nullptr, node,
             hGraphExec);
  return fn(hGraphExec, node, pNodeParams);
}

// Defined below, beside the instantiate hooks it also serves.
static void censusOf(const char *entry, hipGraph_t graph);
static void edgeCensusOf(const char *entry, hipGraph_t graph);

typedef hipError_t (*AddMemcpyNodeFn)(hipGraphNode_t *, hipGraph_t,
                                      const hipGraphNode_t *, size_t,
                                      const hipMemcpy3DParms *);

// A copy node stated in 3D. Only the flat case can be bounded exactly from
// these fields: when the extent is one row of one slice, the copy touches
// `width` bytes from each pointer and nothing else.
//
// Anything with more than one row or slice is recorded and refused. Its
// extent depends on the pitch, the xsize and the position in a way this
// library does not model, and a reading that understates it would be a
// wrong PASS. Recording it still earns its place: the node is then counted
// in the graph's census and named in the report, instead of leaving the
// whole graph refused for holding something nobody saw.
hipError_t hipGraphAddMemcpyNode(hipGraphNode_t *pGraphNode,
                                 hipGraph_t graph,
                                 const hipGraphNode_t *pDependencies,
                                 size_t numDependencies,
                                 const hipMemcpy3DParms *pCopyParams) {
  mark("hipGraphAddMemcpyNode: entered");
  static AddMemcpyNodeFn fn = real<AddMemcpyNodeFn>("hipGraphAddMemcpyNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, pCopyParams);
  bool expected = false;
  if (!g_closed.load() && pCopyParams &&
      g_inside.compare_exchange_strong(expected, true)) {
    const void *node = (rc == hipSuccess && pGraphNode)
                           ? (const void *)*pGraphNode : nullptr;
    const hipExtent e = pCopyParams->extent;
    const bool flat = (e.height <= 1) && (e.depth <= 1) &&
                      pCopyParams->srcPos.x == 0 &&
                      pCopyParams->srcPos.y == 0 &&
                      pCopyParams->srcPos.z == 0 &&
                      pCopyParams->dstPos.x == 0 &&
                      pCopyParams->dstPos.y == 0 &&
                      pCopyParams->dstPos.z == 0 &&
                      !pCopyParams->srcArray && !pCopyParams->dstArray;
    if (flat)
      recordCopy("hipGraphAddMemcpyNode", graph, node,
                 pCopyParams->dstPtr.ptr, pCopyParams->srcPtr.ptr, e.width,
                 (unsigned)pCopyParams->kind);
    else
      recordOpaque("hipGraphAddMemcpyNode", "memcpy3d", graph, node,
                   nullptr);
    g_inside.store(false);
  }
  // `node` is scoped to the guard above, so the handle is read
  // again here under the same condition.
  noteDeps("hipGraphAddMemcpyNode", graph,
           (rc == hipSuccess && pGraphNode)
               ? (const void *)*pGraphNode
               : nullptr,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*AddEventNodeFn)(hipGraphNode_t *, hipGraph_t,
                                     const hipGraphNode_t *, size_t,
                                     hipEvent_t);

// An event node records or waits for an event. It touches no memory, so it
// needs no verdict; it is recorded so the node census adds up.
hipError_t hipGraphAddEventRecordNode(hipGraphNode_t *pGraphNode,
                                      hipGraph_t graph,
                                      const hipGraphNode_t *pDependencies,
                                      size_t numDependencies,
                                      hipEvent_t event) {
  mark("hipGraphAddEventRecordNode: entered");
  static AddEventNodeFn fn =
      real<AddEventNodeFn>("hipGraphAddEventRecordNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, event);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  recordOpaque("hipGraphAddEventRecordNode", "event", graph, node, nullptr);
  noteDeps("hipGraphAddEventRecordNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

hipError_t hipGraphAddEventWaitNode(hipGraphNode_t *pGraphNode,
                                    hipGraph_t graph,
                                    const hipGraphNode_t *pDependencies,
                                    size_t numDependencies,
                                    hipEvent_t event) {
  mark("hipGraphAddEventWaitNode: entered");
  static AddEventNodeFn fn =
      real<AddEventNodeFn>("hipGraphAddEventWaitNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, event);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  recordOpaque("hipGraphAddEventWaitNode", "event", graph, node, nullptr);
  noteDeps("hipGraphAddEventWaitNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*AddChildGraphNodeFn)(hipGraphNode_t *, hipGraph_t,
                                          const hipGraphNode_t *, size_t,
                                          hipGraph_t);

// A child graph node. The parent counts it as one node, and what it holds
// is another graph entirely. Recording the pair is what lets a reader see
// that the child's own nodes are a separate question.
hipError_t hipGraphAddChildGraphNode(hipGraphNode_t *pGraphNode,
                                     hipGraph_t graph,
                                     const hipGraphNode_t *pDependencies,
                                     size_t numDependencies,
                                     hipGraph_t childGraph) {
  mark("hipGraphAddChildGraphNode: entered");
  static AddChildGraphNodeFn fn =
      real<AddChildGraphNodeFn>("hipGraphAddChildGraphNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(pGraphNode, graph, pDependencies,
                           numDependencies, childGraph);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  recordOpaque("hipGraphAddChildGraphNode", "child", graph, node,
               (const void *)childGraph);
  // A child graph is never instantiated, so it would never be counted. It
  // is counted here instead, which is what lets a child whose own nodes
  // all add up be decided rather than refused.
  censusOf("hipGraphAddChildGraphNode", childGraph);
    edgeCensusOf("hipGraphAddChildGraphNode", childGraph);
  noteDeps("hipGraphAddChildGraphNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*AddMemAllocNodeFn)(hipGraphNode_t *, hipGraph_t,
                                        const hipGraphNode_t *, size_t,
                                        hipMemAllocNodeParams *);
typedef hipError_t (*AddMemFreeNodeFn)(hipGraphNode_t *, hipGraph_t,
                                       const hipGraphNode_t *, size_t,
                                       void *);

// A graph that allocates its own buffer. The node states the size, which is
// an extent the runtime cannot be asked for: a graph allocation does not
// exist until the graph runs.
hipError_t hipGraphAddMemAllocNode(hipGraphNode_t *pGraphNode,
                                   hipGraph_t graph,
                                   const hipGraphNode_t *pDependencies,
                                   size_t numDependencies,
                                   hipMemAllocNodeParams *pNodeParams) {
  mark("hipGraphAddMemAllocNode: entered");
  static AddMemAllocNodeFn fn =
      real<AddMemAllocNodeFn>("hipGraphAddMemAllocNode");
  if (!fn) return hipErrorNotSupported;
  // `dptr` is written by the real call, so it is read after.
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, pNodeParams);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  if (rc == hipSuccess && pNodeParams)
    recordAlloc("hipGraphAddMemAllocNode", graph, node, pNodeParams->dptr,
                pNodeParams->bytesize);
  else
    recordAlloc("hipGraphAddMemAllocNode", graph, node, nullptr, 0);
  noteDeps("hipGraphAddMemAllocNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

// A graph that frees its own buffer. After this node the pointer is not
// valid, and whether a copy node is ordered before or after it is a
// question about the graph's edges rather than its nodes. This library
// records the node and does not answer that question.
hipError_t hipGraphAddMemFreeNode(hipGraphNode_t *pGraphNode,
                                  hipGraph_t graph,
                                  const hipGraphNode_t *pDependencies,
                                  size_t numDependencies, void *dev_ptr) {
  mark("hipGraphAddMemFreeNode: entered");
  static AddMemFreeNodeFn fn =
      real<AddMemFreeNodeFn>("hipGraphAddMemFreeNode");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(pGraphNode, graph, pDependencies, numDependencies, dev_ptr);
  const void *node = (rc == hipSuccess && pGraphNode)
                         ? (const void *)*pGraphNode : nullptr;
  recordOpaque("hipGraphAddMemFreeNode", "memfree", graph, node, dev_ptr);
  noteDeps("hipGraphAddMemFreeNode", graph, node,
           pDependencies, numDependencies);
  return rc;
}

typedef hipError_t (*StreamBeginCaptureFn)(hipStream_t,
                                           hipStreamCaptureMode);
typedef hipError_t (*StreamEndCaptureFn)(hipStream_t, hipGraph_t *);

// A stream capture begins. Nothing is tied to a graph yet -- there is no
// graph handle until the capture ends -- so this is recorded for the
// reader, and the tie is made at the end.
hipError_t hipStreamBeginCapture(hipStream_t stream,
                                 hipStreamCaptureMode mode) {
  mark("hipStreamBeginCapture: entered");
  static StreamBeginCaptureFn fn =
      real<StreamBeginCaptureFn>("hipStreamBeginCapture");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(stream, mode);
  if (rc == hipSuccess)
    recordCaptured("hipStreamBeginCapture", (const void *)stream, nullptr);
  return rc;
}

// A stream capture ends, and now the graph has a handle. This is what ties
// every launch made on the capturing stream to the graph those launches
// became, so a stream-captured graph's nodes count towards its census
// rather than leaving it refused for holding nothing.
hipError_t hipStreamEndCapture(hipStream_t stream, hipGraph_t *pGraph) {
  mark("hipStreamEndCapture: entered");
  static StreamEndCaptureFn fn =
      real<StreamEndCaptureFn>("hipStreamEndCapture");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(stream, pGraph);
  const void *graph =
      (rc == hipSuccess && pGraph) ? (const void *)*pGraph : nullptr;
  recordCaptured("hipStreamEndCapture", (const void *)stream, graph);
  return rc;
}

typedef hipError_t (*ExecMemsetFn)(hipGraphExec_t, hipGraphNode_t,
                                   const hipMemsetParams *);

// Replace one memset node's extent in an executable graph. P0-9 decided
// the old one; this is the one that will run. Without this hook a verified
// exec could write past a buffer under a verdict nobody retracted, exactly
// as it could for a copy node before 0.33.0.
hipError_t hipGraphExecMemsetNodeSetParams(
    hipGraphExec_t hGraphExec, hipGraphNode_t node,
    const hipMemsetParams *pNodeParams) {
  mark("hipGraphExecMemsetNodeSetParams: entered");
  static ExecMemsetFn fn =
      real<ExecMemsetFn>("hipGraphExecMemsetNodeSetParams");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() && pNodeParams &&
      g_inside.compare_exchange_strong(expected, true)) {
    const size_t rows = pNodeParams->height ? pNodeParams->height : 1;
    const size_t row = (size_t)pNodeParams->elementSize * pNodeParams->width;
    const size_t stride = (rows > 1 && pNodeParams->pitch > row)
                              ? pNodeParams->pitch : row;
    const size_t bytes = (rows > 1) ? (stride * (rows - 1) + row) : row;
    recordCopyOn("hipGraphExecMemsetNodeSetParams", nullptr,
                 (const void *)hGraphExec, node, pNodeParams->dst,
                 pNodeParams->dst, bytes, 0);
    g_inside.store(false);
  }
  return fn(hGraphExec, node, pNodeParams);
}

typedef hipError_t (*ExecMemcpyFn)(hipGraphExec_t, hipGraphNode_t,
                                   hipMemcpy3DParms *);

// Replace one copy node's 3D parameters in an executable graph. Decided
// when the new extent is one row of one slice, refused otherwise, for the
// same reason the node-adding form is.
hipError_t hipGraphExecMemcpyNodeSetParams(
    hipGraphExec_t hGraphExec, hipGraphNode_t node,
    hipMemcpy3DParms *pNodeParams) {
  mark("hipGraphExecMemcpyNodeSetParams: entered");
  static ExecMemcpyFn fn =
      real<ExecMemcpyFn>("hipGraphExecMemcpyNodeSetParams");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() && pNodeParams &&
      g_inside.compare_exchange_strong(expected, true)) {
    const hipExtent e = pNodeParams->extent;
    const bool flat = (e.height <= 1) && (e.depth <= 1) &&
                      pNodeParams->srcPos.x == 0 &&
                      pNodeParams->srcPos.y == 0 &&
                      pNodeParams->srcPos.z == 0 &&
                      pNodeParams->dstPos.x == 0 &&
                      pNodeParams->dstPos.y == 0 &&
                      pNodeParams->dstPos.z == 0 &&
                      !pNodeParams->srcArray && !pNodeParams->dstArray;
    if (flat)
      recordCopyOn("hipGraphExecMemcpyNodeSetParams", nullptr,
                   (const void *)hGraphExec, node, pNodeParams->dstPtr.ptr,
                   pNodeParams->srcPtr.ptr, e.width,
                   (unsigned)pNodeParams->kind);
    else
      recordOpaque("hipGraphExecMemcpyNodeSetParams", "memcpy3d", nullptr,
                   node, nullptr);
    g_inside.store(false);
  }
  return fn(hGraphExec, node, pNodeParams);
}

typedef hipError_t (*ExecUpdateFn)(hipGraphExec_t, hipGraph_t,
                                   hipGraphNode_t *,
                                   hipGraphExecUpdateResult *);

// Replace every node's parameters in an executable graph, from another
// graph. Without this hook a verified exec could be handed a different
// graph's parameters and run them under the old verdict.
hipError_t hipGraphExecUpdate(hipGraphExec_t hGraphExec, hipGraph_t hGraph,
                              hipGraphNode_t *hErrorNode_out,
                              hipGraphExecUpdateResult *updateResult_out) {
  mark("hipGraphExecUpdate: entered");
  static ExecUpdateFn fn = real<ExecUpdateFn>("hipGraphExecUpdate");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc =
      fn(hGraphExec, hGraph, hErrorNode_out, updateResult_out);
  // Only a successful update changes what the exec runs. A refused one
  // leaves the old parameters in place, and so leaves the old verdict
  // standing.
  const unsigned res = updateResult_out ? (unsigned)*updateResult_out : 0u;
  const bool took = (rc == hipSuccess) &&
                    (!updateResult_out ||
                     *updateResult_out == hipGraphExecUpdateSuccess);
  recordUpdate("hipGraphExecUpdate", (const void *)hGraphExec,
               (const void *)hGraph, res, took);
  return rc;
}

typedef hipError_t (*ExecMemcpy1DFn)(hipGraphExec_t, hipGraphNode_t, void *,
                                     const void *, size_t, hipMemcpyKind);

// Replace one copy node's extents in an executable graph. P0-9 decided the
// old ones; these are the ones that will run.
hipError_t hipGraphExecMemcpyNodeSetParams1D(hipGraphExec_t hGraphExec,
                                             hipGraphNode_t node, void *dst,
                                             const void *src, size_t count,
                                             hipMemcpyKind kind) {
  mark("hipGraphExecMemcpyNodeSetParams1D: entered");
  static ExecMemcpy1DFn fn =
      real<ExecMemcpy1DFn>("hipGraphExecMemcpyNodeSetParams1D");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    // Recorded against the exec, not a graph: it belongs to no graph's node
    // census, and it is what the next run of this exec will copy.
    recordCopyOn("hipGraphExecMemcpyNodeSetParams1D", nullptr,
                 (const void *)hGraphExec, node, dst, src, count,
                 (unsigned)kind);
    g_inside.store(false);
  }
  return fn(hGraphExec, node, dst, src, count, kind);
}

hipError_t hipGraphInstantiate(hipGraphExec_t *pGraphExec, hipGraph_t graph,
                               hipGraphNode_t *pErrorNode, char *pLogBuffer,
                               size_t bufferSize) {
  mark("hipGraphInstantiate: entered");
  static InstantiateFn fn = real<InstantiateFn>("hipGraphInstantiate");
  if (!fn) return hipErrorNotSupported;
  // The exec handle is an out-parameter, so the real call runs first.
  const hipError_t rc =
      fn(pGraphExec, graph, pErrorNode, pLogBuffer, bufferSize);
  if (rc == hipSuccess && pGraphExec) {
    recordLink("hipGraphInstantiate", (const void *)*pGraphExec, graph);
    censusOf("hipGraphInstantiate", graph);
    edgeCensusOf("hipGraphInstantiate", graph);
  }
  return rc;
}

hipError_t hipGraphInstantiateWithFlags(hipGraphExec_t *pGraphExec,
                                        hipGraph_t graph,
                                        unsigned long long flags) {
  mark("hipGraphInstantiateWithFlags: entered");
  static InstantiateFlagsFn fn =
      real<InstantiateFlagsFn>("hipGraphInstantiateWithFlags");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(pGraphExec, graph, flags);
  if (rc == hipSuccess && pGraphExec) {
    recordLink("hipGraphInstantiateWithFlags", (const void *)*pGraphExec,
               graph);
    censusOf("hipGraphInstantiateWithFlags", graph);
    edgeCensusOf("hipGraphInstantiateWithFlags", graph);
  }
  return rc;
}

hipError_t hipGraphLaunch(hipGraphExec_t graphExec, hipStream_t stream) {
  mark("hipGraphLaunch: entered");
  static GraphLaunchFn fn = real<GraphLaunchFn>("hipGraphLaunch");
  if (!fn) return hipErrorNotSupported;
  // This call carries no kernel information of its own. What it gives is
  // the exec handle, which the instantiate record ties to a graph and the
  // node records tie to parameters.
  recordLink("hipGraphLaunch", (const void *)graphExec, nullptr);
  return fn(graphExec, stream);
}

// --- P0-16 interposers ----------------------------------------------

typedef hipError_t (*MemcpyAsyncFn)(void *, const void *, size_t,
                                    hipMemcpyKind, hipStream_t);
typedef hipError_t (*MemsetAsyncFn)(void *, int, size_t, hipStream_t);
typedef hipError_t (*EventRecordFn)(hipEvent_t, hipStream_t);
typedef hipError_t (*StreamWaitEventFn)(hipStream_t, hipEvent_t, unsigned);
typedef hipError_t (*StreamCreateFlagsFn)(hipStream_t *, unsigned);
typedef hipError_t (*StreamSyncFn)(hipStream_t);
typedef hipError_t (*DeviceSyncFn)(void);

hipError_t hipMemcpyAsync(void *dst, const void *src, size_t bytes,
                          hipMemcpyKind kind, hipStream_t stream) {
  static MemcpyAsyncFn fn = real<MemcpyAsyncFn>("hipMemcpyAsync");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    recordStreamOp("hipMemcpyAsync", "copy", (const void *)stream,
                   dst, src, bytes, true);
    (void)kind;
    g_inside.store(false);
  }
  return fn(dst, src, bytes, kind, stream);
}

hipError_t hipMemsetAsync(void *dst, int value, size_t bytes,
                          hipStream_t stream) {
  static MemsetAsyncFn fn = real<MemsetAsyncFn>("hipMemsetAsync");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    // A memset writes and reads nothing, so only `dst` is passed.
    recordStreamOp("hipMemsetAsync", "memset", (const void *)stream,
                   dst, nullptr, bytes, true);
    (void)value;
    g_inside.store(false);
  }
  return fn(dst, value, bytes, stream);
}

hipError_t hipEventRecord(hipEvent_t ev, hipStream_t stream) {
  static EventRecordFn fn = real<EventRecordFn>("hipEventRecord");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    recordEventOp("hipEventRecord", "record", (const void *)ev,
                  (const void *)stream);
    g_inside.store(false);
  }
  return fn(ev, stream);
}

hipError_t hipStreamWaitEvent(hipStream_t stream, hipEvent_t ev,
                              unsigned flags) {
  static StreamWaitEventFn fn =
      real<StreamWaitEventFn>("hipStreamWaitEvent");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    recordEventOp("hipStreamWaitEvent", "wait", (const void *)ev,
                  (const void *)stream);
    g_inside.store(false);
  }
  return fn(stream, ev, flags);
}

hipError_t hipStreamCreateWithFlags(hipStream_t *pStream, unsigned flags) {
  static StreamCreateFlagsFn fn =
      real<StreamCreateFlagsFn>("hipStreamCreateWithFlags");
  if (!fn) return hipErrorNotSupported;
  const hipError_t rc = fn(pStream, flags);
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    recordStreamFlags("hipStreamCreateWithFlags",
                      (rc == hipSuccess && pStream)
                          ? (const void *)*pStream
                          : nullptr,
                      flags);
    g_inside.store(false);
  }
  return rc;
}

hipError_t hipStreamSynchronize(hipStream_t stream) {
  static StreamSyncFn fn = real<StreamSyncFn>("hipStreamSynchronize");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    // A synchronise orders everything after it against everything before
    // it on that stream. It touches no memory, so no footprint.
    recordStreamOp("hipStreamSynchronize", "sync", (const void *)stream,
                   nullptr, nullptr, 0, true);
    g_inside.store(false);
  }
  return fn(stream);
}

hipError_t hipDeviceSynchronize(void) {
  static DeviceSyncFn fn = real<DeviceSyncFn>("hipDeviceSynchronize");
  if (!fn) return hipErrorNotSupported;
  bool expected = false;
  if (!g_closed.load() &&
      g_inside.compare_exchange_strong(expected, true)) {
    // A device synchronise orders against every stream, which the
    // frontend reads as a barrier across the whole trace.
    recordStreamOp("hipDeviceSynchronize", "devsync", nullptr,
                   nullptr, nullptr, 0, true);
    g_inside.store(false);
  }
  return fn();
}

}  // extern "C"
