; Hand-written fixture. 128 work items, two wavefronts of 64 on gfx906.
; Each work item writes sh[tid], then reads sh[127-tid], which the OTHER
; wavefront wrote. The barrier between the two makes that safe.
@sh = internal unnamed_addr addrspace(3) global [128 x float] undef, align 16

define protected amdgpu_kernel void @lds_share(ptr addrspace(1) noalias %0, ptr addrspace(1) noalias readonly %1) local_unnamed_addr #0 {
  %3 = tail call noundef i32 @llvm.amdgcn.workitem.id.x()
  %4 = zext nneg i32 %3 to i64
  %5 = getelementptr [4 x i8], ptr addrspace(1) %1, i64 %4
  %6 = load float, ptr addrspace(1) %5, align 4
  %7 = getelementptr [4 x i8], ptr addrspace(3) @sh, i32 %3
  store float %6, ptr addrspace(3) %7, align 4
  tail call void @llvm.amdgcn.s.barrier()
  %8 = sub i32 127, %3
  %9 = getelementptr [4 x i8], ptr addrspace(3) @sh, i32 %8
  %10 = load float, ptr addrspace(3) %9, align 4
  %11 = getelementptr [4 x i8], ptr addrspace(1) %0, i64 %4
  store float %10, ptr addrspace(1) %11, align 4
  ret void
}

declare i32 @llvm.amdgcn.workitem.id.x() #1
declare void @llvm.amdgcn.s.barrier() #2
