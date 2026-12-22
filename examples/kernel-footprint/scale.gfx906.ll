; ModuleID = 'kernel_exercise.hip'
source_filename = "kernel_exercise.hip"
target datalayout = "e-m:e-p:64:64-p1:64:64-p2:32:32-p3:32:32-p4:64:64-p5:32:32-p6:32:32-p7:160:256:256:32-p8:128:128:128:48-p9:192:256:256:32-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-v2048:2048-n32:64-S32-A5-G1-ni:7:8:9"
target triple = "amdgcn-amd-amdhsa"

@__hip_cuid_6e0e99de2a4071cc = addrspace(1) global i8 0
@llvm.compiler.used = appending addrspace(1) global [1 x ptr] [ptr addrspacecast (ptr addrspace(1) @__hip_cuid_6e0e99de2a4071cc to ptr)], section "llvm.metadata"

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite)
define protected amdgpu_kernel void @_Z5scalePfPKfi(ptr addrspace(1) noundef writeonly captures(none) %0, ptr addrspace(1) noundef readonly captures(none) %1, i32 noundef %2) local_unnamed_addr #0 !dbg !17 {
  %4 = tail call noundef i32 @llvm.amdgcn.workgroup.id.x(), !dbg !20
  %5 = shl i32 %4, 6, !dbg !26
  %6 = tail call noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x(), !dbg !27
  %7 = add i32 %5, %6, !dbg !32
  %8 = icmp slt i32 %7, %2, !dbg !33
  br i1 %8, label %9, label %15, !dbg !33

9:                                                ; preds = %3
  %10 = sext i32 %7 to i64
  %11 = getelementptr inbounds [4 x i8], ptr addrspace(1) %0, i64 %10
  %12 = getelementptr inbounds [4 x i8], ptr addrspace(1) %1, i64 %10
  %13 = load float, ptr addrspace(1) %12, align 4, !dbg !34, !tbaa !35
  %14 = fmul contract float %13, 2.000000e+00, !dbg !37
  store float %14, ptr addrspace(1) %11, align 4, !dbg !38, !tbaa !35
  br label %15, !dbg !39

15:                                               ; preds = %9, %3
  ret void, !dbg !40
}

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef i32 @llvm.amdgcn.workgroup.id.x() #1

attributes #0 = { mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite) "amdgpu-flat-work-group-size"="1,1024" "amdgpu-no-cluster-id-x" "amdgpu-no-cluster-id-y" "amdgpu-no-cluster-id-z" "amdgpu-no-completion-action" "amdgpu-no-default-queue" "amdgpu-no-dispatch-id" "amdgpu-no-dispatch-ptr" "amdgpu-no-flat-scratch-init" "amdgpu-no-heap-ptr" "amdgpu-no-hostcall-ptr" "amdgpu-no-implicitarg-ptr" "amdgpu-no-lds-kernel-id" "amdgpu-no-multigrid-sync-arg" "amdgpu-no-queue-ptr" "amdgpu-no-workgroup-id-x" "amdgpu-no-workgroup-id-y" "amdgpu-no-workgroup-id-z" "amdgpu-no-workitem-id-x" "amdgpu-no-workitem-id-y" "amdgpu-no-workitem-id-z" "amdgpu-no-wwm" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "target-cpu"="gfx906" "uniform-work-group-size" }
attributes #1 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3, !4, !5, !6}
!llvm.ident = !{!7}
!llvm.errno.tbaa = !{!8, !12}
!opencl.ocl.version = !{!16}

!0 = distinct !DICompileUnit(language: DW_LANG_HIP, file: !1, producer: "AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)", isOptimized: true, runtimeVersion: 0, emissionKind: LineTablesOnly, splitDebugInlining: false, nameTableKind: None)
!1 = !DIFile(filename: "kernel_exercise.hip", directory: "/work", checksumkind: CSK_MD5, checksum: "a0f7ff8af9c291435527c716ce21b961")
!2 = !{i32 1, !"amdhsa_code_object_version", i32 600}
!3 = !{i32 1, !"amdgpu_printf_kind", !"hostcall"}
!4 = !{i32 7, !"Dwarf Version", i32 5}
!5 = !{i32 2, !"Debug Info Version", i32 3}
!6 = !{i32 8, !"PIC Level", i32 2}
!7 = !{!"AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)"}
!8 = !{!9, !9, i64 0}
!9 = !{!"int", !10, i64 0}
!10 = !{!"omnipotent char", !11, i64 0}
!11 = !{!"Simple C++ TBAA"}
!12 = !{!13, !13, i64 0}
!13 = !{!"int", !14, i64 0}
!14 = !{!"omnipotent char", !15, i64 0}
!15 = !{!"Simple C/C++ TBAA"}
!16 = !{i32 2, i32 0}
!17 = distinct !DISubprogram(name: "scale", scope: !1, file: !1, line: 20, type: !18, scopeLine: 20, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!18 = !DISubroutineType(types: !19)
!19 = !{}
!20 = !DILocation(line: 253, column: 58, scope: !21, inlinedAt: !23)
!21 = distinct !DISubprogram(name: "__hip_get_block_idx_x", scope: !22, file: !22, line: 253, type: !18, scopeLine: 253, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!22 = !DIFile(filename: "/opt/rocm/include/hip/amd_detail/amd_hip_runtime.h", directory: "", checksumkind: CSK_MD5, checksum: "da213974337df0a3fba41fb9a733e8f4")
!23 = distinct !DILocation(line: 281, column: 27, scope: !24, inlinedAt: !25)
!24 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 281, type: !18, scopeLine: 281, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!25 = distinct !DILocation(line: 21, column: 11, scope: !17)
!26 = !DILocation(line: 21, column: 22, scope: !17)
!27 = !DILocation(line: 248, column: 59, scope: !28, inlinedAt: !29)
!28 = distinct !DISubprogram(name: "__hip_get_thread_idx_x", scope: !22, file: !22, line: 248, type: !18, scopeLine: 248, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!29 = distinct !DILocation(line: 272, column: 27, scope: !30, inlinedAt: !31)
!30 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 272, type: !18, scopeLine: 272, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!31 = distinct !DILocation(line: 21, column: 29, scope: !17)
!32 = !DILocation(line: 21, column: 27, scope: !17)
!33 = !DILocation(line: 22, column: 9, scope: !17)
!34 = !DILocation(line: 22, column: 23, scope: !17)
!35 = !{!36, !36, i64 0}
!36 = !{!"float", !10, i64 0}
!37 = !DILocation(line: 22, column: 29, scope: !17)
!38 = !DILocation(line: 22, column: 21, scope: !17)
!39 = !DILocation(line: 22, column: 14, scope: !17)
!40 = !DILocation(line: 23, column: 1, scope: !17)
