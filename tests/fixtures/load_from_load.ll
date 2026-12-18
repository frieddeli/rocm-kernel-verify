; Hand-written fixture. The store address is fine, so spec P0-3 can be proved.
; One load reads its address from another load, so spec P0-1 must be UNDECIDED.
; The two refusal classes are separate, and this proves it.
define protected amdgpu_kernel void @load_from_load(ptr addrspace(1) noalias %0, ptr addrspace(1) noalias readonly %1, ptr addrspace(1) noalias readonly %2) local_unnamed_addr #0 {
  %4 = tail call noundef i32 @llvm.amdgcn.workitem.id.x()
  %5 = sext i32 %4 to i64
  %6 = getelementptr [4 x i8], ptr addrspace(1) %2, i64 %5
  %7 = load i32, ptr addrspace(1) %6, align 4
  %8 = sext i32 %7 to i64
  %9 = getelementptr [4 x i8], ptr addrspace(1) %1, i64 %8
  %10 = load float, ptr addrspace(1) %9, align 4
  %11 = getelementptr [4 x i8], ptr addrspace(1) %0, i64 %5
  store float %10, ptr addrspace(1) %11, align 4
  ret void
}

declare i32 @llvm.amdgcn.workitem.id.x() #1
