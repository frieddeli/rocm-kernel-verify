// Does a GDS operation make the compiler insert an `s_waitcnt expcnt`?
//
// LLVM maps GDS_GPR_LOCK to EXP_CNT, and a ds_* instruction with the `gds`
// modifier sends that event. These are the reachable ways to ask for one
// from HIP.
#include <hip/hip_runtime.h>

extern "C" __global__ void gds_gws_kernel(unsigned *out) {
  const int t = threadIdx.x;
  // GWS instructions are GDS operations the compiler knows about, so it
  // tracks their counters rather than treating them as opaque.
  __builtin_amdgcn_ds_gws_init(t, 0);
  __builtin_amdgcn_ds_gws_barrier(t, 0);
  out[t] = t;
}

extern "C" __global__ void gds_asm_kernel(unsigned *out) {
  const int t = threadIdx.x;
  unsigned v = (unsigned)t;
  // A GDS write through inline assembly. The compiler may treat this as
  // opaque, in which case it inserts a conservative wait rather than one
  // it worked out.
  asm volatile("ds_write_b32 %0, %1 gds" :: "v"(0), "v"(v) : "memory");
  out[t] = v;
}
