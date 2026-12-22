; ModuleID = 'dyn.hip'
source_filename = "dyn.hip"
target datalayout = "e-m:e-p:64:64-p1:64:64-p2:32:32-p3:32:32-p4:64:64-p5:32:32-p6:32:32-p7:160:256:256:32-p8:128:128:128:48-p9:192:256:256:32-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-v2048:2048-n32:64-S32-A5-G1-ni:7:8:9"
target triple = "amdgcn-amd-amdhsa"

@__hip_cuid_92e50b9633cec554 = addrspace(1) global i8 0
@llvm.compiler.used = appending addrspace(1) global [1 x ptr] [ptr addrspacecast (ptr addrspace(1) @__hip_cuid_92e50b9633cec554 to ptr)], section "llvm.metadata"

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite)
define protected amdgpu_kernel void @_Z9scale_dynPfPKfi(ptr addrspace(1) noundef writeonly captures(none) %0, ptr addrspace(1) noundef readonly captures(none) %1, i32 noundef %2) local_unnamed_addr #0 !dbg !17 {
  %4 = tail call noundef i32 @llvm.amdgcn.workgroup.id.x(), !dbg !20
  %5 = tail call ptr addrspace(4) @llvm.amdgcn.dispatch.ptr(), !dbg !26
  %6 = getelementptr inbounds nuw i8, ptr addrspace(4) %5, i64 4, !dbg !26
  %7 = load i16, ptr addrspace(4) %6, align 4, !dbg !26, !tbaa !31
  %8 = zext i16 %7 to i32, !dbg !26
  %9 = mul i32 %4, %8, !dbg !37
  %10 = tail call noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x(), !dbg !38
  %11 = add i32 %9, %10, !dbg !43
  %12 = icmp slt i32 %11, %2, !dbg !44
  br i1 %12, label %13, label %19, !dbg !44

13:                                               ; preds = %3
  %14 = sext i32 %11 to i64
  %15 = getelementptr inbounds [4 x i8], ptr addrspace(1) %0, i64 %14
  %16 = getelementptr inbounds [4 x i8], ptr addrspace(1) %1, i64 %14
  %17 = load float, ptr addrspace(1) %16, align 4, !dbg !45, !tbaa !46
  %18 = fmul contract float %17, 2.000000e+00, !dbg !48
  store float %18, ptr addrspace(1) %15, align 4, !dbg !49, !tbaa !46
  br label %19, !dbg !50

19:                                               ; preds = %13, %3
  ret void, !dbg !51
}

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef i32 @llvm.amdgcn.workgroup.id.x() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef nonnull align 4 dereferenceable(64) ptr addrspace(4) @llvm.amdgcn.dispatch.ptr() #1

attributes #0 = { mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite) "amdgpu-flat-work-group-size"="1,1024" "amdgpu-no-cluster-id-x" "amdgpu-no-cluster-id-y" "amdgpu-no-cluster-id-z" "amdgpu-no-completion-action" "amdgpu-no-default-queue" "amdgpu-no-dispatch-id" "amdgpu-no-flat-scratch-init" "amdgpu-no-heap-ptr" "amdgpu-no-hostcall-ptr" "amdgpu-no-implicitarg-ptr" "amdgpu-no-lds-kernel-id" "amdgpu-no-multigrid-sync-arg" "amdgpu-no-queue-ptr" "amdgpu-no-workgroup-id-x" "amdgpu-no-workgroup-id-y" "amdgpu-no-workgroup-id-z" "amdgpu-no-workitem-id-x" "amdgpu-no-workitem-id-y" "amdgpu-no-workitem-id-z" "amdgpu-no-wwm" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "target-cpu"="gfx906" "uniform-work-group-size" }
attributes #1 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3, !4, !5, !6}
!llvm.ident = !{!7}
!llvm.errno.tbaa = !{!8, !12}
!opencl.ocl.version = !{!16}

!0 = distinct !DICompileUnit(language: DW_LANG_HIP, file: !1, producer: "AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)", isOptimized: true, runtimeVersion: 0, emissionKind: LineTablesOnly, splitDebugInlining: false, nameTableKind: None)
!1 = !DIFile(filename: "dyn.hip", directory: "/tmp/p", checksumkind: CSK_MD5, checksum: "4b548fd12cc632ecc30173ce005ad2eb")
!2 = !{i32 1, !"amdhsa_code_object_version", i32 400}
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
!17 = distinct !DISubprogram(name: "scale_dyn", scope: !1, file: !1, line: 2, type: !18, scopeLine: 2, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!18 = !DISubroutineType(types: !19)
!19 = !{}
!20 = !DILocation(line: 253, column: 58, scope: !21, inlinedAt: !23)
!21 = distinct !DISubprogram(name: "__hip_get_block_idx_x", scope: !22, file: !22, line: 253, type: !18, scopeLine: 253, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!22 = !DIFile(filename: "/opt/rocm/include/hip/amd_detail/amd_hip_runtime.h", directory: "", checksumkind: CSK_MD5, checksum: "da213974337df0a3fba41fb9a733e8f4")
!23 = distinct !DILocation(line: 281, column: 27, scope: !24, inlinedAt: !25)
!24 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 281, type: !18, scopeLine: 281, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!25 = distinct !DILocation(line: 3, column: 11, scope: !17)
!26 = !DILocation(line: 258, column: 58, scope: !27, inlinedAt: !28)
!27 = distinct !DISubprogram(name: "__hip_get_block_dim_x", scope: !22, file: !22, line: 258, type: !18, scopeLine: 258, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!28 = distinct !DILocation(line: 290, column: 27, scope: !29, inlinedAt: !30)
!29 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 290, type: !18, scopeLine: 290, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!30 = distinct !DILocation(line: 3, column: 24, scope: !17)
!31 = !{!32, !33, i64 4}
!32 = !{!"hsa_kernel_dispatch_packet_s", !33, i64 0, !33, i64 2, !33, i64 4, !33, i64 6, !33, i64 8, !33, i64 10, !13, i64 12, !13, i64 16, !13, i64 20, !13, i64 24, !13, i64 28, !14, i64 32, !34, i64 40, !35, i64 48, !36, i64 56}
!33 = !{!"short", !14, i64 0}
!34 = !{!"any pointer", !14, i64 0}
!35 = !{!"long", !14, i64 0}
!36 = !{!"hsa_signal_s", !35, i64 0}
!37 = !DILocation(line: 3, column: 22, scope: !17)
!38 = !DILocation(line: 248, column: 59, scope: !39, inlinedAt: !40)
!39 = distinct !DISubprogram(name: "__hip_get_thread_idx_x", scope: !22, file: !22, line: 248, type: !18, scopeLine: 248, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!40 = distinct !DILocation(line: 272, column: 27, scope: !41, inlinedAt: !42)
!41 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 272, type: !18, scopeLine: 272, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!42 = distinct !DILocation(line: 3, column: 37, scope: !17)
!43 = !DILocation(line: 3, column: 35, scope: !17)
!44 = !DILocation(line: 4, column: 9, scope: !17)
!45 = !DILocation(line: 4, column: 23, scope: !17)
!46 = !{!47, !47, i64 0}
!47 = !{!"float", !10, i64 0}
!48 = !DILocation(line: 4, column: 29, scope: !17)
!49 = !DILocation(line: 4, column: 21, scope: !17)
!50 = !DILocation(line: 4, column: 14, scope: !17)
!51 = !DILocation(line: 5, column: 1, scope: !17)
