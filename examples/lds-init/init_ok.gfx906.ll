; ModuleID = '/tmp/init_ok.hip'
source_filename = "/tmp/init_ok.hip"
target datalayout = "e-p:64:64-p1:64:64-p2:32:32-p3:32:32-p4:64:64-p5:32:32-p6:32:32-p7:160:256:256:32-p8:128:128:128:48-p9:192:256:256:32-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-v2048:2048-n32:64-S32-A5-G1-ni:7:8:9"
target triple = "amdgcn-amd-amdhsa"

@_ZZ13reduce_kernelE1s = internal unnamed_addr addrspace(3) global [64 x float] undef, align 16
@__hip_cuid_68930acd05ad9183 = addrspace(1) global i8 0
@llvm.compiler.used = appending addrspace(1) global [1 x ptr] [ptr addrspacecast (ptr addrspace(1) @__hip_cuid_68930acd05ad9183 to ptr)], section "llvm.metadata"

; Function Attrs: convergent mustprogress nofree norecurse nounwind willreturn
define protected amdgpu_kernel void @reduce_kernel(ptr addrspace(1) noundef writeonly captures(none) %0, ptr addrspace(1) noundef readonly captures(none) %1, i32 noundef %2) local_unnamed_addr #0 !dbg !10 {
  %4 = tail call noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x(), !dbg !14
  %5 = tail call noundef i32 @llvm.amdgcn.workgroup.id.x(), !dbg !20
  %6 = shl i32 %5, 6, !dbg !25
  %7 = add i32 %6, %4, !dbg !26
  %8 = icmp slt i32 %7, %2, !dbg !27
  br i1 %8, label %9, label %13, !dbg !28

9:                                                ; preds = %3
  %10 = sext i32 %7 to i64
  %11 = getelementptr inbounds float, ptr addrspace(1) %1, i64 %10
  %12 = load float, ptr addrspace(1) %11, align 4, !dbg !29, !tbaa !30
  br label %13, !dbg !28

13:                                               ; preds = %3, %9
  %14 = phi contract float [ %12, %9 ], [ 0.000000e+00, %3 ], !dbg !28
  %15 = getelementptr inbounds nuw float, ptr addrspace(3) @_ZZ13reduce_kernelE1s, i32 %4, !dbg !34
  store float %14, ptr addrspace(3) %15, align 4, !dbg !35, !tbaa !30
  fence syncscope("workgroup") release, !dbg !36
  tail call void @llvm.amdgcn.s.barrier(), !dbg !44
  fence syncscope("workgroup") acquire, !dbg !45
  %16 = icmp samesign ult i32 %4, 32, !dbg !46
  br i1 %16, label %17, label %22, !dbg !46

17:                                               ; preds = %13
  %18 = getelementptr inbounds nuw i8, ptr addrspace(3) %15, i32 128
  %19 = load float, ptr addrspace(3) %18, align 4, !dbg !47, !tbaa !30
  %20 = load float, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  %21 = fadd contract float %19, %20, !dbg !48
  store float %21, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  br label %22, !dbg !49

22:                                               ; preds = %17, %13
  fence syncscope("workgroup") release, !dbg !50
  tail call void @llvm.amdgcn.s.barrier(), !dbg !54
  fence syncscope("workgroup") acquire, !dbg !55
  %23 = icmp samesign ult i32 %4, 16, !dbg !46
  br i1 %23, label %24, label %29, !dbg !46

24:                                               ; preds = %22
  %25 = getelementptr inbounds nuw i8, ptr addrspace(3) %15, i32 64
  %26 = load float, ptr addrspace(3) %25, align 4, !dbg !47, !tbaa !30
  %27 = load float, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  %28 = fadd contract float %26, %27, !dbg !48
  store float %28, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  br label %29, !dbg !49

29:                                               ; preds = %24, %22
  fence syncscope("workgroup") release, !dbg !50
  tail call void @llvm.amdgcn.s.barrier(), !dbg !54
  fence syncscope("workgroup") acquire, !dbg !55
  %30 = icmp samesign ult i32 %4, 8, !dbg !46
  br i1 %30, label %31, label %36, !dbg !46

31:                                               ; preds = %29
  %32 = getelementptr inbounds nuw i8, ptr addrspace(3) %15, i32 32
  %33 = load float, ptr addrspace(3) %32, align 4, !dbg !47, !tbaa !30
  %34 = load float, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  %35 = fadd contract float %33, %34, !dbg !48
  store float %35, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  br label %36, !dbg !49

36:                                               ; preds = %31, %29
  fence syncscope("workgroup") release, !dbg !50
  tail call void @llvm.amdgcn.s.barrier(), !dbg !54
  fence syncscope("workgroup") acquire, !dbg !55
  %37 = icmp samesign ult i32 %4, 4, !dbg !46
  br i1 %37, label %38, label %43, !dbg !46

38:                                               ; preds = %36
  %39 = getelementptr inbounds nuw i8, ptr addrspace(3) %15, i32 16
  %40 = load float, ptr addrspace(3) %39, align 4, !dbg !47, !tbaa !30
  %41 = load float, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  %42 = fadd contract float %40, %41, !dbg !48
  store float %42, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  br label %43, !dbg !49

43:                                               ; preds = %38, %36
  fence syncscope("workgroup") release, !dbg !50
  tail call void @llvm.amdgcn.s.barrier(), !dbg !54
  fence syncscope("workgroup") acquire, !dbg !55
  %44 = icmp samesign ult i32 %4, 2, !dbg !46
  br i1 %44, label %45, label %50, !dbg !46

45:                                               ; preds = %43
  %46 = getelementptr inbounds nuw i8, ptr addrspace(3) %15, i32 8
  %47 = load float, ptr addrspace(3) %46, align 4, !dbg !47, !tbaa !30
  %48 = load float, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  %49 = fadd contract float %47, %48, !dbg !48
  store float %49, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  br label %50, !dbg !49

50:                                               ; preds = %45, %43
  fence syncscope("workgroup") release, !dbg !50
  tail call void @llvm.amdgcn.s.barrier(), !dbg !54
  fence syncscope("workgroup") acquire, !dbg !55
  %51 = icmp eq i32 %4, 0, !dbg !46
  br i1 %51, label %52, label %57, !dbg !46

52:                                               ; preds = %50
  %53 = load <2 x float>, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  %54 = extractelement <2 x float> %53, i64 0, !dbg !48
  %55 = extractelement <2 x float> %53, i64 1, !dbg !48
  %56 = fadd contract float %55, %54, !dbg !48
  store float %56, ptr addrspace(3) %15, align 4, !dbg !48, !tbaa !30
  br label %57, !dbg !49

57:                                               ; preds = %52, %50
  fence syncscope("workgroup") release, !dbg !50
  tail call void @llvm.amdgcn.s.barrier(), !dbg !54
  fence syncscope("workgroup") acquire, !dbg !55
  %58 = icmp eq i32 %4, 0, !dbg !56
  br i1 %58, label %59, label %63, !dbg !56

59:                                               ; preds = %57
  %60 = zext i32 %5 to i64
  %61 = getelementptr inbounds nuw float, ptr addrspace(1) %0, i64 %60
  %62 = load float, ptr addrspace(3) @_ZZ13reduce_kernelE1s, align 16, !dbg !57, !tbaa !30
  store float %62, ptr addrspace(1) %61, align 4, !dbg !58, !tbaa !30
  br label %63, !dbg !59

63:                                               ; preds = %59, %57
  ret void, !dbg !60
}

; Function Attrs: convergent mustprogress nocallback nofree nounwind willreturn
declare void @llvm.amdgcn.s.barrier() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef range(i32 0, 1024) i32 @llvm.amdgcn.workitem.id.x() #2

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare noundef i32 @llvm.amdgcn.workgroup.id.x() #2

attributes #0 = { convergent mustprogress nofree norecurse nounwind willreturn "amdgpu-agpr-alloc"="0" "amdgpu-flat-work-group-size"="1,1024" "amdgpu-no-cluster-id-x" "amdgpu-no-cluster-id-y" "amdgpu-no-cluster-id-z" "amdgpu-no-completion-action" "amdgpu-no-default-queue" "amdgpu-no-dispatch-id" "amdgpu-no-dispatch-ptr" "amdgpu-no-flat-scratch-init" "amdgpu-no-heap-ptr" "amdgpu-no-hostcall-ptr" "amdgpu-no-implicitarg-ptr" "amdgpu-no-lds-kernel-id" "amdgpu-no-multigrid-sync-arg" "amdgpu-no-queue-ptr" "amdgpu-no-workgroup-id-x" "amdgpu-no-workgroup-id-y" "amdgpu-no-workgroup-id-z" "amdgpu-no-workitem-id-x" "amdgpu-no-workitem-id-y" "amdgpu-no-workitem-id-z" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "target-cpu"="gfx906" "target-features"="+16-bit-insts,+ci-insts,+dl-insts,+dot1-insts,+dot10-insts,+dot2-insts,+dot7-insts,+dpp,+gfx8-insts,+gfx9-insts,+s-memrealtime,+s-memtime-inst,+wavefrontsize64" "uniform-work-group-size"="true" }
attributes #1 = { convergent mustprogress nocallback nofree nounwind willreturn }
attributes #2 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!opencl.ocl.version = !{!9}

!0 = distinct !DICompileUnit(language: DW_LANG_C_plus_plus_14, file: !1, producer: "AMD clang version 22.0.0git (https://github.com/RadeonOpenCompute/llvm-project roc-7.2.0 26014 7b800a19466229b8479a78de19143dc33c3ab9b5)", isOptimized: true, runtimeVersion: 0, emissionKind: LineTablesOnly, splitDebugInlining: false, nameTableKind: None)
!1 = !DIFile(filename: "/tmp/init_ok.hip", directory: "/tmp", checksumkind: CSK_MD5, checksum: "c86d427cce9e82979e6fc423bbea3a0f")
!2 = !{i32 1, !"amdhsa_code_object_version", i32 600}
!3 = !{i32 1, !"amdgpu_printf_kind", !"hostcall"}
!4 = !{i32 7, !"Dwarf Version", i32 5}
!5 = !{i32 2, !"Debug Info Version", i32 3}
!6 = !{i32 1, !"wchar_size", i32 4}
!7 = !{i32 8, !"PIC Level", i32 2}
!8 = !{!"AMD clang version 22.0.0git (https://github.com/RadeonOpenCompute/llvm-project roc-7.2.0 26014 7b800a19466229b8479a78de19143dc33c3ab9b5)"}
!9 = !{i32 2, i32 0}
!10 = distinct !DISubprogram(name: "reduce_kernel", scope: !11, file: !11, line: 6, type: !12, scopeLine: 6, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!11 = !DIFile(filename: "init_ok.hip", directory: "/tmp", checksumkind: CSK_MD5, checksum: "c86d427cce9e82979e6fc423bbea3a0f")
!12 = !DISubroutineType(types: !13)
!13 = !{}
!14 = !DILocation(line: 254, column: 59, scope: !15, inlinedAt: !17)
!15 = distinct !DISubprogram(name: "__hip_get_thread_idx_x", scope: !16, file: !16, line: 254, type: !12, scopeLine: 254, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!16 = !DIFile(filename: "/opt/rocm72/lib/llvm/bin/../../../include/hip/amd_detail/amd_hip_runtime.h", directory: "", checksumkind: CSK_MD5, checksum: "f3ac153f6fbc746611d9adb666a6ab03")
!17 = distinct !DILocation(line: 278, column: 3, scope: !18, inlinedAt: !19)
!18 = distinct !DISubprogram(name: "__get_x", scope: !16, file: !16, line: 278, type: !12, scopeLine: 278, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!19 = distinct !DILocation(line: 8, column: 11, scope: !10)
!20 = !DILocation(line: 259, column: 58, scope: !21, inlinedAt: !22)
!21 = distinct !DISubprogram(name: "__hip_get_block_idx_x", scope: !16, file: !16, line: 259, type: !12, scopeLine: 259, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!22 = distinct !DILocation(line: 287, column: 3, scope: !23, inlinedAt: !24)
!23 = distinct !DISubprogram(name: "__get_x", scope: !16, file: !16, line: 287, type: !12, scopeLine: 287, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!24 = distinct !DILocation(line: 9, column: 11, scope: !10)
!25 = !DILocation(line: 9, column: 22, scope: !10)
!26 = !DILocation(line: 9, column: 27, scope: !10)
!27 = !DILocation(line: 10, column: 13, scope: !10)
!28 = !DILocation(line: 10, column: 10, scope: !10)
!29 = !DILocation(line: 10, column: 20, scope: !10)
!30 = !{!31, !31, i64 0}
!31 = !{!"float", !32, i64 0}
!32 = !{!"omnipotent char", !33, i64 0}
!33 = !{!"Simple C++ TBAA"}
!34 = !DILocation(line: 10, column: 3, scope: !10)
!35 = !DILocation(line: 10, column: 8, scope: !10)
!36 = !DILocation(line: 691, column: 5, scope: !37, inlinedAt: !39)
!37 = distinct !DISubprogram(name: "__work_group_barrier", scope: !38, file: !38, line: 689, type: !12, scopeLine: 689, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!38 = !DIFile(filename: "/opt/rocm72/lib/llvm/bin/../../../include/hip/amd_detail/amd_device_functions.h", directory: "", checksumkind: CSK_MD5, checksum: "1a8b7178a036d604cccb3d2554abd5c3")
!39 = distinct !DILocation(line: 707, column: 50, scope: !40, inlinedAt: !41)
!40 = distinct !DISubprogram(name: "__barrier", scope: !38, file: !38, line: 707, type: !12, scopeLine: 707, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagLocalToUnit | DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!41 = distinct !DILocation(line: 714, column: 3, scope: !42, inlinedAt: !43)
!42 = distinct !DISubprogram(name: "__syncthreads", scope: !38, file: !38, line: 712, type: !12, scopeLine: 713, flags: DIFlagPrototyped | DIFlagAllCallsDescribed, spFlags: DISPFlagDefinition | DISPFlagOptimized, unit: !0)
!43 = distinct !DILocation(line: 11, column: 3, scope: !10)
!44 = !DILocation(line: 692, column: 5, scope: !37, inlinedAt: !39)
!45 = !DILocation(line: 693, column: 5, scope: !37, inlinedAt: !39)
!46 = !DILocation(line: 13, column: 11, scope: !10)
!47 = !DILocation(line: 13, column: 24, scope: !10)
!48 = !DILocation(line: 13, column: 21, scope: !10)
!49 = !DILocation(line: 13, column: 16, scope: !10)
!50 = !DILocation(line: 691, column: 5, scope: !37, inlinedAt: !51)
!51 = distinct !DILocation(line: 707, column: 50, scope: !40, inlinedAt: !52)
!52 = distinct !DILocation(line: 714, column: 3, scope: !42, inlinedAt: !53)
!53 = distinct !DILocation(line: 14, column: 5, scope: !10)
!54 = !DILocation(line: 692, column: 5, scope: !37, inlinedAt: !51)
!55 = !DILocation(line: 693, column: 5, scope: !37, inlinedAt: !51)
!56 = !DILocation(line: 16, column: 9, scope: !10)
!57 = !DILocation(line: 16, column: 33, scope: !10)
!58 = !DILocation(line: 16, column: 31, scope: !10)
!59 = !DILocation(line: 16, column: 15, scope: !10)
!60 = !DILocation(line: 17, column: 1, scope: !10)
