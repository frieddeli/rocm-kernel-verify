; ModuleID = 'lane_two.hip'
source_filename = "lane_two.hip"
target datalayout = "e-p:64:64-p1:64:64-p2:32:32-p3:32:32-p4:64:64-p5:32:32-p6:32:32-p7:160:256:256:32-p8:128:128:128:48-p9:192:256:256:32-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-v2048:2048-n32:64-S32-A5-G1-ni:7:8:9"
target triple = "amdgcn-amd-amdhsa"

@_ZZ15lane_two_kernelE1s.0 = internal unnamed_addr addrspace(3) global float undef, align 4
@__hip_cuid_6ffcb778e577ff23 = addrspace(1) global i8 0
@llvm.compiler.used = appending addrspace(1) global [1 x ptr] [ptr addrspacecast (ptr addrspace(1) @__hip_cuid_6ffcb778e577ff23 to ptr)], section "llvm.metadata"

; Function Attrs: convergent mustprogress nofree norecurse nounwind willreturn
define protected amdgpu_kernel void @lane_two_kernel(ptr addrspace(1) noundef writeonly captures(none) %0) local_unnamed_addr #0 !dbg !10 {
  %2 = tail call noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x(), !dbg !13
  %3 = shl i32 %2, 30, !dbg !19
  %4 = and i32 %3, 1073741824, !dbg !19
  store i32 %4, ptr addrspace(3) @_ZZ15lane_two_kernelE1s.0, align 4, !dbg !20, !tbaa !21
  fence syncscope("workgroup") release, !dbg !25
  tail call void @llvm.amdgcn.s.barrier(), !dbg !33
  fence syncscope("workgroup") acquire, !dbg !34
  %5 = load float, ptr addrspace(3) @_ZZ15lane_two_kernelE1s.0, align 4, !dbg !35, !tbaa !21
  %6 = zext nneg i32 %2 to i64, !dbg !36
  %7 = getelementptr inbounds nuw float, ptr addrspace(1) %0, i64 %6, !dbg !36
  store float %5, ptr addrspace(1) %7, align 4, !dbg !37, !tbaa !21
  ret void, !dbg !38
}

; Function Attrs: convergent mustprogress nocallback nofree nounwind willreturn
declare void @llvm.amdgcn.s.barrier() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x() #2

attributes #0 = { convergent mustprogress nofree norecurse nounwind willreturn "amdgpu-agpr-alloc"="0" "amdgpu-flat-work-group-size"="1,1024" "amdgpu-no-cluster-id-x" "amdgpu-no-cluster-id-y" "amdgpu-no-cluster-id-z" "amdgpu-no-completion-action" "amdgpu-no-default-queue" "amdgpu-no-dispatch-id" "amdgpu-no-dispatch-ptr" "amdgpu-no-flat-scratch-init" "amdgpu-no-heap-ptr" "amdgpu-no-hostcall-ptr" "amdgpu-no-implicitarg-ptr" "amdgpu-no-lds-kernel-id" "amdgpu-no-multigrid-sync-arg" "amdgpu-no-queue-ptr" "amdgpu-no-workgroup-id-x" "amdgpu-no-workgroup-id-y" "amdgpu-no-workgroup-id-z" "amdgpu-no-workitem-id-x" "amdgpu-no-workitem-id-y" "amdgpu-no-workitem-id-z" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "target-cpu"="gfx906" "target-features"="+16-bit-insts,+ci-insts,+dl-insts,+dot1-insts,+dot10-insts,+dot2-insts,+dot7-insts,+dpp,+gfx8-insts,+gfx9-insts,+s-memrealtime,+s-memtime-inst,+wavefrontsize64" "uniform-work-group-size"="true" }
attributes #1 = { convergent mustprogress nocallback nofree nounwind willreturn }
attributes #2 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!opencl.ocl.version = !{!9}

!0 = distinct !DICompileUnit(language: DW_LANG_C_plus_plus_14, file: !1, producer: "AMD clang version 22.0.0git (https://github.com/RadeonOpenCompute/llvm-project roc-7.2.0 26014 7b800a19466229b8479a78de19143dc33c3ab9b5)", isOptimized: true, runtimeVersion: 0, emissionKind: LineTablesOnly, splitDebugInlining: false, nameTableKind: None)
!1 = !DIFile(filename: "lane_two.hip", directory: "/tmp", checksumkind: CSK_MD5, checksum: "7f88bece1c68856b8f1f3397d4c7e52b")
!2 = !{i32 1, !"amdhsa_code_object_version", i32 600}
!3 = !{i32 1, !"amdgpu_printf_kind", !"hostcall"}
!4 = !{i32 7, !"Dwarf Version", i32 5}
!5 = !{i32 2, !"Debug Info Version", i32 3}
!6 = !{i32 1, !"wchar_size", i32 4}
!7 = !{i32 8, !"PIC Level", i32 2}
!8 = !{!"AMD clang version 22.0.0git (https://github.com/RadeonOpenCompute/llvm-project roc-7.2.0 26014 7b800a19466229b8479a78de19143dc33c3ab9b5)"}
!9 = !{i32 2, i32 0}
!10 = distinct !DISubprogram(name: "lane_two_kernel", scope: !1, file: !1, line: 5, type: !11, scopeLine: 5, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!11 = !DISubroutineType(types: !12)
!12 = !{}
!13 = !DILocation(line: 254, column: 59, scope: !14, inlinedAt: !16)
!14 = distinct !DISubprogram(name: "__hip_get_thread_idx_x", scope: !15, file: !15, line: 254, type: !11, scopeLine: 254, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!15 = !DIFile(filename: "/opt/rocm72/lib/llvm/bin/../../../include/hip/amd_detail/amd_hip_runtime.h", directory: "", checksumkind: CSK_MD5, checksum: "f3ac153f6fbc746611d9adb666a6ab03")
!16 = distinct !DILocation(line: 278, column: 3, scope: !17, inlinedAt: !18)
!17 = distinct !DISubprogram(name: "__get_x", scope: !15, file: !15, line: 278, type: !11, scopeLine: 278, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!18 = distinct !DILocation(line: 7, column: 17, scope: !10)
!19 = !DILocation(line: 9, column: 45, scope: !10)
!20 = !DILocation(line: 10, column: 8, scope: !10)
!21 = !{!22, !22, i64 0}
!22 = !{!"float", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !DILocation(line: 691, column: 5, scope: !26, inlinedAt: !28)
!26 = distinct !DISubprogram(name: "__work_group_barrier", scope: !27, file: !27, line: 689, type: !11, scopeLine: 689, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!27 = !DIFile(filename: "/opt/rocm72/lib/llvm/bin/../../../include/hip/amd_detail/amd_device_functions.h", directory: "", checksumkind: CSK_MD5, checksum: "1a8b7178a036d604cccb3d2554abd5c3")
!28 = distinct !DILocation(line: 707, column: 50, scope: !29, inlinedAt: !30)
!29 = distinct !DISubprogram(name: "__barrier", scope: !27, file: !27, line: 707, type: !11, scopeLine: 707, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!30 = distinct !DILocation(line: 714, column: 3, scope: !31, inlinedAt: !32)
!31 = distinct !DISubprogram(name: "__syncthreads", scope: !27, file: !27, line: 712, type: !11, scopeLine: 713, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!32 = distinct !DILocation(line: 11, column: 3, scope: !10)
!33 = !DILocation(line: 692, column: 5, scope: !26, inlinedAt: !28)
!34 = !DILocation(line: 693, column: 5, scope: !26, inlinedAt: !28)
!35 = !DILocation(line: 12, column: 12, scope: !10)
!36 = !DILocation(line: 12, column: 3, scope: !10)
!37 = !DILocation(line: 12, column: 10, scope: !10)
!38 = !DILocation(line: 13, column: 1, scope: !10)
