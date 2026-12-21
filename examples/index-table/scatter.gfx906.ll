; ModuleID = '/tmp/idx.hip'
source_filename = "/tmp/idx.hip"
target datalayout = "e-p:64:64-p1:64:64-p2:32:32-p3:32:32-p4:64:64-p5:32:32-p6:32:32-p7:160:256:256:32-p8:128:128:128:48-p9:192:256:256:32-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-v2048:2048-n32:64-S32-A5-G1-ni:7:8:9"
target triple = "amdgcn-amd-amdhsa"

@__hip_cuid_5abecb69a93698fb = addrspace(1) global i8 0
@llvm.compiler.used = appending addrspace(1) global [1 x ptr] [ptr addrspacecast (ptr addrspace(1) @__hip_cuid_5abecb69a93698fb to ptr)], section "llvm.metadata"

; Function Attrs: mustprogress nofree norecurse nounwind willreturn memory(argmem: readwrite)
define protected amdgpu_kernel void @scatter_kernel(ptr addrspace(1) noundef captures(none) %0, ptr addrspace(1) noundef readonly captures(none) %1, ptr addrspace(1) noundef readonly captures(none) %2, i32 noundef %3) local_unnamed_addr #0 !dbg !10 {
  %5 = tail call noundef i32 @llvm.amdgcn.workgroup.id.x(), !dbg !14
  %6 = shl i32 %5, 6, !dbg !20
  %7 = tail call noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x(), !dbg !21
  %8 = add i32 %6, %7, !dbg !26
  %9 = icmp slt i32 %8, %3, !dbg !27
  br i1 %9, label %10, label %19, !dbg !27

10:                                               ; preds = %4
  %11 = sext i32 %8 to i64, !dbg !28
  %12 = getelementptr inbounds i32, ptr addrspace(1) %1, i64 %11, !dbg !28
  %13 = load i32, ptr addrspace(1) %12, align 4, !dbg !28, !tbaa !29
  %14 = sext i32 %13 to i64, !dbg !33
  %15 = getelementptr inbounds float, ptr addrspace(1) %0, i64 %14, !dbg !33
  %16 = getelementptr inbounds float, ptr addrspace(1) %2, i64 %11, !dbg !34
  %17 = load float, ptr addrspace(1) %16, align 4, !dbg !34, !tbaa !35
  %18 = atomicrmw fadd ptr addrspace(1) %15, float %17 syncscope("agent") monotonic, align 4, !dbg !37, !noalias.addrspace !41
  br label %19, !dbg !42

19:                                               ; preds = %10, %4
  ret void, !dbg !43
}

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef i32 @llvm.amdgcn.workgroup.id.x() #1

attributes #0 = { mustprogress nofree norecurse nounwind willreturn memory(argmem: readwrite) "amdgpu-agpr-alloc"="0" "amdgpu-flat-work-group-size"="1,1024" "amdgpu-no-cluster-id-x" "amdgpu-no-cluster-id-y" "amdgpu-no-cluster-id-z" "amdgpu-no-completion-action" "amdgpu-no-default-queue" "amdgpu-no-dispatch-id" "amdgpu-no-dispatch-ptr" "amdgpu-no-flat-scratch-init" "amdgpu-no-heap-ptr" "amdgpu-no-hostcall-ptr" "amdgpu-no-implicitarg-ptr" "amdgpu-no-lds-kernel-id" "amdgpu-no-multigrid-sync-arg" "amdgpu-no-queue-ptr" "amdgpu-no-workgroup-id-x" "amdgpu-no-workgroup-id-y" "amdgpu-no-workgroup-id-z" "amdgpu-no-workitem-id-x" "amdgpu-no-workitem-id-y" "amdgpu-no-workitem-id-z" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "target-cpu"="gfx906" "target-features"="+16-bit-insts,+ci-insts,+dl-insts,+dot1-insts,+dot10-insts,+dot2-insts,+dot7-insts,+dpp,+gfx8-insts,+gfx9-insts,+s-memrealtime,+s-memtime-inst,+wavefrontsize64" "uniform-work-group-size"="true" }
attributes #1 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!opencl.ocl.version = !{!9}

!0 = distinct !DICompileUnit(language: DW_LANG_C_plus_plus_14, file: !1, producer: "AMD clang version 22.0.0git (https://github.com/RadeonOpenCompute/llvm-project roc-7.2.0 26014 7b800a19466229b8479a78de19143dc33c3ab9b5)", isOptimized: true, runtimeVersion: 0, emissionKind: LineTablesOnly, splitDebugInlining: false, nameTableKind: None)
!1 = !DIFile(filename: "/tmp/idx.hip", directory: "/tmp", checksumkind: CSK_MD5, checksum: "27389f28fadf09ce0ffe3aa843e65475")
!2 = !{i32 1, !"amdhsa_code_object_version", i32 600}
!3 = !{i32 1, !"amdgpu_printf_kind", !"hostcall"}
!4 = !{i32 7, !"Dwarf Version", i32 5}
!5 = !{i32 2, !"Debug Info Version", i32 3}
!6 = !{i32 1, !"wchar_size", i32 4}
!7 = !{i32 8, !"PIC Level", i32 2}
!8 = !{!"AMD clang version 22.0.0git (https://github.com/RadeonOpenCompute/llvm-project roc-7.2.0 26014 7b800a19466229b8479a78de19143dc33c3ab9b5)"}
!9 = !{i32 2, i32 0}
!10 = distinct !DISubprogram(name: "scatter_kernel", scope: !11, file: !11, line: 8, type: !12, scopeLine: 9, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!11 = !DIFile(filename: "idx.hip", directory: "/tmp", checksumkind: CSK_MD5, checksum: "27389f28fadf09ce0ffe3aa843e65475")
!12 = !DISubroutineType(types: !13)
!13 = !{}
!14 = !DILocation(line: 259, column: 58, scope: !15, inlinedAt: !17)
!15 = distinct !DISubprogram(name: "__hip_get_block_idx_x", scope: !16, file: !16, line: 259, type: !12, scopeLine: 259, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!16 = !DIFile(filename: "/opt/rocm72/lib/llvm/bin/../../../include/hip/amd_detail/amd_hip_runtime.h", directory: "", checksumkind: CSK_MD5, checksum: "f3ac153f6fbc746611d9adb666a6ab03")
!17 = distinct !DILocation(line: 287, column: 3, scope: !18, inlinedAt: !19)
!18 = distinct !DISubprogram(name: "__get_x", scope: !16, file: !16, line: 287, type: !12, scopeLine: 287, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!19 = distinct !DILocation(line: 10, column: 11, scope: !10)
!20 = !DILocation(line: 10, column: 22, scope: !10)
!21 = !DILocation(line: 254, column: 59, scope: !22, inlinedAt: !23)
!22 = distinct !DISubprogram(name: "__hip_get_thread_idx_x", scope: !16, file: !16, line: 254, type: !12, scopeLine: 254, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!23 = distinct !DILocation(line: 278, column: 3, scope: !24, inlinedAt: !25)
!24 = distinct !DISubprogram(name: "__get_x", scope: !16, file: !16, line: 278, type: !12, scopeLine: 278, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!25 = distinct !DILocation(line: 10, column: 29, scope: !10)
!26 = !DILocation(line: 10, column: 27, scope: !10)
!27 = !DILocation(line: 11, column: 9, scope: !10)
!28 = !DILocation(line: 12, column: 15, scope: !10)
!29 = !{!30, !30, i64 0}
!30 = !{!"int", !31, i64 0}
!31 = !{!"omnipotent char", !32, i64 0}
!32 = !{!"Simple C++ TBAA"}
!33 = !DILocation(line: 13, column: 16, scope: !10)
!34 = !DILocation(line: 13, column: 26, scope: !10)
!35 = !{!36, !36, i64 0}
!36 = !{!"float", !31, i64 0}
!37 = !DILocation(line: 264, column: 12, scope: !38, inlinedAt: !40)
!38 = distinct !DISubprogram(name: "atomicAdd", scope: !39, file: !39, line: 259, type: !12, scopeLine: 259, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!39 = !DIFile(filename: "/opt/rocm72/lib/llvm/bin/../../../include/hip/amd_detail/amd_hip_atomic.h", directory: "", checksumkind: CSK_MD5, checksum: "cac620d51e26f0df328927e004fc4808")
!40 = distinct !DILocation(line: 13, column: 5, scope: !10)
!41 = !{i32 5, i32 6}
!42 = !DILocation(line: 14, column: 3, scope: !10)
!43 = !DILocation(line: 15, column: 1, scope: !10)
