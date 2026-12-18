; Hand-written fixture. The store address comes from a memory load, which the
; slicer cannot model. It must refuse, so rkv must report UNDECIDED.
define protected amdgpu_kernel void @load_addr(ptr addrspace(1) noalias %0, ptr addrspace(1) noalias readonly %1) local_unnamed_addr #0 {
  %3 = tail call noundef i32 @llvm.amdgcn.workitem.id.x()
  %4 = sext i32 %3 to i64
  %5 = getelementptr [4 x i8], ptr addrspace(1) %1, i64 %4
  %6 = load i32, ptr addrspace(1) %5, align 4
  %7 = sext i32 %6 to i64
  %8 = getelementptr [4 x i8], ptr addrspace(1) %0, i64 %7
  store float 0.000000e+00, ptr addrspace(1) %8, align 4
  ret void
}

declare i32 @llvm.amdgcn.workitem.id.x() #1
