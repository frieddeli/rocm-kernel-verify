	.amdgcn_target "amdgcn-amd-amdhsa--gfx1100"
	.amdhsa_code_object_version 6
	.text
	.protected	splitk_kernel           ; -- Begin function splitk_kernel
	.globl	splitk_kernel
	.p2align	8
	.type	splitk_kernel,@function
splitk_kernel:                          ; @splitk_kernel
.Lfunc_begin0:
	.file	0 "/src" "splitk.hip" md5 0xcc2b6bb69642d9118acfa530b0186b4f
	.cfi_sections .debug_frame
	.cfi_startproc
; %bb.0:
	.cfi_escape 0x0f, 0x04, 0x30, 0x36, 0xe9, 0x02 ; 
	.cfi_undefined 16
	.file	1 "/opt/rocm/include/hip/amd_detail" "amd_hip_runtime.h" md5 0xda213974337df0a3fba41fb9a733e8f4
	.loc	1 254 58 prologue_end           ; /opt/rocm/include/hip/amd_detail/amd_hip_runtime.h:254:58 @[ /opt/rocm/include/hip/amd_detail/amd_hip_runtime.h:282:27 @[ splitk.hip:25:22 ] ]
	s_clause 0x3
	s_load_b32 s3, s[0:1], 0x30
	s_load_b128 s[4:7], s[0:1], 0x18
	s_load_b128 s[8:11], s[0:1], 0x0
	s_load_b64 s[16:17], s[0:1], 0x10
	v_dual_mov_b32 v37, 0 :: v_dual_lshlrev_b32 v42, 2, v0
.Ltmp0:
	.loc	0 37 24                         ; splitk.hip:37:24
	v_lshrrev_b32_e32 v1, 2, v0
	v_dual_mov_b32 v39, 0 :: v_dual_mov_b32 v38, 0
	v_dual_mov_b32 v35, 0 :: v_dual_mov_b32 v34, 0
	v_dual_mov_b32 v31, 0 :: v_dual_mov_b32 v30, 0
	v_dual_mov_b32 v27, 0 :: v_dual_mov_b32 v26, 0
	v_dual_mov_b32 v33, 0 :: v_dual_and_b32 v40, 60, v1
	v_dual_mov_b32 v36, 0 :: v_dual_and_b32 v41, 60, v42
	v_dual_mov_b32 v29, 0 :: v_dual_mov_b32 v32, 0
	.loc	0 29 33                         ; splitk.hip:29:33
	s_waitcnt lgkmcnt(0)
	s_mul_i32 s7, s3, s15
	v_dual_mov_b32 v25, 0 :: v_dual_mov_b32 v28, 0
	.loc	0 30 34                         ; splitk.hip:30:34
	s_add_i32 s3, s7, s3
	v_mov_b32_e32 v24, 0
	s_lshl_b32 s3, s3, 5
	.loc	0 29 42                         ; splitk.hip:29:42
	s_lshl_b32 s7, s7, 5
.Ltmp1:
	.file	2 "/opt/rocm/core-7.14/lib/llvm/lib/clang/23/include" "__clang_hip_math.h" md5 0x036a896c80a276b79275b247e57f4652
	.loc	2 1334 10                       ; /opt/rocm/core-7.14/lib/llvm/lib/clang/23/include/__clang_hip_math.h:1334:10 @[ splitk.hip:30:22 ]
	s_min_i32 s12, s6, s3
.Ltmp2:
	.loc	0 25 33                         ; splitk.hip:25:33
	s_lshl_b32 s2, s14, 6
	.loc	0 26 33                         ; splitk.hip:26:33
	s_lshl_b32 s3, s13, 6
	.loc	0 49 26                         ; splitk.hip:49:26
	s_cmp_ge_i32 s7, s12
	.loc	0 49 5 is_stmt 0                ; splitk.hip:49:5
	s_cbranch_scc1 .LBB0_7
; %bb.1:
	v_lshrrev_b32_e32 v2, 5, v0
	v_dual_mov_b32 v24, 0 :: v_dual_and_b32 v43, 31, v0
	v_dual_mov_b32 v25, 0 :: v_dual_lshlrev_b32 v44, 7, v40
	v_lshl_or_b32 v45, v1, 7, 0x180
	.loc	0 62 59 is_stmt 1               ; splitk.hip:62:59
	v_lshl_or_b32 v46, v41, 7, 0x2000
	.loc	0 49 5                          ; splitk.hip:49:5
	v_or_b32_e32 v47, 0xffffff00, v0
	v_dual_mov_b32 v29, 0 :: v_dual_add_nc_u32 v48, s2, v2
	v_dual_mov_b32 v28, 0 :: v_dual_add_nc_u32 v49, s3, v2
	v_dual_mov_b32 v32, 0 :: v_dual_mov_b32 v33, 0
	v_dual_mov_b32 v36, 0 :: v_dual_mov_b32 v37, 0
	v_dual_mov_b32 v26, 0 :: v_dual_mov_b32 v27, 0
	v_dual_mov_b32 v30, 0 :: v_dual_mov_b32 v31, 0
	v_dual_mov_b32 v34, 0 :: v_dual_mov_b32 v35, 0
	v_dual_mov_b32 v38, 0 :: v_dual_mov_b32 v39, 0
.LBB0_2:                                ; =>This Loop Header: Depth=1
                                        ;     Child Loop BB0_3 Depth 2
                                        ;     Child Loop BB0_5 Depth 2
	.loc	0 0 5 is_stmt 0                 ; splitk.hip:0:5
	v_or_b32_e32 v0, s7, v43
	v_dual_mov_b32 v2, v42 :: v_dual_mov_b32 v3, v48
	v_mov_b32_e32 v6, v47
	s_mov_b32 s13, 0
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_ashrrev_i32_e32 v1, 31, v0
	.loc	0 50 9 is_stmt 1                ; splitk.hip:50:9
	v_lshlrev_b64 v[0:1], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, vcc_lo, s8, v0
	v_add_co_ci_u32_e64 v5, null, s9, v1, vcc_lo
	.loc	0 0 9 is_stmt 0                 ; :0:9
.Ltmp3:
	.p2align	6
.LBB0_3:                                ;   Parent Loop BB0_2 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	.loc	0 51 51 is_stmt 1               ; splitk.hip:51:51
	v_mad_i64_i32 v[7:8], null, v3, s6, 0
	.loc	0 50 29                         ; splitk.hip:50:29
	v_add_nc_u32_e32 v6, 0x100, v6
	v_add_nc_u32_e32 v3, 8, v3
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_1)
	.loc	0 51 21                         ; splitk.hip:51:21
	v_lshlrev_b64 v[7:8], 2, v[7:8]
	v_add_co_u32 v7, vcc_lo, v4, v7
	s_delay_alu instid0(VALU_DEP_1)
	v_add_co_ci_u32_e64 v8, null, v5, v8, vcc_lo
	.loc	0 50 29                         ; splitk.hip:50:29
	v_cmp_lt_u32_e32 vcc_lo, 0x6ff, v6
	.loc	0 51 21                         ; splitk.hip:51:21
	global_load_b32 v7, v[7:8], off
	.loc	0 50 9                          ; splitk.hip:50:9
	s_or_b32 s13, vcc_lo, s13
	.loc	0 51 19                         ; splitk.hip:51:19
	s_waitcnt vmcnt(0)
	ds_store_b32 v2, v7
	.loc	0 50 29                         ; splitk.hip:50:29
	v_add_nc_u32_e32 v2, 0x400, v2
	.loc	0 50 9 is_stmt 0                ; splitk.hip:50:9
	s_and_not1_b32 exec_lo, exec_lo, s13
	s_cbranch_execnz .LBB0_3
; %bb.4:                                ;   in Loop: Header=BB0_2 Depth=1
	.loc	0 0 9                           ; splitk.hip:0:9
	s_or_b32 exec_lo, exec_lo, s13
	.loc	0 53 9 is_stmt 1                ; splitk.hip:53:9
	v_add_co_u32 v0, vcc_lo, s10, v0
	s_delay_alu instid0(VALU_DEP_1)
	v_add_co_ci_u32_e64 v1, null, s11, v1, vcc_lo
	v_dual_mov_b32 v2, v42 :: v_dual_mov_b32 v3, v49
	v_mov_b32_e32 v4, v47
	s_mov_b32 s13, 0
	.loc	0 0 9 is_stmt 0                 ; :0:9
.Ltmp4:
	.p2align	6
.LBB0_5:                                ;   Parent Loop BB0_2 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_2)
	.loc	0 54 51 is_stmt 1               ; splitk.hip:54:51
	v_mad_i64_i32 v[5:6], null, v3, s6, 0
	.loc	0 53 29                         ; splitk.hip:53:29
	v_add_nc_u32_e32 v4, 0x100, v4
	v_add_nc_u32_e32 v3, 8, v3
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_1)
	.loc	0 54 21                         ; splitk.hip:54:21
	v_lshlrev_b64 v[5:6], 2, v[5:6]
	v_add_co_u32 v5, vcc_lo, v0, v5
	s_delay_alu instid0(VALU_DEP_1)
	v_add_co_ci_u32_e64 v6, null, v1, v6, vcc_lo
	.loc	0 53 29                         ; splitk.hip:53:29
	v_cmp_lt_u32_e32 vcc_lo, 0x6ff, v4
	.loc	0 54 21                         ; splitk.hip:54:21
	global_load_b32 v5, v[5:6], off
	.loc	0 53 9                          ; splitk.hip:53:9
	s_or_b32 s13, vcc_lo, s13
	.loc	0 54 19                         ; splitk.hip:54:19
	s_waitcnt vmcnt(0)
	ds_store_b32 v2, v5 offset:8192
	.loc	0 53 29                         ; splitk.hip:53:29
	v_add_nc_u32_e32 v2, 0x400, v2
	.loc	0 53 9 is_stmt 0                ; splitk.hip:53:9
	s_and_not1_b32 exec_lo, exec_lo, s13
	s_cbranch_execnz .LBB0_5
; %bb.6:                                ;   in Loop: Header=BB0_2 Depth=1
	.loc	0 0 9                           ; splitk.hip:0:9
	s_or_b32 exec_lo, exec_lo, s13
.Ltmp5:
	.file	3 "/opt/rocm/include/hip/amd_detail" "amd_device_functions.h" md5 0x744446047fcba696544ecae8f44800c2
	.loc	3 677 5 is_stmt 1               ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:677:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:56:9 ] ] ]
	s_waitcnt lgkmcnt(0)
	.loc	3 678 5                         ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:678:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:56:9 ] ] ]
	s_barrier
	.loc	3 679 5                         ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:679:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:56:9 ] ] ]
	buffer_gl0_inv
.Ltmp6:
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[66:69], v46 offset:128
	ds_load_b128 v[70:73], v46 offset:256
	ds_load_b128 v[78:81], v44 offset:128
	ds_load_b128 v[82:85], v44 offset:256
	ds_load_b128 v[86:89], v45
	ds_load_b128 v[90:93], v45 offset:16
	ds_load_b128 v[20:23], v45 offset:32
	ds_load_b128 v[8:11], v45 offset:48
	ds_load_b128 v[50:53], v44
	ds_load_b128 v[54:57], v44 offset:16
	ds_load_b128 v[16:19], v44 offset:32
	ds_load_b128 v[4:7], v44 offset:48
	ds_load_b128 v[58:61], v46
	ds_load_b128 v[62:65], v46 offset:16
	ds_load_b128 v[12:15], v46 offset:32
	ds_load_b128 v[0:3], v46 offset:48
	ds_load_b128 v[74:77], v46 offset:384
	.loc	0 49 36                         ; splitk.hip:49:36
	s_add_i32 s7, s7, 32
	s_delay_alu instid0(SALU_CYCLE_1)
	.loc	0 49 26 is_stmt 0               ; splitk.hip:49:26
	s_cmp_ge_i32 s7, s12
	.loc	0 62 31 is_stmt 1               ; splitk.hip:62:31
	s_waitcnt lgkmcnt(12)
	v_fmac_f32_e32 v32, v86, v66
	v_fmac_f32_e32 v34, v78, v66
	s_waitcnt lgkmcnt(8)
	v_fmac_f32_e32 v35, v50, v66
	v_fmac_f32_e32 v33, v82, v66
	v_fmac_f32_e32 v30, v78, v70
	v_fmac_f32_e32 v32, v87, v67
	v_fmac_f32_e32 v34, v79, v67
	v_fmac_f32_e32 v35, v51, v67
	v_fmac_f32_e32 v33, v83, v67
	v_dual_fmac_f32 v31, v50, v70 :: v_dual_fmac_f32 v30, v79, v71
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v34, v80, v68
	v_fmac_f32_e32 v35, v52, v68
	v_fmac_f32_e32 v32, v88, v68
	v_dual_fmac_f32 v33, v84, v68 :: v_dual_fmac_f32 v28, v86, v70
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v29, v82, v70 :: v_dual_fmac_f32 v34, v81, v69
	v_fmac_f32_e32 v35, v53, v69
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v32, v89, v69
	v_fmac_f32_e32 v33, v85, v69
	.loc	0 62 59 is_stmt 0               ; splitk.hip:62:59
	ds_load_b128 v[66:69], v46 offset:400
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v26, v78, v74
	v_fmac_f32_e32 v27, v50, v74
	v_fmac_f32_e32 v24, v86, v74
	v_fmac_f32_e32 v25, v82, v74
	v_fmac_f32_e32 v31, v51, v71
	v_fmac_f32_e32 v26, v79, v75
	v_fmac_f32_e32 v27, v51, v75
	v_fmac_f32_e32 v28, v87, v71
	v_fmac_f32_e32 v29, v83, v71
	v_fmac_f32_e32 v24, v87, v75
	v_dual_fmac_f32 v25, v83, v75 :: v_dual_fmac_f32 v30, v80, v72
	v_fmac_f32_e32 v31, v52, v72
	v_fmac_f32_e32 v26, v80, v76
	v_fmac_f32_e32 v27, v52, v76
	v_fmac_f32_e32 v28, v88, v72
	v_fmac_f32_e32 v29, v84, v72
	v_fmac_f32_e32 v24, v88, v76
	v_dual_fmac_f32 v25, v84, v76 :: v_dual_fmac_f32 v38, v78, v58
	v_fmac_f32_e32 v39, v50, v58
	v_fmac_f32_e32 v36, v86, v58
	v_dual_fmac_f32 v37, v82, v58 :: v_dual_fmac_f32 v30, v81, v73
	v_fmac_f32_e32 v31, v53, v73
	v_fmac_f32_e32 v26, v81, v77
	v_fmac_f32_e32 v27, v53, v77
	v_fmac_f32_e32 v28, v89, v73
	v_fmac_f32_e32 v29, v85, v73
	v_fmac_f32_e32 v24, v89, v77
	v_fmac_f32_e32 v25, v85, v77
	ds_load_b128 v[70:73], v44 offset:144
	ds_load_b128 v[74:77], v44 offset:272
	v_fmac_f32_e32 v38, v79, v59
	v_fmac_f32_e32 v39, v51, v59
	v_fmac_f32_e32 v36, v87, v59
	s_waitcnt lgkmcnt(2)
	v_dual_fmac_f32 v37, v83, v59 :: v_dual_fmac_f32 v24, v90, v66
	v_fmac_f32_e32 v38, v80, v60
	v_fmac_f32_e32 v39, v52, v60
	v_fmac_f32_e32 v36, v88, v60
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v37, v84, v60 :: v_dual_fmac_f32 v24, v91, v67
	v_fmac_f32_e32 v38, v81, v61
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v39, v53, v61
	v_fmac_f32_e32 v36, v89, v61
	s_delay_alu instid0(VALU_DEP_4)
	v_dual_fmac_f32 v37, v85, v61 :: v_dual_fmac_f32 v24, v92, v68
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[50:53], v46 offset:144
	ds_load_b128 v[58:61], v46 offset:272
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v36, v90, v62
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v38, v70, v62
	v_fmac_f32_e32 v39, v54, v62
	v_fmac_f32_e32 v26, v70, v66
	v_fmac_f32_e32 v27, v54, v66
	s_waitcnt lgkmcnt(2)
	v_dual_fmac_f32 v37, v74, v62 :: v_dual_fmac_f32 v36, v91, v63
	v_dual_fmac_f32 v25, v74, v66 :: v_dual_fmac_f32 v38, v71, v63
	v_fmac_f32_e32 v39, v55, v63
	v_fmac_f32_e32 v26, v71, v67
	v_fmac_f32_e32 v27, v55, v67
	v_fmac_f32_e32 v37, v75, v63
	v_dual_fmac_f32 v25, v75, v67 :: v_dual_fmac_f32 v38, v72, v64
	v_fmac_f32_e32 v39, v56, v64
	v_fmac_f32_e32 v26, v72, v68
	v_fmac_f32_e32 v27, v56, v68
	s_delay_alu instid0(VALU_DEP_4)
	v_dual_fmac_f32 v25, v76, v68 :: v_dual_fmac_f32 v24, v93, v69
	v_fmac_f32_e32 v36, v92, v64
	v_dual_fmac_f32 v37, v76, v64 :: v_dual_fmac_f32 v38, v73, v65
	v_fmac_f32_e32 v39, v57, v65
	v_fmac_f32_e32 v26, v73, v69
	v_fmac_f32_e32 v27, v57, v69
	v_fmac_f32_e32 v25, v77, v69
	v_fmac_f32_e32 v36, v93, v65
	v_fmac_f32_e32 v37, v77, v65
	ds_load_b128 v[62:65], v44 offset:160
	ds_load_b128 v[66:69], v44 offset:288
	v_fmac_f32_e32 v39, v16, v12
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_dual_fmac_f32 v36, v20, v12 :: v_dual_fmac_f32 v39, v17, v13
	v_dual_fmac_f32 v36, v21, v13 :: v_dual_fmac_f32 v39, v18, v14
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_dual_fmac_f32 v36, v22, v14 :: v_dual_fmac_f32 v39, v19, v15
	v_fmac_f32_e32 v36, v23, v15
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v38, v62, v12
	s_waitcnt lgkmcnt(0)
	v_fmac_f32_e32 v37, v66, v12
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_dual_fmac_f32 v39, v4, v0 :: v_dual_fmac_f32 v38, v63, v13
	v_fmac_f32_e32 v37, v67, v13
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_dual_fmac_f32 v39, v5, v1 :: v_dual_fmac_f32 v38, v64, v14
	v_fmac_f32_e32 v37, v68, v14
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_dual_fmac_f32 v39, v6, v2 :: v_dual_fmac_f32 v38, v65, v15
	v_fmac_f32_e32 v37, v69, v15
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[12:15], v46 offset:176
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v34, v70, v50
	v_fmac_f32_e32 v35, v54, v50
	v_fmac_f32_e32 v32, v90, v50
	v_fmac_f32_e32 v33, v74, v50
	v_fmac_f32_e32 v39, v7, v3
	v_fmac_f32_e32 v34, v71, v51
	v_fmac_f32_e32 v35, v55, v51
	v_fmac_f32_e32 v32, v91, v51
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v33, v75, v51 :: v_dual_fmac_f32 v34, v72, v52
	v_fmac_f32_e32 v35, v56, v52
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v32, v92, v52
	v_dual_fmac_f32 v33, v76, v52 :: v_dual_fmac_f32 v34, v73, v53
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v35, v57, v53
	v_fmac_f32_e32 v32, v93, v53
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_4) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v33, v77, v53
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[50:53], v46 offset:160
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v30, v70, v58
	v_fmac_f32_e32 v31, v54, v58
	v_fmac_f32_e32 v28, v90, v58
	v_dual_fmac_f32 v29, v74, v58 :: v_dual_fmac_f32 v30, v71, v59
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v31, v55, v59
	v_fmac_f32_e32 v28, v91, v59
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v29, v75, v59 :: v_dual_fmac_f32 v30, v72, v60
	v_fmac_f32_e32 v31, v56, v60
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v28, v92, v60
	v_dual_fmac_f32 v29, v76, v60 :: v_dual_fmac_f32 v30, v73, v61
	s_delay_alu instid0(VALU_DEP_3)
	v_fmac_f32_e32 v31, v57, v61
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[54:57], v46 offset:288
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v28, v93, v61
	v_fmac_f32_e32 v29, v77, v61
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[58:61], v46 offset:416
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v34, v62, v50
	v_fmac_f32_e32 v32, v20, v50
	v_fmac_f32_e32 v33, v66, v50
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v35, v16, v50 :: v_dual_fmac_f32 v34, v63, v51
	v_fmac_f32_e32 v32, v21, v51
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v33, v67, v51
	v_dual_fmac_f32 v35, v17, v51 :: v_dual_fmac_f32 v34, v64, v52
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_fmac_f32_e32 v32, v22, v52
	v_dual_fmac_f32 v35, v18, v52 :: v_dual_fmac_f32 v34, v65, v53
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v30, v62, v54
	v_fmac_f32_e32 v28, v20, v54
	v_fmac_f32_e32 v29, v66, v54
	v_fmac_f32_e32 v31, v16, v54
	v_fmac_f32_e32 v35, v19, v53
	v_fmac_f32_e32 v30, v63, v55
	s_waitcnt lgkmcnt(0)
	v_fmac_f32_e32 v26, v62, v58
	v_fmac_f32_e32 v28, v21, v55
	v_dual_fmac_f32 v24, v20, v58 :: v_dual_fmac_f32 v29, v67, v55
	v_fmac_f32_e32 v25, v66, v58
	v_fmac_f32_e32 v31, v17, v55
	v_dual_fmac_f32 v27, v16, v58 :: v_dual_fmac_f32 v26, v63, v59
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v24, v21, v59
	v_fmac_f32_e32 v25, v67, v59
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v31, v18, v56
	v_dual_fmac_f32 v27, v17, v59 :: v_dual_fmac_f32 v30, v64, v56
	v_fmac_f32_e32 v26, v64, v60
	v_dual_fmac_f32 v29, v68, v56 :: v_dual_fmac_f32 v32, v23, v53
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v27, v18, v60 :: v_dual_fmac_f32 v30, v65, v57
	v_dual_fmac_f32 v28, v22, v56 :: v_dual_fmac_f32 v31, v19, v57
	v_dual_fmac_f32 v33, v68, v52 :: v_dual_fmac_f32 v26, v65, v61
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v24, v22, v60 :: v_dual_fmac_f32 v27, v19, v61
	v_dual_fmac_f32 v25, v68, v60 :: v_dual_fmac_f32 v28, v23, v57
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v33, v69, v53
	v_fmac_f32_e32 v24, v23, v61
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[20:23], v46 offset:432
	ds_load_b128 v[50:53], v44 offset:176
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v29, v69, v57
	ds_load_b128 v[54:57], v44 offset:304
	v_fmac_f32_e32 v25, v69, v61
	v_fmac_f32_e32 v35, v4, v12
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[16:19], v46 offset:304
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v35, v5, v13
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(VALU_DEP_1)
	v_fmac_f32_e32 v35, v6, v14
	s_waitcnt lgkmcnt(2)
	v_dual_fmac_f32 v35, v7, v15 :: v_dual_fmac_f32 v34, v50, v12
	v_fmac_f32_e32 v27, v4, v20
	v_fmac_f32_e32 v26, v50, v20
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v33, v54, v12
	v_fmac_f32_e32 v38, v50, v0
	v_fmac_f32_e32 v34, v51, v13
	v_dual_fmac_f32 v32, v8, v12 :: v_dual_fmac_f32 v27, v5, v21
	v_dual_fmac_f32 v25, v54, v20 :: v_dual_fmac_f32 v26, v51, v21
	v_dual_fmac_f32 v24, v8, v20 :: v_dual_fmac_f32 v33, v55, v13
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v32, v9, v13
	v_dual_fmac_f32 v25, v55, v21 :: v_dual_fmac_f32 v34, v52, v14
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v24, v9, v21 :: v_dual_fmac_f32 v27, v6, v22
	v_fmac_f32_e32 v26, v52, v22
	v_dual_fmac_f32 v33, v56, v14 :: v_dual_fmac_f32 v34, v53, v15
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v32, v10, v14 :: v_dual_fmac_f32 v27, v7, v23
	v_dual_fmac_f32 v25, v56, v22 :: v_dual_fmac_f32 v26, v53, v23
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v24, v10, v22 :: v_dual_fmac_f32 v33, v57, v15
	v_fmac_f32_e32 v32, v11, v15
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[12:15], v46 offset:320
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v31, v4, v16 :: v_dual_fmac_f32 v38, v51, v1
	v_fmac_f32_e32 v30, v50, v16
	v_fmac_f32_e32 v37, v54, v0
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v36, v8, v0 :: v_dual_fmac_f32 v31, v5, v17
	v_dual_fmac_f32 v29, v54, v16 :: v_dual_fmac_f32 v30, v51, v17
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v28, v8, v16 :: v_dual_fmac_f32 v37, v55, v1
	v_fmac_f32_e32 v36, v9, v1
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v29, v55, v17 :: v_dual_fmac_f32 v38, v52, v2
	v_fmac_f32_e32 v28, v9, v17
	v_fmac_f32_e32 v30, v52, v18
	v_fmac_f32_e32 v31, v6, v18
	s_delay_alu instid0(VALU_DEP_4) | instskip(SKIP_1) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v37, v56, v2 :: v_dual_fmac_f32 v38, v53, v3
	v_fmac_f32_e32 v36, v10, v2
	v_fmac_f32_e32 v30, v53, v19
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v28, v10, v18 :: v_dual_fmac_f32 v37, v57, v3
	v_fmac_f32_e32 v31, v7, v19
	v_dual_fmac_f32 v29, v56, v18 :: v_dual_fmac_f32 v36, v11, v3
	ds_load_b128 v[0:3], v44 offset:64
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[4:7], v46 offset:64
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v28, v11, v19
	v_fmac_f32_e32 v24, v11, v23
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[8:11], v46 offset:192
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v25, v57, v23
	ds_load_b128 v[20:23], v44 offset:192
	ds_load_b128 v[50:53], v44 offset:320
	v_fmac_f32_e32 v29, v57, v19
	ds_load_b128 v[54:57], v45 offset:64
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[16:19], v46 offset:448
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v39, v0, v4
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v35, v0, v8
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v38, v20, v4
	v_fmac_f32_e32 v31, v0, v12
	v_dual_fmac_f32 v30, v20, v12 :: v_dual_fmac_f32 v39, v1, v5
	s_waitcnt lgkmcnt(2)
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_3) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v37, v50, v4 :: v_dual_fmac_f32 v38, v21, v5
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v36, v54, v4 :: v_dual_fmac_f32 v31, v1, v13
	v_dual_fmac_f32 v29, v50, v12 :: v_dual_fmac_f32 v30, v21, v13
	v_dual_fmac_f32 v28, v54, v12 :: v_dual_fmac_f32 v37, v51, v5
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v36, v55, v5
	v_dual_fmac_f32 v29, v51, v13 :: v_dual_fmac_f32 v38, v22, v6
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_2) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v28, v55, v13 :: v_dual_fmac_f32 v39, v2, v6
	v_fmac_f32_e32 v31, v2, v14
	v_fmac_f32_e32 v30, v22, v14
	v_fmac_f32_e32 v38, v23, v7
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v36, v56, v6 :: v_dual_fmac_f32 v39, v3, v7
	v_dual_fmac_f32 v37, v52, v6 :: v_dual_fmac_f32 v30, v23, v15
	v_dual_fmac_f32 v28, v56, v14 :: v_dual_fmac_f32 v31, v3, v15
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v29, v52, v14 :: v_dual_fmac_f32 v36, v57, v7
	v_dual_fmac_f32 v34, v20, v8 :: v_dual_fmac_f32 v37, v53, v7
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v28, v57, v15
	v_fmac_f32_e32 v29, v53, v15
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[12:15], v46 offset:336
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v27, v0, v16 :: v_dual_fmac_f32 v34, v21, v9
	v_dual_fmac_f32 v26, v20, v16 :: v_dual_fmac_f32 v35, v1, v9
	v_fmac_f32_e32 v33, v50, v8
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v32, v54, v8 :: v_dual_fmac_f32 v27, v1, v17
	v_dual_fmac_f32 v25, v50, v16 :: v_dual_fmac_f32 v26, v21, v17
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v24, v54, v16 :: v_dual_fmac_f32 v33, v51, v9
	v_fmac_f32_e32 v32, v55, v9
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v25, v51, v17 :: v_dual_fmac_f32 v34, v22, v10
	v_dual_fmac_f32 v24, v55, v17 :: v_dual_fmac_f32 v35, v2, v10
	v_fmac_f32_e32 v27, v2, v18
	v_fmac_f32_e32 v26, v22, v18
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v34, v23, v11
	v_dual_fmac_f32 v32, v56, v10 :: v_dual_fmac_f32 v35, v3, v11
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v33, v52, v10 :: v_dual_fmac_f32 v26, v23, v19
	v_dual_fmac_f32 v24, v56, v18 :: v_dual_fmac_f32 v27, v3, v19
	v_dual_fmac_f32 v25, v52, v18 :: v_dual_fmac_f32 v32, v57, v11
	ds_load_b128 v[0:3], v44 offset:80
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[4:7], v46 offset:80
	ds_load_b128 v[20:23], v44 offset:208
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v33, v53, v11
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[8:11], v46 offset:208
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v24, v57, v19
	ds_load_b128 v[54:57], v45 offset:80
	v_fmac_f32_e32 v25, v53, v19
	ds_load_b128 v[50:53], v44 offset:336
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[16:19], v46 offset:464
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v39, v0, v4
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v38, v20, v4
	v_fmac_f32_e32 v31, v0, v12
	v_fmac_f32_e32 v30, v20, v12
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v35, v0, v8
	v_fmac_f32_e32 v39, v1, v5
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v38, v21, v5 :: v_dual_fmac_f32 v37, v50, v4
	v_fmac_f32_e32 v30, v21, v13
	v_dual_fmac_f32 v36, v54, v4 :: v_dual_fmac_f32 v31, v1, v13
	v_fmac_f32_e32 v29, v50, v12
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v28, v54, v12 :: v_dual_fmac_f32 v37, v51, v5
	v_dual_fmac_f32 v36, v55, v5 :: v_dual_fmac_f32 v39, v2, v6
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v29, v51, v13 :: v_dual_fmac_f32 v38, v22, v6
	v_dual_fmac_f32 v28, v55, v13 :: v_dual_fmac_f32 v31, v2, v14
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v30, v22, v14 :: v_dual_fmac_f32 v39, v3, v7
	v_dual_fmac_f32 v37, v52, v6 :: v_dual_fmac_f32 v38, v23, v7
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v36, v56, v6 :: v_dual_fmac_f32 v31, v3, v15
	v_dual_fmac_f32 v29, v52, v14 :: v_dual_fmac_f32 v30, v23, v15
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v28, v56, v14 :: v_dual_fmac_f32 v37, v53, v7
	v_fmac_f32_e32 v34, v20, v8
	v_fmac_f32_e32 v36, v57, v7
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v29, v53, v15
	v_fmac_f32_e32 v28, v57, v15
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[12:15], v46 offset:352
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v27, v0, v16 :: v_dual_fmac_f32 v34, v21, v9
	v_dual_fmac_f32 v26, v20, v16 :: v_dual_fmac_f32 v35, v1, v9
	v_fmac_f32_e32 v33, v50, v8
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v32, v54, v8 :: v_dual_fmac_f32 v27, v1, v17
	v_dual_fmac_f32 v25, v50, v16 :: v_dual_fmac_f32 v26, v21, v17
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v24, v54, v16 :: v_dual_fmac_f32 v33, v51, v9
	v_fmac_f32_e32 v32, v55, v9
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v25, v51, v17 :: v_dual_fmac_f32 v34, v22, v10
	v_dual_fmac_f32 v24, v55, v17 :: v_dual_fmac_f32 v35, v2, v10
	v_fmac_f32_e32 v27, v2, v18
	v_fmac_f32_e32 v26, v22, v18
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v34, v23, v11
	v_dual_fmac_f32 v32, v56, v10 :: v_dual_fmac_f32 v35, v3, v11
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v33, v52, v10 :: v_dual_fmac_f32 v26, v23, v19
	v_dual_fmac_f32 v24, v56, v18 :: v_dual_fmac_f32 v27, v3, v19
	v_dual_fmac_f32 v25, v52, v18 :: v_dual_fmac_f32 v32, v57, v11
	ds_load_b128 v[0:3], v44 offset:96
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[4:7], v46 offset:96
	ds_load_b128 v[20:23], v44 offset:224
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v33, v53, v11
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[8:11], v46 offset:224
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v24, v57, v19
	ds_load_b128 v[54:57], v45 offset:96
	v_fmac_f32_e32 v25, v53, v19
	ds_load_b128 v[50:53], v44 offset:352
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[16:19], v46 offset:480
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v39, v0, v4
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v38, v20, v4
	v_fmac_f32_e32 v31, v0, v12
	v_fmac_f32_e32 v30, v20, v12
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v35, v0, v8
	v_fmac_f32_e32 v39, v1, v5
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v38, v21, v5 :: v_dual_fmac_f32 v37, v50, v4
	v_fmac_f32_e32 v30, v21, v13
	v_dual_fmac_f32 v36, v54, v4 :: v_dual_fmac_f32 v31, v1, v13
	v_fmac_f32_e32 v29, v50, v12
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v28, v54, v12 :: v_dual_fmac_f32 v37, v51, v5
	v_dual_fmac_f32 v36, v55, v5 :: v_dual_fmac_f32 v39, v2, v6
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v29, v51, v13 :: v_dual_fmac_f32 v38, v22, v6
	v_dual_fmac_f32 v28, v55, v13 :: v_dual_fmac_f32 v31, v2, v14
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v30, v22, v14 :: v_dual_fmac_f32 v39, v3, v7
	v_dual_fmac_f32 v37, v52, v6 :: v_dual_fmac_f32 v38, v23, v7
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v36, v56, v6 :: v_dual_fmac_f32 v31, v3, v15
	v_dual_fmac_f32 v29, v52, v14 :: v_dual_fmac_f32 v30, v23, v15
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v28, v56, v14 :: v_dual_fmac_f32 v37, v53, v7
	v_fmac_f32_e32 v34, v20, v8
	v_fmac_f32_e32 v36, v57, v7
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v29, v53, v15
	v_fmac_f32_e32 v28, v57, v15
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[12:15], v46 offset:368
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(1)
	v_dual_fmac_f32 v27, v0, v16 :: v_dual_fmac_f32 v34, v21, v9
	v_dual_fmac_f32 v26, v20, v16 :: v_dual_fmac_f32 v35, v1, v9
	v_fmac_f32_e32 v33, v50, v8
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v32, v54, v8 :: v_dual_fmac_f32 v27, v1, v17
	v_dual_fmac_f32 v25, v50, v16 :: v_dual_fmac_f32 v26, v21, v17
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v24, v54, v16 :: v_dual_fmac_f32 v33, v51, v9
	v_fmac_f32_e32 v32, v55, v9
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v25, v51, v17 :: v_dual_fmac_f32 v34, v22, v10
	v_dual_fmac_f32 v24, v55, v17 :: v_dual_fmac_f32 v35, v2, v10
	v_fmac_f32_e32 v27, v2, v18
	v_fmac_f32_e32 v26, v22, v18
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_fmac_f32_e32 v34, v23, v11
	v_dual_fmac_f32 v32, v56, v10 :: v_dual_fmac_f32 v35, v3, v11
	s_delay_alu instid0(VALU_DEP_3) | instskip(SKIP_1) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v33, v52, v10 :: v_dual_fmac_f32 v26, v23, v19
	v_dual_fmac_f32 v24, v56, v18 :: v_dual_fmac_f32 v27, v3, v19
	v_dual_fmac_f32 v25, v52, v18 :: v_dual_fmac_f32 v32, v57, v11
	s_delay_alu instid0(VALU_DEP_3)
	v_fmac_f32_e32 v33, v53, v11
	ds_load_b128 v[0:3], v44 offset:112
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[4:7], v46 offset:112
	ds_load_b128 v[8:11], v46 offset:240
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v24, v57, v19
	ds_load_b128 v[20:23], v44 offset:240
	ds_load_b128 v[54:57], v45 offset:112
	v_fmac_f32_e32 v25, v53, v19
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_load_b128 v[16:19], v46 offset:496
	ds_load_b128 v[50:53], v44 offset:368
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v39, v0, v4
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v35, v0, v8
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v38, v20, v4
	v_fmac_f32_e32 v31, v0, v12
	v_fmac_f32_e32 v34, v20, v8
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v27, v0, v16
	v_dual_fmac_f32 v30, v20, v12 :: v_dual_fmac_f32 v39, v1, v5
	v_dual_fmac_f32 v26, v20, v16 :: v_dual_fmac_f32 v35, v1, v9
	s_waitcnt lgkmcnt(0)
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_dual_fmac_f32 v37, v50, v4 :: v_dual_fmac_f32 v30, v21, v13
	v_dual_fmac_f32 v33, v50, v8 :: v_dual_fmac_f32 v26, v21, v17
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_dual_fmac_f32 v28, v54, v12 :: v_dual_fmac_f32 v37, v51, v5
	v_dual_fmac_f32 v24, v54, v16 :: v_dual_fmac_f32 v33, v51, v9
	v_fmac_f32_e32 v38, v21, v5
	v_dual_fmac_f32 v36, v54, v4 :: v_dual_fmac_f32 v31, v1, v13
	v_dual_fmac_f32 v29, v50, v12 :: v_dual_fmac_f32 v34, v21, v9
	v_dual_fmac_f32 v32, v54, v8 :: v_dual_fmac_f32 v27, v1, v17
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_dual_fmac_f32 v25, v50, v16 :: v_dual_fmac_f32 v36, v55, v5
	v_dual_fmac_f32 v29, v51, v13 :: v_dual_fmac_f32 v38, v22, v6
	s_delay_alu instid0(VALU_DEP_3) | instskip(NEXT) | instid1(VALU_DEP_3)
	v_fmac_f32_e32 v32, v55, v9
	v_dual_fmac_f32 v25, v51, v17 :: v_dual_fmac_f32 v34, v22, v10
	v_dual_fmac_f32 v28, v55, v13 :: v_dual_fmac_f32 v39, v2, v6
	v_dual_fmac_f32 v24, v55, v17 :: v_dual_fmac_f32 v35, v2, v10
	v_dual_fmac_f32 v31, v2, v14 :: v_dual_fmac_f32 v38, v23, v7
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_4)
	v_dual_fmac_f32 v27, v2, v18 :: v_dual_fmac_f32 v34, v23, v11
	v_dual_fmac_f32 v30, v22, v14 :: v_dual_fmac_f32 v39, v3, v7
	s_delay_alu instid0(VALU_DEP_4) | instskip(NEXT) | instid1(VALU_DEP_2)
	v_dual_fmac_f32 v26, v22, v18 :: v_dual_fmac_f32 v35, v3, v11
	v_dual_fmac_f32 v37, v52, v6 :: v_dual_fmac_f32 v30, v23, v15
	s_delay_alu instid0(VALU_DEP_2)
	v_dual_fmac_f32 v33, v52, v10 :: v_dual_fmac_f32 v26, v23, v19
	v_dual_fmac_f32 v36, v56, v6 :: v_dual_fmac_f32 v31, v3, v15
	v_fmac_f32_e32 v29, v52, v14
	v_dual_fmac_f32 v32, v56, v10 :: v_dual_fmac_f32 v27, v3, v19
	v_fmac_f32_e32 v25, v52, v18
	v_dual_fmac_f32 v28, v56, v14 :: v_dual_fmac_f32 v37, v53, v7
	v_dual_fmac_f32 v24, v56, v18 :: v_dual_fmac_f32 v33, v53, v11
	v_fmac_f32_e32 v36, v57, v7
	v_fmac_f32_e32 v29, v53, v15
	v_fmac_f32_e32 v32, v57, v11
	v_fmac_f32_e32 v25, v53, v19
	v_fmac_f32_e32 v28, v57, v15
	v_fmac_f32_e32 v24, v57, v19
.Ltmp7:
	.loc	3 678 5 is_stmt 1               ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:678:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:66:9 ] ] ]
	s_barrier
	.loc	3 679 5                         ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:679:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:66:9 ] ] ]
	buffer_gl0_inv
.Ltmp8:
	.loc	0 49 5                          ; splitk.hip:49:5
	s_cbranch_scc0 .LBB0_2
.LBB0_7:
.Ltmp9:
	.loc	1 254 58                        ; /opt/rocm/include/hip/amd_detail/amd_hip_runtime.h:254:58 @[ /opt/rocm/include/hip/amd_detail/amd_hip_runtime.h:282:27 @[ splitk.hip:25:22 ] ]
	s_load_b64 s[6:7], s[0:1], 0x28
	v_or_b32_e32 v2, s3, v41
	s_load_b64 s[0:1], s[0:1], 0x38
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_2) | instid1(VALU_DEP_2)
	v_ashrrev_i32_e32 v0, 31, v2
	v_cmp_gt_i32_e64 s3, s5, v2
	s_waitcnt lgkmcnt(0)
	v_mul_lo_u32 v3, s6, v0
	v_mul_lo_u32 v1, s7, v2
	v_mad_u64_u32 v[4:5], null, s6, v2, 0
	v_add_nc_u32_e32 v0, s2, v40
.Ltmp10:
	.loc	0 32 23                         ; splitk.hip:32:23
	s_mul_i32 s1, s1, s15
	s_mul_hi_u32 s2, s0, s15
	s_mul_i32 s0, s0, s15
	s_add_i32 s1, s2, s1
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e32 vcc_lo, s4, v0
	.loc	0 32 9                          ; splitk.hip:32:9
	s_lshl_b64 s[0:1], s[0:1], 2
	v_add3_u32 v5, v5, v3, v1
	s_add_u32 s8, s16, s0
	s_addc_u32 s9, s17, s1
	v_ashrrev_i32_e32 v1, 31, v0
	s_delay_alu instid0(VALU_DEP_2) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_lshlrev_b64 v[4:5], 2, v[4:5]
	v_add_co_u32 v4, s0, s8, v4
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(SALU_CYCLE_1)
	v_add_co_ci_u32_e64 v5, null, s9, v5, s0
	.loc	0 76 23                         ; splitk.hip:76:23
	s_and_b32 s0, vcc_lo, s3
	s_and_saveexec_b32 s1, s0
	s_cbranch_execz .LBB0_9
; %bb.8:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s0, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s0
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v39, off
.LBB0_9:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s1
	.loc	0 74 37 is_stmt 1               ; splitk.hip:74:37
	v_or_b32_e32 v6, 1, v0
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(SALU_CYCLE_1)
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e64 s0, s4, v6
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b32 s1, s0, s3
	s_and_saveexec_b32 s2, s1
	s_cbranch_execz .LBB0_11
; %bb.10:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s1, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s1
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v38, off offset:4
.LBB0_11:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s2
	.loc	0 74 37 is_stmt 1               ; splitk.hip:74:37
	v_or_b32_e32 v6, 2, v0
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(SALU_CYCLE_1)
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e64 s1, s4, v6
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b32 s2, s1, s3
	s_and_saveexec_b32 s10, s2
	s_cbranch_execz .LBB0_13
; %bb.12:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s2, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s2
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v37, off offset:8
.LBB0_13:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 74 37 is_stmt 1               ; splitk.hip:74:37
	v_or_b32_e32 v6, 3, v0
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(SALU_CYCLE_1)
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e64 s2, s4, v6
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b32 s3, s2, s3
	s_and_saveexec_b32 s4, s3
	s_cbranch_execz .LBB0_15
; %bb.14:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, s3, v4, v6
	v_add_co_ci_u32_e64 v5, null, v5, v7, s3
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[4:5], v36, off offset:12
.LBB0_15:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s4
	v_or_b32_e32 v6, 1, v2
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_2) | instid1(VALU_DEP_2)
	v_mul_lo_u32 v7, s7, v6
	v_mad_u64_u32 v[4:5], null, s6, v6, 0
	v_cmp_gt_i32_e64 s3, s5, v6
	v_add3_u32 v5, v5, v3, v7
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_lshlrev_b64 v[4:5], 2, v[4:5]
	v_add_co_u32 v4, s4, s8, v4
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(SALU_CYCLE_1)
	v_add_co_ci_u32_e64 v5, null, s9, v5, s4
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, vcc_lo, s3
	s_and_saveexec_b32 s10, s4
	s_cbranch_execz .LBB0_17
; %bb.16:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s4, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s4
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v35, off
.LBB0_17:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, s0, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s10, s4
	s_cbranch_execz .LBB0_19
; %bb.18:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s4, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s4
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v34, off offset:4
.LBB0_19:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, s1, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s10, s4
	s_cbranch_execz .LBB0_21
; %bb.20:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s4, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s4
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v33, off offset:8
.LBB0_21:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s3, s2, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s4, s3
	s_cbranch_execz .LBB0_23
; %bb.22:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, s3, v4, v6
	v_add_co_ci_u32_e64 v5, null, v5, v7, s3
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[4:5], v32, off offset:12
.LBB0_23:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s4
	v_or_b32_e32 v6, 2, v2
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_2) | instid1(VALU_DEP_2)
	v_mul_lo_u32 v7, s7, v6
	v_mad_u64_u32 v[4:5], null, s6, v6, 0
	v_cmp_gt_i32_e64 s3, s5, v6
	v_add3_u32 v5, v5, v3, v7
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_lshlrev_b64 v[4:5], 2, v[4:5]
	v_add_co_u32 v4, s4, s8, v4
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_1) | instid1(SALU_CYCLE_1)
	v_add_co_ci_u32_e64 v5, null, s9, v5, s4
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, vcc_lo, s3
	s_and_saveexec_b32 s10, s4
	s_cbranch_execz .LBB0_25
; %bb.24:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s4, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s4
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v31, off
.LBB0_25:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, s0, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s10, s4
	s_cbranch_execz .LBB0_27
; %bb.26:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s4, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s4
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v30, off offset:4
.LBB0_27:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, s1, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s10, s4
	s_cbranch_execz .LBB0_29
; %bb.28:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v6, s4, v4, v6
	v_add_co_ci_u32_e64 v7, null, v5, v7, s4
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[6:7], v29, off offset:8
.LBB0_29:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s10
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s3, s2, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s4, s3
	s_cbranch_execz .LBB0_31
; %bb.30:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[6:7], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, s3, v4, v6
	v_add_co_ci_u32_e64 v5, null, v5, v7, s3
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[4:5], v28, off offset:12
.LBB0_31:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s4
	v_or_b32_e32 v6, 3, v2
	s_delay_alu instid0(VALU_DEP_1) | instskip(SKIP_4) | instid1(VALU_DEP_1)
	v_mul_lo_u32 v2, s7, v6
	v_mad_u64_u32 v[4:5], null, s6, v6, 0
	v_cmp_gt_i32_e64 s3, s5, v6
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s5, vcc_lo, s3
	v_add3_u32 v5, v5, v3, v2
	v_lshlrev_b64 v[2:3], 2, v[4:5]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v2, s4, s8, v2
	v_add_co_ci_u32_e64 v3, null, s9, v3, s4
	s_and_saveexec_b32 s4, s5
	s_cbranch_execz .LBB0_33
; %bb.32:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[4:5], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, vcc_lo, v2, v4
	v_add_co_ci_u32_e64 v5, null, v3, v5, vcc_lo
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[4:5], v27, off
.LBB0_33:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s4
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s4, s0, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s0, s4
	s_cbranch_execz .LBB0_35
; %bb.34:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[4:5], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, vcc_lo, v2, v4
	v_add_co_ci_u32_e64 v5, null, v3, v5, vcc_lo
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[4:5], v26, off offset:4
.LBB0_35:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s0
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s1, s1, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s0, s1
	s_cbranch_execz .LBB0_37
; %bb.36:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[4:5], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v4, vcc_lo, v2, v4
	v_add_co_ci_u32_e64 v5, null, v3, v5, vcc_lo
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[4:5], v25, off offset:8
.LBB0_37:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b32 exec_lo, exec_lo, s0
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b32 s0, s2, s3
	s_delay_alu instid0(SALU_CYCLE_1)
	s_and_saveexec_b32 s1, s0
	s_cbranch_execz .LBB0_39
; %bb.38:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[0:1], 2, v[0:1]
	s_delay_alu instid0(VALU_DEP_1) | instskip(NEXT) | instid1(VALU_DEP_1)
	v_add_co_u32 v0, vcc_lo, v2, v0
	v_add_co_ci_u32_e64 v1, null, v3, v1, vcc_lo
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_b32 v[0:1], v24, off offset:12
.LBB0_39:
	.loc	0 81 1 is_stmt 1                ; splitk.hip:81:1
	s_endpgm
.Ltmp11:
.Lfunc_end0:
	.size	splitk_kernel, .Lfunc_end0-splitk_kernel
	.cfi_endproc
	.section	.rodata,"a",@progbits
	.p2align	6, 0x0
	.amdhsa_kernel splitk_kernel
		.amdhsa_group_segment_fixed_size 16384
		.amdhsa_private_segment_fixed_size 0
		.amdhsa_kernarg_size 64
		.amdhsa_user_sgpr_count 13
		.amdhsa_user_sgpr_dispatch_ptr 0
		.amdhsa_user_sgpr_queue_ptr 0
		.amdhsa_user_sgpr_kernarg_segment_ptr 1
		.amdhsa_user_sgpr_dispatch_id 0
		.amdhsa_user_sgpr_private_segment_size 0
		.amdhsa_wavefront_size32 1
		.amdhsa_uses_dynamic_stack 0
		.amdhsa_enable_private_segment 0
		.amdhsa_system_sgpr_workgroup_id_x 1
		.amdhsa_system_sgpr_workgroup_id_y 1
		.amdhsa_system_sgpr_workgroup_id_z 1
		.amdhsa_system_sgpr_workgroup_info 0
		.amdhsa_system_vgpr_workitem_id 0
		.amdhsa_next_free_vgpr 94
		.amdhsa_next_free_sgpr 18
		.amdhsa_reserve_vcc 1
		.amdhsa_float_round_mode_32 0
		.amdhsa_float_round_mode_16_64 0
		.amdhsa_float_denorm_mode_32 3
		.amdhsa_float_denorm_mode_16_64 3
		.amdhsa_dx10_clamp 1
		.amdhsa_ieee_mode 1
		.amdhsa_fp16_overflow 0
		.amdhsa_workgroup_processor_mode 1
		.amdhsa_memory_ordered 1
		.amdhsa_forward_progress 1
		.amdhsa_shared_vgpr_count 0
		.amdhsa_inst_pref_size 39
		.amdhsa_exception_fp_ieee_invalid_op 0
		.amdhsa_exception_fp_denorm_src 0
		.amdhsa_exception_fp_ieee_div_zero 0
		.amdhsa_exception_fp_ieee_overflow 0
		.amdhsa_exception_fp_ieee_underflow 0
		.amdhsa_exception_fp_ieee_inexact 0
		.amdhsa_exception_int_div_zero 0
	.end_amdhsa_kernel
	.text
                                        ; -- End function
	.set .Lsplitk_kernel.num_vgpr, 94
	.set .Lsplitk_kernel.num_agpr, 0
	.set .Lsplitk_kernel.numbered_sgpr, 18
	.set .Lsplitk_kernel.num_named_barrier, 0
	.set .Lsplitk_kernel.private_seg_size, 0
	.set .Lsplitk_kernel.uses_vcc, 1
	.set .Lsplitk_kernel.uses_flat_scratch, 0
	.set .Lsplitk_kernel.has_dyn_sized_stack, 0
	.set .Lsplitk_kernel.has_recursion, 0
	.set .Lsplitk_kernel.has_indirect_call, 0
	.section	.AMDGPU.csdata,"",@progbits
; Kernel info:
; codeLenInByte = 4908
; TotalNumSgprs: 20
; NumVgprs: 94
; ScratchSize: 0
; MemoryBound: 0
; FloatMode: 240
; IeeeMode: 1
; LDSByteSize: 16384 bytes/workgroup (compile time only)
; SGPRBlocks: 0
; VGPRBlocks: 11
; NumSGPRsForWavesPerEU: 20
; NumVGPRsForWavesPerEU: 94
; Occupancy: 16
; WaveLimiterHint : 0
; COMPUTE_PGM_RSRC2:SCRATCH_EN: 0
; COMPUTE_PGM_RSRC2:USER_SGPR: 13
; COMPUTE_PGM_RSRC2:TRAP_HANDLER: 0
; COMPUTE_PGM_RSRC2:TGID_X_EN: 1
; COMPUTE_PGM_RSRC2:TGID_Y_EN: 1
; COMPUTE_PGM_RSRC2:TGID_Z_EN: 1
; COMPUTE_PGM_RSRC2:TIDIG_COMP_CNT: 0
	.text
	.p2alignl 7, 3214868480
	.fill 96, 4, 3214868480
	.section	.AMDGPU.gpr_maximums,"",@progbits
	.set amdgpu.max_num_vgpr, 0
	.set amdgpu.max_num_agpr, 0
	.set amdgpu.max_num_sgpr, 0
	.set amdgpu.max_num_named_barrier, 0
	.text
	.type	__hip_cuid_64eb908ebae726f4,@object ; @__hip_cuid_64eb908ebae726f4
	.section	.bss,"aw",@nobits
	.globl	__hip_cuid_64eb908ebae726f4
__hip_cuid_64eb908ebae726f4:
	.byte	0                               ; 0x0
	.size	__hip_cuid_64eb908ebae726f4, 1

	.section	.debug_abbrev,"",@progbits
	.byte	1                               ; Abbreviation Code
	.byte	17                              ; DW_TAG_compile_unit
	.byte	1                               ; DW_CHILDREN_yes
	.byte	37                              ; DW_AT_producer
	.byte	37                              ; DW_FORM_strx1
	.byte	19                              ; DW_AT_language
	.byte	5                               ; DW_FORM_data2
	.byte	3                               ; DW_AT_name
	.byte	37                              ; DW_FORM_strx1
	.byte	114                             ; DW_AT_str_offsets_base
	.byte	23                              ; DW_FORM_sec_offset
	.byte	16                              ; DW_AT_stmt_list
	.byte	23                              ; DW_FORM_sec_offset
	.byte	27                              ; DW_AT_comp_dir
	.byte	37                              ; DW_FORM_strx1
	.byte	17                              ; DW_AT_low_pc
	.byte	27                              ; DW_FORM_addrx
	.byte	18                              ; DW_AT_high_pc
	.byte	6                               ; DW_FORM_data4
	.byte	115                             ; DW_AT_addr_base
	.byte	23                              ; DW_FORM_sec_offset
	.byte	116                             ; DW_AT_rnglists_base
	.byte	23                              ; DW_FORM_sec_offset
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	2                               ; Abbreviation Code
	.byte	46                              ; DW_TAG_subprogram
	.byte	0                               ; DW_CHILDREN_no
	.byte	3                               ; DW_AT_name
	.byte	37                              ; DW_FORM_strx1
	.byte	32                              ; DW_AT_inline
	.byte	33                              ; DW_FORM_implicit_const
	.byte	1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	3                               ; Abbreviation Code
	.byte	46                              ; DW_TAG_subprogram
	.byte	1                               ; DW_CHILDREN_yes
	.byte	17                              ; DW_AT_low_pc
	.byte	27                              ; DW_FORM_addrx
	.byte	18                              ; DW_AT_high_pc
	.byte	6                               ; DW_FORM_data4
	.byte	122                             ; DW_AT_call_all_calls
	.byte	25                              ; DW_FORM_flag_present
	.byte	3                               ; DW_AT_name
	.byte	37                              ; DW_FORM_strx1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	4                               ; Abbreviation Code
	.byte	29                              ; DW_TAG_inlined_subroutine
	.byte	1                               ; DW_CHILDREN_yes
	.byte	49                              ; DW_AT_abstract_origin
	.byte	19                              ; DW_FORM_ref4
	.byte	85                              ; DW_AT_ranges
	.byte	35                              ; DW_FORM_rnglistx
	.byte	88                              ; DW_AT_call_file
	.byte	11                              ; DW_FORM_data1
	.byte	89                              ; DW_AT_call_line
	.byte	11                              ; DW_FORM_data1
	.byte	87                              ; DW_AT_call_column
	.byte	11                              ; DW_FORM_data1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	5                               ; Abbreviation Code
	.byte	29                              ; DW_TAG_inlined_subroutine
	.byte	0                               ; DW_CHILDREN_no
	.byte	49                              ; DW_AT_abstract_origin
	.byte	19                              ; DW_FORM_ref4
	.byte	85                              ; DW_AT_ranges
	.byte	35                              ; DW_FORM_rnglistx
	.byte	88                              ; DW_AT_call_file
	.byte	11                              ; DW_FORM_data1
	.byte	89                              ; DW_AT_call_line
	.byte	5                               ; DW_FORM_data2
	.byte	87                              ; DW_AT_call_column
	.byte	11                              ; DW_FORM_data1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	6                               ; Abbreviation Code
	.byte	29                              ; DW_TAG_inlined_subroutine
	.byte	0                               ; DW_CHILDREN_no
	.byte	49                              ; DW_AT_abstract_origin
	.byte	19                              ; DW_FORM_ref4
	.byte	17                              ; DW_AT_low_pc
	.byte	27                              ; DW_FORM_addrx
	.byte	18                              ; DW_AT_high_pc
	.byte	6                               ; DW_FORM_data4
	.byte	88                              ; DW_AT_call_file
	.byte	11                              ; DW_FORM_data1
	.byte	89                              ; DW_AT_call_line
	.byte	11                              ; DW_FORM_data1
	.byte	87                              ; DW_AT_call_column
	.byte	11                              ; DW_FORM_data1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	7                               ; Abbreviation Code
	.byte	29                              ; DW_TAG_inlined_subroutine
	.byte	1                               ; DW_CHILDREN_yes
	.byte	49                              ; DW_AT_abstract_origin
	.byte	19                              ; DW_FORM_ref4
	.byte	17                              ; DW_AT_low_pc
	.byte	27                              ; DW_FORM_addrx
	.byte	18                              ; DW_AT_high_pc
	.byte	6                               ; DW_FORM_data4
	.byte	88                              ; DW_AT_call_file
	.byte	11                              ; DW_FORM_data1
	.byte	89                              ; DW_AT_call_line
	.byte	11                              ; DW_FORM_data1
	.byte	87                              ; DW_AT_call_column
	.byte	11                              ; DW_FORM_data1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	8                               ; Abbreviation Code
	.byte	29                              ; DW_TAG_inlined_subroutine
	.byte	1                               ; DW_CHILDREN_yes
	.byte	49                              ; DW_AT_abstract_origin
	.byte	19                              ; DW_FORM_ref4
	.byte	17                              ; DW_AT_low_pc
	.byte	27                              ; DW_FORM_addrx
	.byte	18                              ; DW_AT_high_pc
	.byte	6                               ; DW_FORM_data4
	.byte	88                              ; DW_AT_call_file
	.byte	11                              ; DW_FORM_data1
	.byte	89                              ; DW_AT_call_line
	.byte	5                               ; DW_FORM_data2
	.byte	87                              ; DW_AT_call_column
	.byte	11                              ; DW_FORM_data1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	9                               ; Abbreviation Code
	.byte	29                              ; DW_TAG_inlined_subroutine
	.byte	0                               ; DW_CHILDREN_no
	.byte	49                              ; DW_AT_abstract_origin
	.byte	19                              ; DW_FORM_ref4
	.byte	17                              ; DW_AT_low_pc
	.byte	27                              ; DW_FORM_addrx
	.byte	18                              ; DW_AT_high_pc
	.byte	6                               ; DW_FORM_data4
	.byte	88                              ; DW_AT_call_file
	.byte	11                              ; DW_FORM_data1
	.byte	89                              ; DW_AT_call_line
	.byte	5                               ; DW_FORM_data2
	.byte	87                              ; DW_AT_call_column
	.byte	11                              ; DW_FORM_data1
	.byte	0                               ; EOM(1)
	.byte	0                               ; EOM(2)
	.byte	0                               ; EOM(3)
	.section	.debug_info,"",@progbits
.Lcu_begin0:
	.long	.Ldebug_info_end0-.Ldebug_info_start0 ; Length of Unit
.Ldebug_info_start0:
	.short	5                               ; DWARF version number
	.byte	1                               ; DWARF Unit Type
	.byte	8                               ; Address Size (in bytes)
	.long	.debug_abbrev                   ; Offset Into Abbrev. Section
	.byte	1                               ; Abbrev [1] 0xc:0xa7 DW_TAG_compile_unit
	.byte	0                               ; DW_AT_producer
	.short	48                              ; DW_AT_language
	.byte	1                               ; DW_AT_name
	.long	.Lstr_offsets_base0             ; DW_AT_str_offsets_base
	.long	.Lline_table_start0             ; DW_AT_stmt_list
	.byte	2                               ; DW_AT_comp_dir
	.byte	0                               ; DW_AT_low_pc
	.long	.Lfunc_end0-.Lfunc_begin0       ; DW_AT_high_pc
	.long	.Laddr_table_base0              ; DW_AT_addr_base
	.long	.Lrnglists_table_base0          ; DW_AT_rnglists_base
	.byte	2                               ; Abbrev [2] 0x27:0x2 DW_TAG_subprogram
	.byte	3                               ; DW_AT_name
                                        ; DW_AT_inline
	.byte	2                               ; Abbrev [2] 0x29:0x2 DW_TAG_subprogram
	.byte	4                               ; DW_AT_name
                                        ; DW_AT_inline
	.byte	2                               ; Abbrev [2] 0x2b:0x2 DW_TAG_subprogram
	.byte	5                               ; DW_AT_name
                                        ; DW_AT_inline
	.byte	2                               ; Abbrev [2] 0x2d:0x2 DW_TAG_subprogram
	.byte	6                               ; DW_AT_name
                                        ; DW_AT_inline
	.byte	2                               ; Abbrev [2] 0x2f:0x2 DW_TAG_subprogram
	.byte	7                               ; DW_AT_name
                                        ; DW_AT_inline
	.byte	2                               ; Abbrev [2] 0x31:0x2 DW_TAG_subprogram
	.byte	8                               ; DW_AT_name
                                        ; DW_AT_inline
	.byte	3                               ; Abbrev [3] 0x33:0x7f DW_TAG_subprogram
	.byte	0                               ; DW_AT_low_pc
	.long	.Lfunc_end0-.Lfunc_begin0       ; DW_AT_high_pc
                                        ; DW_AT_call_all_calls
	.byte	9                               ; DW_AT_name
	.byte	4                               ; Abbrev [4] 0x3a:0x14 DW_TAG_inlined_subroutine
	.long	41                              ; DW_AT_abstract_origin
	.byte	0                               ; DW_AT_ranges
	.byte	0                               ; DW_AT_call_file
	.byte	25                              ; DW_AT_call_line
	.byte	22                              ; DW_AT_call_column
	.byte	5                               ; Abbrev [5] 0x43:0xa DW_TAG_inlined_subroutine
	.long	39                              ; DW_AT_abstract_origin
	.byte	0                               ; DW_AT_ranges
	.byte	1                               ; DW_AT_call_file
	.short	282                             ; DW_AT_call_line
	.byte	27                              ; DW_AT_call_column
	.byte	0                               ; End Of Children Mark
	.byte	6                               ; Abbrev [6] 0x4e:0xd DW_TAG_inlined_subroutine
	.long	43                              ; DW_AT_abstract_origin
	.byte	1                               ; DW_AT_low_pc
	.long	.Ltmp2-.Ltmp1                   ; DW_AT_high_pc
	.byte	0                               ; DW_AT_call_file
	.byte	30                              ; DW_AT_call_line
	.byte	22                              ; DW_AT_call_column
	.byte	7                               ; Abbrev [7] 0x5b:0x2b DW_TAG_inlined_subroutine
	.long	49                              ; DW_AT_abstract_origin
	.byte	2                               ; DW_AT_low_pc
	.long	.Ltmp6-.Ltmp5                   ; DW_AT_high_pc
	.byte	0                               ; DW_AT_call_file
	.byte	56                              ; DW_AT_call_line
	.byte	9                               ; DW_AT_call_column
	.byte	8                               ; Abbrev [8] 0x68:0x1d DW_TAG_inlined_subroutine
	.long	47                              ; DW_AT_abstract_origin
	.byte	2                               ; DW_AT_low_pc
	.long	.Ltmp6-.Ltmp5                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	696                             ; DW_AT_call_line
	.byte	3                               ; DW_AT_call_column
	.byte	9                               ; Abbrev [9] 0x76:0xe DW_TAG_inlined_subroutine
	.long	45                              ; DW_AT_abstract_origin
	.byte	2                               ; DW_AT_low_pc
	.long	.Ltmp6-.Ltmp5                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	693                             ; DW_AT_call_line
	.byte	50                              ; DW_AT_call_column
	.byte	0                               ; End Of Children Mark
	.byte	0                               ; End Of Children Mark
	.byte	7                               ; Abbrev [7] 0x86:0x2b DW_TAG_inlined_subroutine
	.long	49                              ; DW_AT_abstract_origin
	.byte	3                               ; DW_AT_low_pc
	.long	.Ltmp8-.Ltmp7                   ; DW_AT_high_pc
	.byte	0                               ; DW_AT_call_file
	.byte	66                              ; DW_AT_call_line
	.byte	9                               ; DW_AT_call_column
	.byte	8                               ; Abbrev [8] 0x93:0x1d DW_TAG_inlined_subroutine
	.long	47                              ; DW_AT_abstract_origin
	.byte	3                               ; DW_AT_low_pc
	.long	.Ltmp8-.Ltmp7                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	696                             ; DW_AT_call_line
	.byte	3                               ; DW_AT_call_column
	.byte	9                               ; Abbrev [9] 0xa1:0xe DW_TAG_inlined_subroutine
	.long	45                              ; DW_AT_abstract_origin
	.byte	3                               ; DW_AT_low_pc
	.long	.Ltmp8-.Ltmp7                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	693                             ; DW_AT_call_line
	.byte	50                              ; DW_AT_call_column
	.byte	0                               ; End Of Children Mark
	.byte	0                               ; End Of Children Mark
	.byte	0                               ; End Of Children Mark
	.byte	0                               ; End Of Children Mark
.Ldebug_info_end0:
	.section	.debug_rnglists,"",@progbits
	.long	.Ldebug_list_header_end0-.Ldebug_list_header_start0 ; Length
.Ldebug_list_header_start0:
	.short	5                               ; Version
	.byte	8                               ; Address size
	.byte	0                               ; Segment selector size
	.long	1                               ; Offset entry count
.Lrnglists_table_base0:
	.long	.Ldebug_ranges0-.Lrnglists_table_base0
.Ldebug_ranges0:
	.byte	4                               ; DW_RLE_offset_pair
	.uleb128 .Lfunc_begin0-.Lfunc_begin0    ;   starting offset
	.uleb128 .Ltmp0-.Lfunc_begin0           ;   ending offset
	.byte	4                               ; DW_RLE_offset_pair
	.uleb128 .Ltmp9-.Lfunc_begin0           ;   starting offset
	.uleb128 .Ltmp10-.Lfunc_begin0          ;   ending offset
	.byte	0                               ; DW_RLE_end_of_list
.Ldebug_list_header_end0:
	.section	.debug_str_offsets,"",@progbits
	.long	44                              ; Length of String Offsets Set
	.short	5
	.short	0
.Lstr_offsets_base0:
	.section	.debug_str,"MS",@progbits,1
.Linfo_string0:
	.asciz	"AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)" ; string offset=0 ; AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)
.Linfo_string1:
	.asciz	"splitk.hip"                    ; string offset=161 ; splitk.hip
.Linfo_string2:
	.asciz	"/src"                          ; string offset=172 ; /src
.Linfo_string3:
	.asciz	"__hip_get_block_idx_y"         ; string offset=177 ; __hip_get_block_idx_y
.Linfo_string4:
	.asciz	"__get_y"                       ; string offset=199 ; __get_y
.Linfo_string5:
	.asciz	"min"                           ; string offset=207 ; min
.Linfo_string6:
	.asciz	"__work_group_barrier"          ; string offset=211 ; __work_group_barrier
.Linfo_string7:
	.asciz	"__barrier"                     ; string offset=232 ; __barrier
.Linfo_string8:
	.asciz	"__syncthreads"                 ; string offset=242 ; __syncthreads
.Linfo_string9:
	.asciz	"splitk_kernel"                 ; string offset=256 ; splitk_kernel
	.section	.debug_str_offsets,"",@progbits
	.long	.Linfo_string0
	.long	.Linfo_string1
	.long	.Linfo_string2
	.long	.Linfo_string3
	.long	.Linfo_string4
	.long	.Linfo_string5
	.long	.Linfo_string6
	.long	.Linfo_string7
	.long	.Linfo_string8
	.long	.Linfo_string9
	.section	.debug_addr,"",@progbits
	.long	.Ldebug_addr_end0-.Ldebug_addr_start0 ; Length of contribution
.Ldebug_addr_start0:
	.short	5                               ; DWARF version number
	.byte	8                               ; Address size
	.byte	0                               ; Segment selector size
.Laddr_table_base0:
	.quad	.Lfunc_begin0
	.quad	.Ltmp1
	.quad	.Ltmp5
	.quad	.Ltmp7
.Ldebug_addr_end0:
	.ident	"AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
	.addrsig_sym __hip_cuid_64eb908ebae726f4
	.amdgpu_metadata
---
amdhsa.kernels:
  - .args:
      - .actual_access:  read_only
        .address_space:  global
        .offset:         0
        .size:           8
        .value_kind:     global_buffer
      - .actual_access:  read_only
        .address_space:  global
        .offset:         8
        .size:           8
        .value_kind:     global_buffer
      - .actual_access:  write_only
        .address_space:  global
        .offset:         16
        .size:           8
        .value_kind:     global_buffer
      - .offset:         24
        .size:           4
        .value_kind:     by_value
      - .offset:         28
        .size:           4
        .value_kind:     by_value
      - .offset:         32
        .size:           4
        .value_kind:     by_value
      - .offset:         40
        .size:           8
        .value_kind:     by_value
      - .offset:         48
        .size:           4
        .value_kind:     by_value
      - .offset:         56
        .size:           8
        .value_kind:     by_value
    .gfx1250_revision: B0
    .group_segment_fixed_size: 16384
    .kernarg_segment_align: 8
    .kernarg_segment_size: 64
    .language:       OpenCL C
    .language_version:
      - 2
      - 0
    .max_flat_workgroup_size: 256
    .name:           splitk_kernel
    .private_segment_fixed_size: 0
    .sgpr_count:     20
    .sgpr_spill_count: 0
    .symbol:         splitk_kernel.kd
    .uniform_work_group_size: 1
    .uses_dynamic_stack: false
    .vgpr_count:     94
    .vgpr_spill_count: 0
    .wavefront_size: 32
    .workgroup_processor_mode: 1
amdhsa.target:   amdgcn-amd-amdhsa--gfx1100
amdhsa.version:
  - 1
  - 2
...

	.end_amdgpu_metadata
	.section	.debug_line,"",@progbits
.Lline_table_start0:
