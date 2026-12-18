; Hand-written fixture. The loop index is halved before it indexes dst, so
; every element is written twice and only half the region is covered.
define protected amdgpu_kernel void @loop_store_bug(ptr addrspace(1) noalias %0, i32 noundef %1) local_unnamed_addr #0 {
  %3 = tail call noundef i32 @llvm.amdgcn.workitem.id.x()
  br label %4

4:                                                ; preds = %2, %4
  %5 = phi i32 [ 0, %2 ], [ %9, %4 ]
  %6 = lshr i32 %5, 1
  %7 = sext i32 %6 to i64
  %8 = getelementptr [4 x i8], ptr addrspace(1) %0, i64 %7
  store float 0.000000e+00, ptr addrspace(1) %8, align 4
  %9 = add nsw i32 %5, 1
  %10 = icmp slt i32 %9, %1
  br i1 %10, label %4, label %11

11:                                               ; preds = %4
  ret void
}

declare i32 @llvm.amdgcn.workitem.id.x() #1
