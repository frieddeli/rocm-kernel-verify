; ModuleID = 'barrier_ok.hip'
source_filename = "barrier_ok.hip"
target datalayout = "e-m:e-p:64:64-p1:64:64-p2:32:32-p3:32:32-p4:64:64-p5:32:32-p6:32:32-p7:160:256:256:32-p8:128:128:128:48-p9:192:256:256:32-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-v2048:2048-n32:64-S32-A5-G1-ni:7:8:9"
target triple = "amdgcn-amd-amdhsa"

@_ZZ14barrier_kernelE1s = internal unnamed_addr addrspace(3) global [256 x float] undef, align 16
@__hip_cuid_6cf7fb9f151fae3f = addrspace(1) global i8 0
@llvm.compiler.used = appending addrspace(1) global [1 x ptr] [ptr addrspacecast (ptr addrspace(1) @__hip_cuid_6cf7fb9f151fae3f to ptr)], section "llvm.metadata"

; Function Attrs: convergent mustprogress nofree norecurse nounwind
define protected amdgpu_kernel void @barrier_kernel(ptr addrspace(1) noalias noundef writeonly captures(none) %0, i32 noundef %1) local_unnamed_addr #0 !dbg !17 {
  %3 = tail call noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x(), !dbg !20
  %4 = uitofp nneg i32 %3 to float, !dbg !26
  %5 = getelementptr inbounds nuw [4 x i8], ptr addrspace(3) @_ZZ14barrier_kernelE1s, i32 %3, !dbg !27
  store float %4, ptr addrspace(3) %5, align 4, !dbg !28, !tbaa !29
  %6 = icmp sgt i32 %1, 0, !dbg !31
  br i1 %6, label %15, label %7, !dbg !32

7:                                                ; preds = %15, %2
  %8 = phi float [ %4, %2 ], [ %18, %15 ], !dbg !33
  %9 = zext nneg i32 %3 to i64, !dbg !27
  %10 = tail call noundef i32 @llvm.amdgcn.workgroup.id.x(), !dbg !34
  %11 = zext i32 %10 to i64, !dbg !39
  %12 = shl nuw nsw i64 %11, 10, !dbg !40
  %13 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 %12, !dbg !40
  %14 = getelementptr inbounds nuw [4 x i8], ptr addrspace(1) %13, i64 %9, !dbg !40
  store float %8, ptr addrspace(1) %14, align 4, !dbg !41, !tbaa !29
  ret void, !dbg !42

15:                                               ; preds = %2, %15
  %16 = phi i32 [ %19, %15 ], [ 0, %2 ]
  fence syncscope("workgroup") release, !dbg !43
  tail call void @llvm.amdgcn.s.barrier(), !dbg !51
  fence syncscope("workgroup") acquire, !dbg !52
  %17 = load float, ptr addrspace(3) %5, align 4, !dbg !53, !tbaa !29
  %18 = fadd contract float %17, 1.000000e+00, !dbg !53
  store float %18, ptr addrspace(3) %5, align 4, !dbg !53, !tbaa !29
  %19 = add nuw nsw i32 %16, 1, !dbg !54
  %20 = icmp eq i32 %19, %1, !dbg !31
  br i1 %20, label %7, label %15, !dbg !32, !llvm.loop !55
}

; Function Attrs: convergent mustprogress nocallback nofree nounwind willreturn
declare void @llvm.amdgcn.s.barrier() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x() #2

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef i32 @llvm.amdgcn.workgroup.id.x() #2

attributes #0 = { convergent mustprogress nofree norecurse nounwind "amdgpu-flat-work-group-size"="1,256" "amdgpu-no-cluster-id-x" "amdgpu-no-cluster-id-y" "amdgpu-no-cluster-id-z" "amdgpu-no-completion-action" "amdgpu-no-default-queue" "amdgpu-no-dispatch-id" "amdgpu-no-dispatch-ptr" "amdgpu-no-flat-scratch-init" "amdgpu-no-heap-ptr" "amdgpu-no-hostcall-ptr" "amdgpu-no-implicitarg-ptr" "amdgpu-no-lds-kernel-id" "amdgpu-no-multigrid-sync-arg" "amdgpu-no-queue-ptr" "amdgpu-no-workgroup-id-x" "amdgpu-no-workgroup-id-y" "amdgpu-no-workgroup-id-z" "amdgpu-no-workitem-id-x" "amdgpu-no-workitem-id-y" "amdgpu-no-workitem-id-z" "amdgpu-no-wwm" "amdgpu-waves-per-eu"="1" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "target-cpu"="gfx906" "uniform-work-group-size" }
attributes #1 = { convergent mustprogress nocallback nofree nounwind willreturn }
attributes #2 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3, !4, !5, !6}
!llvm.ident = !{!7}
!llvm.errno.tbaa = !{!8, !12}
!opencl.ocl.version = !{!16}

!0 = distinct !DICompileUnit(language: DW_LANG_HIP, file: !1, producer: "AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)", isOptimized: true, runtimeVersion: 0, emissionKind: LineTablesOnly, splitDebugInlining: false, nameTableKind: None)
!1 = !DIFile(filename: "barrier_ok.hip", directory: "/src", checksumkind: CSK_MD5, checksum: "fc3545977347d59d77f9261bb9a16035")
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
!17 = distinct !DISubprogram(name: "barrier_kernel", scope: !1, file: !1, line: 6, type: !18, scopeLine: 7, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!18 = !DISubroutineType(types: !19)
!19 = !{}
!20 = !DILocation(line: 248, column: 59, scope: !21, inlinedAt: !23)
!21 = distinct !DISubprogram(name: "__hip_get_thread_idx_x", scope: !22, file: !22, line: 248, type: !18, scopeLine: 248, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!22 = !DIFile(filename: "/opt/rocm/include/hip/amd_detail/amd_hip_runtime.h", directory: "", checksumkind: CSK_MD5, checksum: "da213974337df0a3fba41fb9a733e8f4")
!23 = distinct !DILocation(line: 272, column: 27, scope: !24, inlinedAt: !25)
!24 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 272, type: !18, scopeLine: 272, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!25 = distinct !DILocation(line: 9, column: 21, scope: !17)
!26 = !DILocation(line: 10, column: 22, scope: !17)
!27 = !DILocation(line: 10, column: 5, scope: !17)
!28 = !DILocation(line: 10, column: 12, scope: !17)
!29 = !{!30, !30, i64 0}
!30 = !{!"float", !10, i64 0}
!31 = !DILocation(line: 13, column: 23, scope: !17)
!32 = !DILocation(line: 13, column: 5, scope: !17)
!33 = !DILocation(line: 17, column: 46, scope: !17)
!34 = !DILocation(line: 253, column: 58, scope: !35, inlinedAt: !36)
!35 = distinct !DISubprogram(name: "__hip_get_block_idx_x", scope: !22, file: !22, line: 253, type: !18, scopeLine: 253, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!36 = distinct !DILocation(line: 281, column: 27, scope: !37, inlinedAt: !38)
!37 = distinct !DISubprogram(name: "__get_x", scope: !22, file: !22, line: 281, type: !18, scopeLine: 281, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!38 = distinct !DILocation(line: 17, column: 21, scope: !17)
!39 = !DILocation(line: 17, column: 21, scope: !17)
!40 = !DILocation(line: 17, column: 5, scope: !17)
!41 = !DILocation(line: 17, column: 44, scope: !17)
!42 = !DILocation(line: 18, column: 1, scope: !17)
!43 = !DILocation(line: 677, column: 5, scope: !44, inlinedAt: !46)
!44 = distinct !DISubprogram(name: "__work_group_barrier", scope: !45, file: !45, line: 675, type: !18, scopeLine: 675, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!45 = !DIFile(filename: "/opt/rocm/include/hip/amd_detail/amd_device_functions.h", directory: "", checksumkind: CSK_MD5, checksum: "744446047fcba696544ecae8f44800c2")
!46 = distinct !DILocation(line: 693, column: 50, scope: !47, inlinedAt: !48)
!47 = distinct !DISubprogram(name: "__barrier", scope: !45, file: !45, line: 693, type: !18, scopeLine: 693, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!48 = distinct !DILocation(line: 696, column: 3, scope: !49, inlinedAt: !50)
!49 = distinct !DISubprogram(name: "__syncthreads", scope: !45, file: !45, line: 695, type: !18, scopeLine: 695, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!50 = distinct !DILocation(line: 14, column: 9, scope: !17)
!51 = !DILocation(line: 678, column: 5, scope: !44, inlinedAt: !46)
!52 = !DILocation(line: 679, column: 5, scope: !44, inlinedAt: !46)
!53 = !DILocation(line: 15, column: 16, scope: !17)
!54 = !DILocation(line: 13, column: 31, scope: !17)
!55 = distinct !{!55, !32, !56, !57}
!56 = !DILocation(line: 16, column: 5, scope: !17)
!57 = !{!"llvm.loop.mustprogress"}
