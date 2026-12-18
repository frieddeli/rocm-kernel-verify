	.amdgcn_target "amdgcn-amd-amdhsa--gfx906"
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
	s_load_dword s9, s[4:5], 0x30
	s_load_dwordx4 s[12:15], s[4:5], 0x18
	s_load_dwordx4 s[0:3], s[4:5], 0x0
	s_load_dwordx2 s[10:11], s[4:5], 0x10
.Ltmp0:
	.loc	0 37 24                         ; splitk.hip:37:24
	v_lshrrev_b32_e32 v1, 2, v0
	.loc	0 29 33                         ; splitk.hip:29:33
	s_waitcnt lgkmcnt(0)
	s_mul_i32 s15, s9, s8
	.loc	0 30 34                         ; splitk.hip:30:34
	s_add_i32 s9, s15, s9
	s_lshl_b32 s17, s9, 5
	.loc	0 38 24                         ; splitk.hip:38:24
	v_lshlrev_b32_e32 v20, 2, v0
	.loc	0 25 33                         ; splitk.hip:25:33
	s_lshl_b32 s9, s7, 6
	.loc	0 26 33                         ; splitk.hip:26:33
	s_lshl_b32 s16, s6, 6
	.loc	0 29 42                         ; splitk.hip:29:42
	s_lshl_b32 s15, s15, 5
.Ltmp1:
	.file	2 "/opt/rocm/core-7.14/lib/llvm/lib/clang/23/include" "__clang_hip_math.h" md5 0x036a896c80a276b79275b247e57f4652
	.loc	2 1334 10                       ; /opt/rocm/core-7.14/lib/llvm/lib/clang/23/include/__clang_hip_math.h:1334:10 @[ splitk.hip:30:22 ]
	s_min_i32 s17, s14, s17
.Ltmp2:
	.loc	0 37 24                         ; splitk.hip:37:24
	v_and_b32_e32 v17, 60, v1
	.loc	0 38 24                         ; splitk.hip:38:24
	v_and_b32_e32 v19, 60, v20
	v_mov_b32_e32 v18, 0
	.loc	0 49 26                         ; splitk.hip:49:26
	s_cmp_ge_i32 s15, s17
	v_mov_b32_e32 v13, 0
	v_mov_b32_e32 v9, 0
	v_mov_b32_e32 v5, 0
	v_mov_b32_e32 v16, 0
	v_mov_b32_e32 v12, 0
	v_mov_b32_e32 v8, 0
	v_mov_b32_e32 v4, 0
	v_mov_b32_e32 v15, 0
	v_mov_b32_e32 v11, 0
	v_mov_b32_e32 v7, 0
	v_mov_b32_e32 v3, 0
	v_mov_b32_e32 v14, 0
	v_mov_b32_e32 v10, 0
	v_mov_b32_e32 v6, 0
	v_mov_b32_e32 v2, 0
	.loc	0 49 5 is_stmt 0                ; splitk.hip:49:5
	s_cbranch_scc1 .LBB0_7
; %bb.1:
	.loc	0 0 5                           ; splitk.hip:0:5
	v_mov_b32_e32 v2, 0x180
	.loc	0 49 5                          ; splitk.hip:49:5
	v_and_b32_e32 v21, 31, v0
	v_lshl_or_b32 v23, v1, 7, v2
	.loc	0 62 59 is_stmt 1               ; splitk.hip:62:59
	v_mov_b32_e32 v1, 0x2000
	.loc	0 49 5                          ; splitk.hip:49:5
	v_or_b32_e32 v25, 0xffffff00, v0
	v_lshrrev_b32_e32 v0, 5, v0
	v_lshlrev_b32_e32 v22, 7, v17
	.loc	0 62 59                         ; splitk.hip:62:59
	v_lshl_or_b32 v24, v19, 7, v1
	.loc	0 49 5                          ; splitk.hip:49:5
	v_add_u32_e32 v26, s9, v0
	v_add_u32_e32 v27, s16, v0
	v_mov_b32_e32 v2, 0
	v_mov_b32_e32 v28, s1
	s_movk_i32 s1, 0x6ff
	v_mov_b32_e32 v29, s3
	v_mov_b32_e32 v6, 0
	v_mov_b32_e32 v10, 0
	v_mov_b32_e32 v14, 0
	v_mov_b32_e32 v3, 0
	v_mov_b32_e32 v7, 0
	v_mov_b32_e32 v11, 0
	v_mov_b32_e32 v15, 0
	v_mov_b32_e32 v4, 0
	v_mov_b32_e32 v8, 0
	v_mov_b32_e32 v12, 0
	v_mov_b32_e32 v16, 0
	v_mov_b32_e32 v5, 0
	v_mov_b32_e32 v9, 0
	v_mov_b32_e32 v13, 0
	v_mov_b32_e32 v18, 0
.LBB0_2:                                ; =>This Loop Header: Depth=1
                                        ;     Child Loop BB0_3 Depth 2
                                        ;     Child Loop BB0_5 Depth 2
	.loc	0 0 5 is_stmt 0                 ; splitk.hip:0:5
	v_or_b32_e32 v0, s15, v21
	v_ashrrev_i32_e32 v1, 31, v0
	.loc	0 50 9 is_stmt 1                ; splitk.hip:50:9
	v_lshlrev_b64 v[0:1], 2, v[0:1]
	s_mov_b64 s[6:7], 0
	v_add_co_u32_e32 v30, vcc, s0, v0
	v_addc_co_u32_e32 v31, vcc, v28, v1, vcc
	v_mov_b32_e32 v32, v20
	v_mov_b32_e32 v33, v26
	v_mov_b32_e32 v34, v25
.LBB0_3:                                ;   Parent Loop BB0_2 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	.loc	0 51 51                         ; splitk.hip:51:51
	v_mad_i64_i32 v[35:36], s[18:19], v33, s14, 0
	.loc	0 50 29                         ; splitk.hip:50:29
	v_add_u32_e32 v34, 0x100, v34
	v_add_u32_e32 v33, 8, v33
	.loc	0 51 21                         ; splitk.hip:51:21
	v_lshlrev_b64 v[35:36], 2, v[35:36]
	v_add_co_u32_e32 v35, vcc, v30, v35
	v_addc_co_u32_e32 v36, vcc, v31, v36, vcc
	global_load_dword v35, v[35:36], off
	.loc	0 50 29                         ; splitk.hip:50:29
	v_cmp_lt_u32_e32 vcc, s1, v34
	.loc	0 50 9 is_stmt 0                ; splitk.hip:50:9
	s_or_b64 s[6:7], vcc, s[6:7]
	.loc	0 51 19 is_stmt 1               ; splitk.hip:51:19
	s_waitcnt vmcnt(0)
	ds_write_b32 v32, v35
	.loc	0 50 29                         ; splitk.hip:50:29
	v_add_u32_e32 v32, 0x400, v32
	.loc	0 50 9 is_stmt 0                ; splitk.hip:50:9
	s_andn2_b64 exec, exec, s[6:7]
	s_cbranch_execnz .LBB0_3
; %bb.4:                                ;   in Loop: Header=BB0_2 Depth=1
	.loc	0 0 9                           ; splitk.hip:0:9
	s_or_b64 exec, exec, s[6:7]
	.loc	0 53 9 is_stmt 1                ; splitk.hip:53:9
	v_add_co_u32_e32 v0, vcc, s2, v0
	v_addc_co_u32_e32 v1, vcc, v29, v1, vcc
	s_mov_b64 s[6:7], 0
	v_mov_b32_e32 v30, v20
	v_mov_b32_e32 v31, v27
	v_mov_b32_e32 v32, v25
.LBB0_5:                                ;   Parent Loop BB0_2 Depth=1
                                        ; =>  This Inner Loop Header: Depth=2
	.loc	0 54 51                         ; splitk.hip:54:51
	v_mad_i64_i32 v[33:34], s[18:19], v31, s14, 0
	.loc	0 53 29                         ; splitk.hip:53:29
	v_add_u32_e32 v32, 0x100, v32
	v_add_u32_e32 v31, 8, v31
	.loc	0 54 21                         ; splitk.hip:54:21
	v_lshlrev_b64 v[33:34], 2, v[33:34]
	v_add_co_u32_e32 v33, vcc, v0, v33
	v_addc_co_u32_e32 v34, vcc, v1, v34, vcc
	global_load_dword v33, v[33:34], off
	.loc	0 53 29                         ; splitk.hip:53:29
	v_cmp_lt_u32_e32 vcc, s1, v32
	.loc	0 53 9 is_stmt 0                ; splitk.hip:53:9
	s_or_b64 s[6:7], vcc, s[6:7]
	.loc	0 54 19 is_stmt 1               ; splitk.hip:54:19
	s_waitcnt vmcnt(0)
	ds_write_b32 v30, v33 offset:8192
	.loc	0 53 29                         ; splitk.hip:53:29
	v_add_u32_e32 v30, 0x400, v30
	.loc	0 53 9 is_stmt 0                ; splitk.hip:53:9
	s_andn2_b64 exec, exec, s[6:7]
	s_cbranch_execnz .LBB0_5
; %bb.6:                                ;   in Loop: Header=BB0_2 Depth=1
	.loc	0 0 9                           ; splitk.hip:0:9
	s_or_b64 exec, exec, s[6:7]
.Ltmp3:
	.file	3 "/opt/rocm/include/hip/amd_detail" "amd_device_functions.h" md5 0x744446047fcba696544ecae8f44800c2
	.loc	3 677 5 is_stmt 1               ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:677:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:56:9 ] ] ]
	s_waitcnt lgkmcnt(0)
	.loc	3 678 5                         ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:678:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:56:9 ] ] ]
	s_barrier
.Ltmp4:
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24
	ds_read_b128 v[34:37], v22
	ds_read_b128 v[38:41], v22 offset:16
	ds_read_b128 v[42:45], v24 offset:128
	ds_read_b128 v[46:49], v24 offset:256
	ds_read_b128 v[50:53], v24 offset:384
	ds_read_b128 v[54:57], v24 offset:16
	ds_read_b128 v[58:61], v22 offset:128
	.loc	0 62 31 is_stmt 0               ; splitk.hip:62:31
	s_waitcnt lgkmcnt(6)
	v_fmac_f32_e32 v18, v34, v30
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v13, v34, v42
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v9, v34, v46
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v5, v34, v50
	v_fmac_f32_e32 v18, v35, v31
	v_fmac_f32_e32 v13, v35, v43
	v_fmac_f32_e32 v9, v35, v47
	v_fmac_f32_e32 v5, v35, v51
	v_fmac_f32_e32 v18, v36, v32
	v_fmac_f32_e32 v13, v36, v44
	v_fmac_f32_e32 v9, v36, v48
	v_fmac_f32_e32 v5, v36, v52
	v_fmac_f32_e32 v18, v37, v33
	v_fmac_f32_e32 v13, v37, v45
	v_fmac_f32_e32 v9, v37, v49
	v_fmac_f32_e32 v5, v37, v53
	ds_read_b128 v[34:37], v22 offset:256
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v16, v58, v30
	v_fmac_f32_e32 v12, v58, v42
	v_fmac_f32_e32 v8, v58, v46
	v_fmac_f32_e32 v4, v58, v50
	v_fmac_f32_e32 v16, v59, v31
	v_fmac_f32_e32 v12, v59, v43
	v_fmac_f32_e32 v8, v59, v47
	v_fmac_f32_e32 v4, v59, v51
	v_fmac_f32_e32 v16, v60, v32
	v_fmac_f32_e32 v12, v60, v44
	v_fmac_f32_e32 v8, v60, v48
	v_fmac_f32_e32 v4, v60, v52
	v_fmac_f32_e32 v16, v61, v33
	v_fmac_f32_e32 v12, v61, v45
	v_fmac_f32_e32 v8, v61, v49
	v_fmac_f32_e32 v4, v61, v53
	ds_read_b128 v[58:61], v23
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v15, v34, v30
	v_fmac_f32_e32 v11, v34, v42
	v_fmac_f32_e32 v7, v34, v46
	v_fmac_f32_e32 v3, v34, v50
	v_fmac_f32_e32 v15, v35, v31
	v_fmac_f32_e32 v11, v35, v43
	v_fmac_f32_e32 v7, v35, v47
	v_fmac_f32_e32 v3, v35, v51
	v_fmac_f32_e32 v15, v36, v32
	v_fmac_f32_e32 v11, v36, v44
	v_fmac_f32_e32 v7, v36, v48
	v_fmac_f32_e32 v3, v36, v52
	v_fmac_f32_e32 v15, v37, v33
	v_fmac_f32_e32 v11, v37, v45
	v_fmac_f32_e32 v7, v37, v49
	v_fmac_f32_e32 v3, v37, v53
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[34:37], v24 offset:144
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v14, v58, v30
	v_fmac_f32_e32 v10, v58, v42
	v_fmac_f32_e32 v6, v58, v46
	v_fmac_f32_e32 v2, v58, v50
	v_fmac_f32_e32 v14, v59, v31
	v_fmac_f32_e32 v10, v59, v43
	v_fmac_f32_e32 v6, v59, v47
	v_fmac_f32_e32 v2, v59, v51
	v_fmac_f32_e32 v14, v60, v32
	v_fmac_f32_e32 v10, v60, v44
	v_fmac_f32_e32 v6, v60, v48
	v_fmac_f32_e32 v2, v60, v52
	v_fmac_f32_e32 v14, v61, v33
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:272
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v10, v61, v45
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[42:45], v24 offset:400
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v6, v61, v49
	v_fmac_f32_e32 v2, v61, v53
	ds_read_b128 v[50:53], v22 offset:272
	ds_read_b128 v[58:61], v23 offset:16
	ds_read_b128 v[46:49], v22 offset:144
	v_fmac_f32_e32 v18, v38, v54
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v13, v38, v34
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v9, v38, v30
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v14, v58, v54
	v_fmac_f32_e32 v10, v58, v34
	v_fmac_f32_e32 v6, v58, v30
	v_fmac_f32_e32 v2, v58, v42
	v_fmac_f32_e32 v14, v59, v55
	v_fmac_f32_e32 v10, v59, v35
	v_fmac_f32_e32 v6, v59, v31
	v_fmac_f32_e32 v2, v59, v43
	v_fmac_f32_e32 v5, v38, v42
	v_fmac_f32_e32 v15, v50, v54
	v_fmac_f32_e32 v11, v50, v34
	v_fmac_f32_e32 v7, v50, v30
	v_fmac_f32_e32 v3, v50, v42
	v_fmac_f32_e32 v14, v60, v56
	v_fmac_f32_e32 v10, v60, v36
	v_fmac_f32_e32 v6, v60, v32
	v_fmac_f32_e32 v2, v60, v44
	v_fmac_f32_e32 v18, v39, v55
	v_fmac_f32_e32 v13, v39, v35
	v_fmac_f32_e32 v9, v39, v31
	v_fmac_f32_e32 v5, v39, v43
	v_fmac_f32_e32 v15, v51, v55
	v_fmac_f32_e32 v11, v51, v35
	v_fmac_f32_e32 v7, v51, v31
	v_fmac_f32_e32 v3, v51, v43
	v_fmac_f32_e32 v14, v61, v57
	v_fmac_f32_e32 v10, v61, v37
	v_fmac_f32_e32 v6, v61, v33
	v_fmac_f32_e32 v2, v61, v45
	ds_read_b128 v[58:61], v22 offset:160
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v16, v46, v54
	v_fmac_f32_e32 v12, v46, v34
	v_fmac_f32_e32 v8, v46, v30
	v_fmac_f32_e32 v4, v46, v42
	v_fmac_f32_e32 v18, v40, v56
	v_fmac_f32_e32 v13, v40, v36
	v_fmac_f32_e32 v9, v40, v32
	v_fmac_f32_e32 v5, v40, v44
	v_fmac_f32_e32 v16, v47, v55
	v_fmac_f32_e32 v12, v47, v35
	v_fmac_f32_e32 v8, v47, v31
	v_fmac_f32_e32 v4, v47, v43
	v_fmac_f32_e32 v15, v52, v56
	v_fmac_f32_e32 v11, v52, v36
	v_fmac_f32_e32 v7, v52, v32
	v_fmac_f32_e32 v3, v52, v44
	v_fmac_f32_e32 v18, v41, v57
	v_fmac_f32_e32 v13, v41, v37
	v_fmac_f32_e32 v9, v41, v33
	v_fmac_f32_e32 v5, v41, v45
	ds_read_b128 v[38:41], v22 offset:32
	v_fmac_f32_e32 v16, v48, v56
	v_fmac_f32_e32 v12, v48, v36
	v_fmac_f32_e32 v8, v48, v32
	v_fmac_f32_e32 v4, v48, v44
	v_fmac_f32_e32 v15, v53, v57
	v_fmac_f32_e32 v11, v53, v37
	v_fmac_f32_e32 v7, v53, v33
	v_fmac_f32_e32 v3, v53, v45
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[50:53], v24 offset:32
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v16, v49, v57
	v_fmac_f32_e32 v12, v49, v37
	v_fmac_f32_e32 v8, v49, v33
	v_fmac_f32_e32 v4, v49, v45
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:160
	ds_read_b128 v[34:37], v24 offset:288
	ds_read_b128 v[42:45], v24 offset:416
	ds_read_b128 v[54:57], v24 offset:48
	ds_read_b128 v[46:49], v22 offset:48
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v18, v38, v50
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v13, v38, v30
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v9, v38, v34
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v5, v38, v42
	v_fmac_f32_e32 v16, v58, v50
	v_fmac_f32_e32 v12, v58, v30
	v_fmac_f32_e32 v8, v58, v34
	v_fmac_f32_e32 v4, v58, v42
	v_fmac_f32_e32 v18, v39, v51
	v_fmac_f32_e32 v13, v39, v31
	v_fmac_f32_e32 v9, v39, v35
	v_fmac_f32_e32 v5, v39, v43
	v_fmac_f32_e32 v16, v59, v51
	v_fmac_f32_e32 v12, v59, v31
	v_fmac_f32_e32 v8, v59, v35
	v_fmac_f32_e32 v4, v59, v43
	v_fmac_f32_e32 v18, v40, v52
	v_fmac_f32_e32 v13, v40, v32
	v_fmac_f32_e32 v9, v40, v36
	v_fmac_f32_e32 v5, v40, v44
	v_fmac_f32_e32 v16, v60, v52
	v_fmac_f32_e32 v12, v60, v32
	v_fmac_f32_e32 v8, v60, v36
	v_fmac_f32_e32 v4, v60, v44
	v_fmac_f32_e32 v18, v41, v53
	v_fmac_f32_e32 v13, v41, v33
	v_fmac_f32_e32 v9, v41, v37
	v_fmac_f32_e32 v5, v41, v45
	ds_read_b128 v[38:41], v22 offset:288
	v_fmac_f32_e32 v16, v61, v53
	v_fmac_f32_e32 v12, v61, v33
	v_fmac_f32_e32 v8, v61, v37
	v_fmac_f32_e32 v4, v61, v45
	ds_read_b128 v[58:61], v23 offset:32
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v15, v38, v50
	v_fmac_f32_e32 v11, v38, v30
	v_fmac_f32_e32 v7, v38, v34
	v_fmac_f32_e32 v3, v38, v42
	s_waitcnt lgkmcnt(0)
	v_fmac_f32_e32 v14, v58, v50
	v_fmac_f32_e32 v10, v58, v30
	v_fmac_f32_e32 v6, v58, v34
	v_fmac_f32_e32 v2, v58, v42
	v_fmac_f32_e32 v15, v39, v51
	v_fmac_f32_e32 v11, v39, v31
	v_fmac_f32_e32 v7, v39, v35
	v_fmac_f32_e32 v3, v39, v43
	v_fmac_f32_e32 v14, v59, v51
	v_fmac_f32_e32 v10, v59, v31
	v_fmac_f32_e32 v6, v59, v35
	v_fmac_f32_e32 v2, v59, v43
	v_fmac_f32_e32 v15, v40, v52
	v_fmac_f32_e32 v11, v40, v32
	v_fmac_f32_e32 v7, v40, v36
	v_fmac_f32_e32 v3, v40, v44
	v_fmac_f32_e32 v14, v60, v52
	v_fmac_f32_e32 v10, v60, v32
	v_fmac_f32_e32 v6, v60, v36
	v_fmac_f32_e32 v2, v60, v44
	v_fmac_f32_e32 v15, v41, v53
	v_fmac_f32_e32 v11, v41, v33
	v_fmac_f32_e32 v7, v41, v37
	v_fmac_f32_e32 v3, v41, v45
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[38:41], v24 offset:176
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v14, v61, v53
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[50:53], v24 offset:304
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v10, v61, v33
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:432
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v6, v61, v37
	v_fmac_f32_e32 v2, v61, v45
	ds_read_b128 v[42:45], v22 offset:304
	ds_read_b128 v[58:61], v23 offset:48
	ds_read_b128 v[34:37], v22 offset:176
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v13, v46, v38
	v_fmac_f32_e32 v18, v46, v54
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v11, v42, v38
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v14, v58, v54
	v_fmac_f32_e32 v10, v58, v38
	v_fmac_f32_e32 v6, v58, v50
	v_fmac_f32_e32 v2, v58, v30
	v_fmac_f32_e32 v14, v59, v55
	v_fmac_f32_e32 v10, v59, v39
	v_fmac_f32_e32 v6, v59, v51
	v_fmac_f32_e32 v2, v59, v31
	v_fmac_f32_e32 v14, v60, v56
	v_fmac_f32_e32 v10, v60, v40
	v_fmac_f32_e32 v6, v60, v52
	v_fmac_f32_e32 v2, v60, v32
	v_fmac_f32_e32 v14, v61, v57
	v_fmac_f32_e32 v10, v61, v41
	v_fmac_f32_e32 v6, v61, v53
	v_fmac_f32_e32 v2, v61, v33
	ds_read_b128 v[58:61], v22 offset:192
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v16, v34, v54
	v_fmac_f32_e32 v12, v34, v38
	v_fmac_f32_e32 v8, v34, v50
	v_fmac_f32_e32 v4, v34, v30
	v_fmac_f32_e32 v9, v46, v50
	v_fmac_f32_e32 v5, v46, v30
	v_fmac_f32_e32 v15, v42, v54
	v_fmac_f32_e32 v7, v42, v50
	v_fmac_f32_e32 v3, v42, v30
	v_fmac_f32_e32 v13, v47, v39
	v_fmac_f32_e32 v16, v35, v55
	v_fmac_f32_e32 v12, v35, v39
	v_fmac_f32_e32 v8, v35, v51
	v_fmac_f32_e32 v4, v35, v31
	v_fmac_f32_e32 v11, v43, v39
	v_fmac_f32_e32 v18, v47, v55
	v_fmac_f32_e32 v9, v47, v51
	v_fmac_f32_e32 v5, v47, v31
	v_fmac_f32_e32 v15, v43, v55
	v_fmac_f32_e32 v7, v43, v51
	v_fmac_f32_e32 v3, v43, v31
	v_fmac_f32_e32 v13, v48, v40
	v_fmac_f32_e32 v16, v36, v56
	v_fmac_f32_e32 v12, v36, v40
	v_fmac_f32_e32 v8, v36, v52
	v_fmac_f32_e32 v4, v36, v32
	v_fmac_f32_e32 v11, v44, v40
	v_fmac_f32_e32 v18, v48, v56
	v_fmac_f32_e32 v9, v48, v52
	v_fmac_f32_e32 v5, v48, v32
	v_fmac_f32_e32 v15, v44, v56
	v_fmac_f32_e32 v7, v44, v52
	v_fmac_f32_e32 v3, v44, v32
	v_fmac_f32_e32 v13, v49, v41
	v_fmac_f32_e32 v16, v37, v57
	v_fmac_f32_e32 v12, v37, v41
	v_fmac_f32_e32 v8, v37, v53
	v_fmac_f32_e32 v4, v37, v33
	v_fmac_f32_e32 v11, v45, v41
	ds_read_b128 v[34:37], v22 offset:64
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[38:41], v24 offset:64
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v18, v49, v57
	v_fmac_f32_e32 v9, v49, v53
	v_fmac_f32_e32 v5, v49, v33
	v_fmac_f32_e32 v15, v45, v57
	v_fmac_f32_e32 v7, v45, v53
	v_fmac_f32_e32 v3, v45, v33
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:192
	ds_read_b128 v[42:45], v22 offset:80
	ds_read_b128 v[46:49], v24 offset:320
	ds_read_b128 v[50:53], v24 offset:448
	ds_read_b128 v[54:57], v24 offset:80
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v18, v34, v38
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v13, v34, v30
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v9, v34, v46
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v5, v34, v50
	v_fmac_f32_e32 v16, v58, v38
	v_fmac_f32_e32 v12, v58, v30
	v_fmac_f32_e32 v8, v58, v46
	v_fmac_f32_e32 v4, v58, v50
	v_fmac_f32_e32 v18, v35, v39
	v_fmac_f32_e32 v13, v35, v31
	v_fmac_f32_e32 v9, v35, v47
	v_fmac_f32_e32 v5, v35, v51
	v_fmac_f32_e32 v16, v59, v39
	v_fmac_f32_e32 v12, v59, v31
	v_fmac_f32_e32 v8, v59, v47
	v_fmac_f32_e32 v4, v59, v51
	v_fmac_f32_e32 v18, v36, v40
	v_fmac_f32_e32 v13, v36, v32
	v_fmac_f32_e32 v9, v36, v48
	v_fmac_f32_e32 v5, v36, v52
	v_fmac_f32_e32 v16, v60, v40
	v_fmac_f32_e32 v12, v60, v32
	v_fmac_f32_e32 v8, v60, v48
	v_fmac_f32_e32 v4, v60, v52
	v_fmac_f32_e32 v18, v37, v41
	v_fmac_f32_e32 v13, v37, v33
	v_fmac_f32_e32 v9, v37, v49
	v_fmac_f32_e32 v5, v37, v53
	ds_read_b128 v[34:37], v22 offset:320
	v_fmac_f32_e32 v16, v61, v41
	v_fmac_f32_e32 v12, v61, v33
	v_fmac_f32_e32 v8, v61, v49
	v_fmac_f32_e32 v4, v61, v53
	ds_read_b128 v[58:61], v23 offset:64
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v15, v34, v38
	v_fmac_f32_e32 v11, v34, v30
	v_fmac_f32_e32 v7, v34, v46
	v_fmac_f32_e32 v3, v34, v50
	s_waitcnt lgkmcnt(0)
	v_fmac_f32_e32 v14, v58, v38
	v_fmac_f32_e32 v10, v58, v30
	v_fmac_f32_e32 v6, v58, v46
	v_fmac_f32_e32 v2, v58, v50
	v_fmac_f32_e32 v15, v35, v39
	v_fmac_f32_e32 v11, v35, v31
	v_fmac_f32_e32 v7, v35, v47
	v_fmac_f32_e32 v3, v35, v51
	v_fmac_f32_e32 v14, v59, v39
	v_fmac_f32_e32 v10, v59, v31
	v_fmac_f32_e32 v6, v59, v47
	v_fmac_f32_e32 v2, v59, v51
	v_fmac_f32_e32 v15, v36, v40
	v_fmac_f32_e32 v11, v36, v32
	v_fmac_f32_e32 v7, v36, v48
	v_fmac_f32_e32 v3, v36, v52
	v_fmac_f32_e32 v14, v60, v40
	v_fmac_f32_e32 v10, v60, v32
	v_fmac_f32_e32 v6, v60, v48
	v_fmac_f32_e32 v2, v60, v52
	v_fmac_f32_e32 v15, v37, v41
	v_fmac_f32_e32 v11, v37, v33
	v_fmac_f32_e32 v7, v37, v49
	v_fmac_f32_e32 v3, v37, v53
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[34:37], v24 offset:208
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v14, v61, v41
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[38:41], v24 offset:336
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v10, v61, v33
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:464
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v6, v61, v49
	v_fmac_f32_e32 v2, v61, v53
	ds_read_b128 v[50:53], v22 offset:336
	ds_read_b128 v[58:61], v23 offset:80
	ds_read_b128 v[46:49], v22 offset:208
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v13, v42, v34
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v9, v42, v38
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v11, v50, v34
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v14, v58, v54
	v_fmac_f32_e32 v10, v58, v34
	v_fmac_f32_e32 v6, v58, v38
	v_fmac_f32_e32 v2, v58, v30
	v_fmac_f32_e32 v14, v59, v55
	v_fmac_f32_e32 v10, v59, v35
	v_fmac_f32_e32 v6, v59, v39
	v_fmac_f32_e32 v2, v59, v31
	v_fmac_f32_e32 v14, v60, v56
	v_fmac_f32_e32 v10, v60, v36
	v_fmac_f32_e32 v6, v60, v40
	v_fmac_f32_e32 v2, v60, v32
	v_fmac_f32_e32 v7, v50, v38
	v_fmac_f32_e32 v14, v61, v57
	v_fmac_f32_e32 v10, v61, v37
	v_fmac_f32_e32 v6, v61, v41
	v_fmac_f32_e32 v2, v61, v33
	ds_read_b128 v[58:61], v22 offset:224
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v12, v46, v34
	v_fmac_f32_e32 v8, v46, v38
	v_fmac_f32_e32 v18, v42, v54
	v_fmac_f32_e32 v5, v42, v30
	v_fmac_f32_e32 v16, v46, v54
	v_fmac_f32_e32 v4, v46, v30
	v_fmac_f32_e32 v15, v50, v54
	v_fmac_f32_e32 v3, v50, v30
	v_fmac_f32_e32 v13, v43, v35
	v_fmac_f32_e32 v9, v43, v39
	v_fmac_f32_e32 v12, v47, v35
	v_fmac_f32_e32 v8, v47, v39
	v_fmac_f32_e32 v11, v51, v35
	v_fmac_f32_e32 v7, v51, v39
	v_fmac_f32_e32 v18, v43, v55
	v_fmac_f32_e32 v5, v43, v31
	v_fmac_f32_e32 v16, v47, v55
	v_fmac_f32_e32 v4, v47, v31
	v_fmac_f32_e32 v15, v51, v55
	v_fmac_f32_e32 v3, v51, v31
	v_fmac_f32_e32 v13, v44, v36
	v_fmac_f32_e32 v9, v44, v40
	v_fmac_f32_e32 v12, v48, v36
	v_fmac_f32_e32 v8, v48, v40
	v_fmac_f32_e32 v11, v52, v36
	v_fmac_f32_e32 v7, v52, v40
	v_fmac_f32_e32 v18, v44, v56
	v_fmac_f32_e32 v5, v44, v32
	v_fmac_f32_e32 v16, v48, v56
	v_fmac_f32_e32 v4, v48, v32
	v_fmac_f32_e32 v15, v52, v56
	v_fmac_f32_e32 v3, v52, v32
	v_fmac_f32_e32 v13, v45, v37
	v_fmac_f32_e32 v9, v45, v41
	v_fmac_f32_e32 v12, v49, v37
	v_fmac_f32_e32 v8, v49, v41
	v_fmac_f32_e32 v11, v53, v37
	v_fmac_f32_e32 v7, v53, v41
	ds_read_b128 v[34:37], v22 offset:96
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[38:41], v24 offset:96
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v18, v45, v57
	v_fmac_f32_e32 v5, v45, v33
	v_fmac_f32_e32 v16, v49, v57
	v_fmac_f32_e32 v4, v49, v33
	v_fmac_f32_e32 v15, v53, v57
	v_fmac_f32_e32 v3, v53, v33
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:224
	ds_read_b128 v[42:45], v22 offset:112
	ds_read_b128 v[46:49], v24 offset:352
	ds_read_b128 v[50:53], v24 offset:480
	ds_read_b128 v[54:57], v24 offset:112
	.loc	0 62 31                         ; splitk.hip:62:31
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v18, v34, v38
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v13, v34, v30
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v9, v34, v46
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v5, v34, v50
	v_fmac_f32_e32 v16, v58, v38
	v_fmac_f32_e32 v12, v58, v30
	v_fmac_f32_e32 v8, v58, v46
	v_fmac_f32_e32 v4, v58, v50
	v_fmac_f32_e32 v18, v35, v39
	v_fmac_f32_e32 v13, v35, v31
	v_fmac_f32_e32 v9, v35, v47
	v_fmac_f32_e32 v5, v35, v51
	v_fmac_f32_e32 v16, v59, v39
	v_fmac_f32_e32 v12, v59, v31
	v_fmac_f32_e32 v8, v59, v47
	v_fmac_f32_e32 v4, v59, v51
	v_fmac_f32_e32 v18, v36, v40
	v_fmac_f32_e32 v13, v36, v32
	v_fmac_f32_e32 v9, v36, v48
	v_fmac_f32_e32 v5, v36, v52
	v_fmac_f32_e32 v16, v60, v40
	v_fmac_f32_e32 v12, v60, v32
	v_fmac_f32_e32 v8, v60, v48
	v_fmac_f32_e32 v4, v60, v52
	v_fmac_f32_e32 v18, v37, v41
	v_fmac_f32_e32 v13, v37, v33
	v_fmac_f32_e32 v9, v37, v49
	v_fmac_f32_e32 v5, v37, v53
	ds_read_b128 v[34:37], v22 offset:352
	v_fmac_f32_e32 v16, v61, v41
	v_fmac_f32_e32 v12, v61, v33
	v_fmac_f32_e32 v8, v61, v49
	v_fmac_f32_e32 v4, v61, v53
	ds_read_b128 v[58:61], v23 offset:96
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v15, v34, v38
	v_fmac_f32_e32 v11, v34, v30
	v_fmac_f32_e32 v7, v34, v46
	v_fmac_f32_e32 v3, v34, v50
	s_waitcnt lgkmcnt(0)
	v_fmac_f32_e32 v14, v58, v38
	v_fmac_f32_e32 v10, v58, v30
	v_fmac_f32_e32 v6, v58, v46
	v_fmac_f32_e32 v2, v58, v50
	v_fmac_f32_e32 v15, v35, v39
	v_fmac_f32_e32 v11, v35, v31
	v_fmac_f32_e32 v7, v35, v47
	v_fmac_f32_e32 v3, v35, v51
	v_fmac_f32_e32 v14, v59, v39
	v_fmac_f32_e32 v10, v59, v31
	v_fmac_f32_e32 v6, v59, v47
	v_fmac_f32_e32 v2, v59, v51
	v_fmac_f32_e32 v15, v36, v40
	v_fmac_f32_e32 v11, v36, v32
	v_fmac_f32_e32 v7, v36, v48
	v_fmac_f32_e32 v3, v36, v52
	v_fmac_f32_e32 v14, v60, v40
	v_fmac_f32_e32 v10, v60, v32
	v_fmac_f32_e32 v6, v60, v48
	v_fmac_f32_e32 v2, v60, v52
	v_fmac_f32_e32 v15, v37, v41
	v_fmac_f32_e32 v11, v37, v33
	v_fmac_f32_e32 v7, v37, v49
	v_fmac_f32_e32 v3, v37, v53
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[34:37], v24 offset:240
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v14, v61, v41
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[38:41], v24 offset:368
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v10, v61, v33
	.loc	0 62 59                         ; splitk.hip:62:59
	ds_read_b128 v[30:33], v24 offset:496
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v6, v61, v49
	ds_read_b128 v[46:49], v22 offset:240
	v_fmac_f32_e32 v2, v61, v53
	ds_read_b128 v[50:53], v22 offset:368
	ds_read_b128 v[58:61], v23 offset:112
	v_fmac_f32_e32 v18, v42, v54
	s_waitcnt lgkmcnt(5)
	v_fmac_f32_e32 v13, v42, v34
	s_waitcnt lgkmcnt(4)
	v_fmac_f32_e32 v9, v42, v38
	s_waitcnt lgkmcnt(3)
	v_fmac_f32_e32 v5, v42, v30
	s_waitcnt lgkmcnt(2)
	v_fmac_f32_e32 v16, v46, v54
	v_fmac_f32_e32 v12, v46, v34
	v_fmac_f32_e32 v8, v46, v38
	v_fmac_f32_e32 v4, v46, v30
	s_waitcnt lgkmcnt(1)
	v_fmac_f32_e32 v15, v50, v54
	v_fmac_f32_e32 v11, v50, v34
	v_fmac_f32_e32 v7, v50, v38
	v_fmac_f32_e32 v3, v50, v30
	s_waitcnt lgkmcnt(0)
	v_fmac_f32_e32 v14, v58, v54
	v_fmac_f32_e32 v10, v58, v34
	v_fmac_f32_e32 v6, v58, v38
	v_fmac_f32_e32 v2, v58, v30
	v_fmac_f32_e32 v18, v43, v55
	v_fmac_f32_e32 v13, v43, v35
	v_fmac_f32_e32 v9, v43, v39
	v_fmac_f32_e32 v5, v43, v31
	v_fmac_f32_e32 v16, v47, v55
	v_fmac_f32_e32 v12, v47, v35
	v_fmac_f32_e32 v8, v47, v39
	v_fmac_f32_e32 v4, v47, v31
	v_fmac_f32_e32 v15, v51, v55
	v_fmac_f32_e32 v11, v51, v35
	v_fmac_f32_e32 v7, v51, v39
	v_fmac_f32_e32 v3, v51, v31
	v_fmac_f32_e32 v14, v59, v55
	v_fmac_f32_e32 v10, v59, v35
	v_fmac_f32_e32 v6, v59, v39
	v_fmac_f32_e32 v2, v59, v31
	v_fmac_f32_e32 v18, v44, v56
	v_fmac_f32_e32 v13, v44, v36
	v_fmac_f32_e32 v9, v44, v40
	v_fmac_f32_e32 v5, v44, v32
	v_fmac_f32_e32 v16, v48, v56
	v_fmac_f32_e32 v12, v48, v36
	v_fmac_f32_e32 v8, v48, v40
	v_fmac_f32_e32 v4, v48, v32
	v_fmac_f32_e32 v15, v52, v56
	v_fmac_f32_e32 v11, v52, v36
	v_fmac_f32_e32 v7, v52, v40
	v_fmac_f32_e32 v3, v52, v32
	v_fmac_f32_e32 v14, v60, v56
	v_fmac_f32_e32 v10, v60, v36
	v_fmac_f32_e32 v6, v60, v40
	v_fmac_f32_e32 v2, v60, v32
	.loc	0 49 36 is_stmt 1               ; splitk.hip:49:36
	s_add_i32 s15, s15, 32
	.loc	0 62 31                         ; splitk.hip:62:31
	v_fmac_f32_e32 v18, v45, v57
	v_fmac_f32_e32 v13, v45, v37
	v_fmac_f32_e32 v9, v45, v41
	v_fmac_f32_e32 v5, v45, v33
	v_fmac_f32_e32 v16, v49, v57
	v_fmac_f32_e32 v12, v49, v37
	v_fmac_f32_e32 v8, v49, v41
	v_fmac_f32_e32 v4, v49, v33
	v_fmac_f32_e32 v15, v53, v57
	v_fmac_f32_e32 v11, v53, v37
	v_fmac_f32_e32 v7, v53, v41
	v_fmac_f32_e32 v3, v53, v33
	v_fmac_f32_e32 v14, v61, v57
	v_fmac_f32_e32 v10, v61, v37
	v_fmac_f32_e32 v6, v61, v41
	v_fmac_f32_e32 v2, v61, v33
	.loc	0 49 26                         ; splitk.hip:49:26
	s_cmp_ge_i32 s15, s17
.Ltmp5:
	.loc	3 678 5                         ; /opt/rocm/include/hip/amd_detail/amd_device_functions.h:678:5 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:693:50 @[ /opt/rocm/include/hip/amd_detail/amd_device_functions.h:696:3 @[ splitk.hip:66:9 ] ] ]
	s_barrier
.Ltmp6:
	.loc	0 49 5                          ; splitk.hip:49:5
	s_cbranch_scc0 .LBB0_2
.LBB0_7:
.Ltmp7:
	.loc	1 254 58                        ; /opt/rocm/include/hip/amd_detail/amd_hip_runtime.h:254:58 @[ /opt/rocm/include/hip/amd_detail/amd_hip_runtime.h:282:27 @[ splitk.hip:25:22 ] ]
	s_load_dwordx2 s[0:1], s[4:5], 0x38
	s_load_dwordx2 s[14:15], s[4:5], 0x28
	v_or_b32_e32 v20, s16, v19
	v_ashrrev_i32_e32 v0, 31, v20
	v_cmp_gt_i32_e64 s[6:7], s13, v20
.Ltmp8:
	.loc	0 32 23                         ; splitk.hip:32:23
	s_waitcnt lgkmcnt(0)
	s_mul_i32 s1, s1, s8
	s_mul_hi_u32 s2, s0, s8
	s_add_i32 s1, s2, s1
	v_mul_lo_u32 v19, s14, v0
	v_mul_lo_u32 v1, s15, v20
	v_mad_u64_u32 v[21:22], s[2:3], s14, v20, 0
	s_mul_i32 s0, s0, s8
	.loc	0 32 9 is_stmt 0                ; splitk.hip:32:9
	s_lshl_b64 s[0:1], s[0:1], 2
	s_add_u32 s16, s10, s0
	v_add3_u32 v22, v22, v19, v1
	v_lshlrev_b64 v[21:22], 2, v[21:22]
	s_addc_u32 s17, s11, s1
	v_add_u32_e32 v0, s9, v17
	v_mov_b32_e32 v1, s17
	v_add_co_u32_e32 v17, vcc, s16, v21
	v_addc_co_u32_e32 v21, vcc, v1, v22, vcc
	.loc	0 76 19 is_stmt 1               ; splitk.hip:76:19
	v_cmp_gt_i32_e32 vcc, s12, v0
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b64 s[0:1], vcc, s[6:7]
	v_ashrrev_i32_e32 v1, 31, v0
	s_and_saveexec_b64 s[2:3], s[0:1]
	s_cbranch_execz .LBB0_9
; %bb.8:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[22:23], 2, v[0:1]
	v_add_co_u32_e64 v22, s[0:1], v17, v22
	v_addc_co_u32_e64 v23, s[0:1], v21, v23, s[0:1]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[22:23], v18, off
.LBB0_9:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[2:3]
	.loc	0 74 37 is_stmt 1               ; splitk.hip:74:37
	v_or_b32_e32 v18, 1, v0
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e64 s[0:1], s12, v18
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b64 s[2:3], s[0:1], s[6:7]
	s_and_saveexec_b64 s[4:5], s[2:3]
	s_cbranch_execz .LBB0_11
; %bb.10:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[22:23], 2, v[0:1]
	v_add_co_u32_e64 v22, s[2:3], v17, v22
	v_addc_co_u32_e64 v23, s[2:3], v21, v23, s[2:3]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[22:23], v16, off offset:4
.LBB0_11:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[4:5]
	.loc	0 74 37 is_stmt 1               ; splitk.hip:74:37
	v_or_b32_e32 v16, 2, v0
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e64 s[2:3], s12, v16
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b64 s[4:5], s[2:3], s[6:7]
	s_and_saveexec_b64 s[8:9], s[4:5]
	s_cbranch_execz .LBB0_13
; %bb.12:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[22:23], 2, v[0:1]
	v_add_co_u32_e64 v22, s[4:5], v17, v22
	v_addc_co_u32_e64 v23, s[4:5], v21, v23, s[4:5]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[22:23], v15, off offset:8
.LBB0_13:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[8:9]
	.loc	0 74 37 is_stmt 1               ; splitk.hip:74:37
	v_or_b32_e32 v15, 3, v0
	.loc	0 76 19                         ; splitk.hip:76:19
	v_cmp_gt_i32_e64 s[4:5], s12, v15
	.loc	0 76 23 is_stmt 0               ; splitk.hip:76:23
	s_and_b64 s[6:7], s[4:5], s[6:7]
	s_and_saveexec_b64 s[8:9], s[6:7]
	s_cbranch_execz .LBB0_15
; %bb.14:
	.loc	0 77 17 is_stmt 1               ; splitk.hip:77:17
	v_lshlrev_b64 v[15:16], 2, v[0:1]
	v_add_co_u32_e64 v15, s[6:7], v17, v15
	v_addc_co_u32_e64 v16, s[6:7], v21, v16, s[6:7]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[15:16], v14, off offset:12
.LBB0_15:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[8:9]
	v_or_b32_e32 v16, 1, v20
	v_mul_lo_u32 v17, s15, v16
	v_mad_u64_u32 v[14:15], s[6:7], s14, v16, 0
	v_mov_b32_e32 v18, s17
	v_cmp_gt_i32_e64 s[6:7], s13, v16
	v_add3_u32 v15, v15, v19, v17
	v_lshlrev_b64 v[14:15], 2, v[14:15]
	v_add_co_u32_e64 v14, s[8:9], s16, v14
	v_addc_co_u32_e64 v15, s[8:9], v18, v15, s[8:9]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], vcc, s[6:7]
	s_and_saveexec_b64 s[10:11], s[8:9]
	s_cbranch_execz .LBB0_17
; %bb.16:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[16:17], 2, v[0:1]
	v_add_co_u32_e64 v16, s[8:9], v14, v16
	v_addc_co_u32_e64 v17, s[8:9], v15, v17, s[8:9]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[16:17], v13, off
.LBB0_17:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[10:11]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], s[0:1], s[6:7]
	s_and_saveexec_b64 s[10:11], s[8:9]
	s_cbranch_execz .LBB0_19
; %bb.18:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[16:17], 2, v[0:1]
	v_add_co_u32_e64 v16, s[8:9], v14, v16
	v_addc_co_u32_e64 v17, s[8:9], v15, v17, s[8:9]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[16:17], v12, off offset:4
.LBB0_19:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[10:11]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], s[2:3], s[6:7]
	s_and_saveexec_b64 s[10:11], s[8:9]
	s_cbranch_execz .LBB0_21
; %bb.20:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[12:13], 2, v[0:1]
	v_add_co_u32_e64 v12, s[8:9], v14, v12
	v_addc_co_u32_e64 v13, s[8:9], v15, v13, s[8:9]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[12:13], v11, off offset:8
.LBB0_21:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[10:11]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[6:7], s[4:5], s[6:7]
	s_and_saveexec_b64 s[8:9], s[6:7]
	s_cbranch_execz .LBB0_23
; %bb.22:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[11:12], 2, v[0:1]
	v_add_co_u32_e64 v11, s[6:7], v14, v11
	v_addc_co_u32_e64 v12, s[6:7], v15, v12, s[6:7]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[11:12], v10, off offset:12
.LBB0_23:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[8:9]
	v_or_b32_e32 v12, 2, v20
	v_mul_lo_u32 v13, s15, v12
	v_mad_u64_u32 v[10:11], s[6:7], s14, v12, 0
	v_mov_b32_e32 v14, s17
	v_cmp_gt_i32_e64 s[6:7], s13, v12
	v_add3_u32 v11, v11, v19, v13
	v_lshlrev_b64 v[10:11], 2, v[10:11]
	v_add_co_u32_e64 v10, s[8:9], s16, v10
	v_addc_co_u32_e64 v11, s[8:9], v14, v11, s[8:9]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], vcc, s[6:7]
	s_and_saveexec_b64 s[10:11], s[8:9]
	s_cbranch_execz .LBB0_25
; %bb.24:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[12:13], 2, v[0:1]
	v_add_co_u32_e64 v12, s[8:9], v10, v12
	v_addc_co_u32_e64 v13, s[8:9], v11, v13, s[8:9]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[12:13], v9, off
.LBB0_25:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[10:11]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], s[0:1], s[6:7]
	s_and_saveexec_b64 s[10:11], s[8:9]
	s_cbranch_execz .LBB0_27
; %bb.26:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[12:13], 2, v[0:1]
	v_add_co_u32_e64 v12, s[8:9], v10, v12
	v_addc_co_u32_e64 v13, s[8:9], v11, v13, s[8:9]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[12:13], v8, off offset:4
.LBB0_27:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[10:11]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], s[2:3], s[6:7]
	s_and_saveexec_b64 s[10:11], s[8:9]
	s_cbranch_execz .LBB0_29
; %bb.28:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[8:9], 2, v[0:1]
	v_add_co_u32_e64 v8, s[8:9], v10, v8
	v_addc_co_u32_e64 v9, s[8:9], v11, v9, s[8:9]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[8:9], v7, off offset:8
.LBB0_29:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[10:11]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[6:7], s[4:5], s[6:7]
	s_and_saveexec_b64 s[8:9], s[6:7]
	s_cbranch_execz .LBB0_31
; %bb.30:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[7:8], 2, v[0:1]
	v_add_co_u32_e64 v7, s[6:7], v10, v7
	v_addc_co_u32_e64 v8, s[6:7], v11, v8, s[6:7]
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[7:8], v6, off offset:12
.LBB0_31:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[8:9]
	v_or_b32_e32 v8, 3, v20
	v_mul_lo_u32 v9, s15, v8
	v_mad_u64_u32 v[6:7], s[6:7], s14, v8, 0
	v_mov_b32_e32 v10, s17
	v_cmp_gt_i32_e64 s[6:7], s13, v8
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[10:11], vcc, s[6:7]
	v_add3_u32 v7, v7, v19, v9
	v_lshlrev_b64 v[6:7], 2, v[6:7]
	v_add_co_u32_e64 v6, s[8:9], s16, v6
	v_addc_co_u32_e64 v7, s[8:9], v10, v7, s[8:9]
	s_and_saveexec_b64 s[8:9], s[10:11]
	s_cbranch_execz .LBB0_33
; %bb.32:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[8:9], 2, v[0:1]
	v_add_co_u32_e32 v8, vcc, v6, v8
	v_addc_co_u32_e32 v9, vcc, v7, v9, vcc
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[8:9], v5, off
.LBB0_33:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[8:9]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[8:9], s[0:1], s[6:7]
	s_and_saveexec_b64 s[0:1], s[8:9]
	s_cbranch_execz .LBB0_35
; %bb.34:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[8:9], 2, v[0:1]
	v_add_co_u32_e32 v8, vcc, v6, v8
	v_addc_co_u32_e32 v9, vcc, v7, v9, vcc
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[8:9], v4, off offset:4
.LBB0_35:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[0:1]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[2:3], s[2:3], s[6:7]
	s_and_saveexec_b64 s[0:1], s[2:3]
	s_cbranch_execz .LBB0_37
; %bb.36:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[4:5], 2, v[0:1]
	v_add_co_u32_e32 v4, vcc, v6, v4
	v_addc_co_u32_e32 v5, vcc, v7, v5, vcc
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[4:5], v3, off offset:8
.LBB0_37:
	.loc	0 0 46                          ; splitk.hip:0:46
	s_or_b64 exec, exec, s[0:1]
	.loc	0 76 23 is_stmt 1               ; splitk.hip:76:23
	s_and_b64 s[0:1], s[4:5], s[6:7]
	s_and_saveexec_b64 s[2:3], s[0:1]
	s_cbranch_execz .LBB0_39
; %bb.38:
	.loc	0 77 17                         ; splitk.hip:77:17
	v_lshlrev_b64 v[0:1], 2, v[0:1]
	v_add_co_u32_e32 v0, vcc, v6, v0
	v_addc_co_u32_e32 v1, vcc, v7, v1, vcc
	.loc	0 77 46 is_stmt 0               ; splitk.hip:77:46
	global_store_dword v[0:1], v2, off offset:12
.LBB0_39:
	.loc	0 81 1 is_stmt 1                ; splitk.hip:81:1
	s_endpgm
.Ltmp9:
.Lfunc_end0:
	.size	splitk_kernel, .Lfunc_end0-splitk_kernel
	.cfi_endproc
	.section	.rodata,"a",@progbits
	.p2align	6, 0x0
	.amdhsa_kernel splitk_kernel
		.amdhsa_group_segment_fixed_size 16384
		.amdhsa_private_segment_fixed_size 0
		.amdhsa_kernarg_size 64
		.amdhsa_user_sgpr_count 6
		.amdhsa_user_sgpr_private_segment_buffer 1
		.amdhsa_user_sgpr_dispatch_ptr 0
		.amdhsa_user_sgpr_queue_ptr 0
		.amdhsa_user_sgpr_kernarg_segment_ptr 1
		.amdhsa_user_sgpr_dispatch_id 0
		.amdhsa_user_sgpr_flat_scratch_init 0
		.amdhsa_user_sgpr_private_segment_size 0
		.amdhsa_uses_dynamic_stack 0
		.amdhsa_system_sgpr_private_segment_wavefront_offset 0
		.amdhsa_system_sgpr_workgroup_id_x 1
		.amdhsa_system_sgpr_workgroup_id_y 1
		.amdhsa_system_sgpr_workgroup_id_z 1
		.amdhsa_system_sgpr_workgroup_info 0
		.amdhsa_system_vgpr_workitem_id 0
		.amdhsa_next_free_vgpr 62
		.amdhsa_next_free_sgpr 98
		.amdhsa_reserve_vcc 1
		.amdhsa_reserve_flat_scratch 0
		.amdhsa_float_round_mode_32 0
		.amdhsa_float_round_mode_16_64 0
		.amdhsa_float_denorm_mode_32 3
		.amdhsa_float_denorm_mode_16_64 3
		.amdhsa_dx10_clamp 1
		.amdhsa_ieee_mode 1
		.amdhsa_fp16_overflow 0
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
	.set .Lsplitk_kernel.num_vgpr, 62
	.set .Lsplitk_kernel.num_agpr, 0
	.set .Lsplitk_kernel.numbered_sgpr, 20
	.set .Lsplitk_kernel.num_named_barrier, 0
	.set .Lsplitk_kernel.private_seg_size, 0
	.set .Lsplitk_kernel.uses_vcc, 1
	.set .Lsplitk_kernel.uses_flat_scratch, 0
	.set .Lsplitk_kernel.has_dyn_sized_stack, 0
	.set .Lsplitk_kernel.has_recursion, 0
	.set .Lsplitk_kernel.has_indirect_call, 0
	.section	.AMDGPU.csdata,"",@progbits
; Kernel info:
; codeLenInByte = 4372
; TotalNumSgprs: 24
; NumVgprs: 62
; ScratchSize: 0
; MemoryBound: 0
; FloatMode: 240
; IeeeMode: 1
; LDSByteSize: 16384 bytes/workgroup (compile time only)
; SGPRBlocks: 12
; VGPRBlocks: 15
; NumSGPRsForWavesPerEU: 102
; NumVGPRsForWavesPerEU: 62
; Occupancy: 4
; WaveLimiterHint : 0
; COMPUTE_PGM_RSRC2:SCRATCH_EN: 0
; COMPUTE_PGM_RSRC2:USER_SGPR: 6
; COMPUTE_PGM_RSRC2:TRAP_HANDLER: 0
; COMPUTE_PGM_RSRC2:TGID_X_EN: 1
; COMPUTE_PGM_RSRC2:TGID_Y_EN: 1
; COMPUTE_PGM_RSRC2:TGID_Z_EN: 1
; COMPUTE_PGM_RSRC2:TIDIG_COMP_CNT: 0
	.section	.AMDGPU.gpr_maximums,"",@progbits
	.set amdgpu.max_num_vgpr, 0
	.set amdgpu.max_num_agpr, 0
	.set amdgpu.max_num_sgpr, 0
	.set amdgpu.max_num_named_barrier, 0
	.section	.AMDGPU.csdata,"",@progbits
	.type	__hip_cuid_435b3d210134c905,@object ; @__hip_cuid_435b3d210134c905
	.section	.bss,"aw",@nobits
	.globl	__hip_cuid_435b3d210134c905
__hip_cuid_435b3d210134c905:
	.byte	0                               ; 0x0
	.size	__hip_cuid_435b3d210134c905, 1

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
	.long	.Ltmp4-.Ltmp3                   ; DW_AT_high_pc
	.byte	0                               ; DW_AT_call_file
	.byte	56                              ; DW_AT_call_line
	.byte	9                               ; DW_AT_call_column
	.byte	8                               ; Abbrev [8] 0x68:0x1d DW_TAG_inlined_subroutine
	.long	47                              ; DW_AT_abstract_origin
	.byte	2                               ; DW_AT_low_pc
	.long	.Ltmp4-.Ltmp3                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	696                             ; DW_AT_call_line
	.byte	3                               ; DW_AT_call_column
	.byte	9                               ; Abbrev [9] 0x76:0xe DW_TAG_inlined_subroutine
	.long	45                              ; DW_AT_abstract_origin
	.byte	2                               ; DW_AT_low_pc
	.long	.Ltmp4-.Ltmp3                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	693                             ; DW_AT_call_line
	.byte	50                              ; DW_AT_call_column
	.byte	0                               ; End Of Children Mark
	.byte	0                               ; End Of Children Mark
	.byte	7                               ; Abbrev [7] 0x86:0x2b DW_TAG_inlined_subroutine
	.long	49                              ; DW_AT_abstract_origin
	.byte	3                               ; DW_AT_low_pc
	.long	.Ltmp6-.Ltmp5                   ; DW_AT_high_pc
	.byte	0                               ; DW_AT_call_file
	.byte	66                              ; DW_AT_call_line
	.byte	9                               ; DW_AT_call_column
	.byte	8                               ; Abbrev [8] 0x93:0x1d DW_TAG_inlined_subroutine
	.long	47                              ; DW_AT_abstract_origin
	.byte	3                               ; DW_AT_low_pc
	.long	.Ltmp6-.Ltmp5                   ; DW_AT_high_pc
	.byte	3                               ; DW_AT_call_file
	.short	696                             ; DW_AT_call_line
	.byte	3                               ; DW_AT_call_column
	.byte	9                               ; Abbrev [9] 0xa1:0xe DW_TAG_inlined_subroutine
	.long	45                              ; DW_AT_abstract_origin
	.byte	3                               ; DW_AT_low_pc
	.long	.Ltmp6-.Ltmp5                   ; DW_AT_high_pc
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
	.uleb128 .Ltmp7-.Lfunc_begin0           ;   starting offset
	.uleb128 .Ltmp8-.Lfunc_begin0           ;   ending offset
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
	.quad	.Ltmp3
	.quad	.Ltmp5
.Ldebug_addr_end0:
	.ident	"AMD clang version 23.0.0git (https://github.com/ROCm/llvm-project.git 46fcb339fb61119b337f973c7ca9e710a319fdd0+PATCHED:440716f8b87be9d8e20ed910e10e5b6d14d57cf6)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
	.addrsig_sym __hip_cuid_435b3d210134c905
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
    .sgpr_count:     24
    .sgpr_spill_count: 0
    .symbol:         splitk_kernel.kd
    .uniform_work_group_size: 1
    .uses_dynamic_stack: false
    .vgpr_count:     62
    .vgpr_spill_count: 0
    .wavefront_size: 64
amdhsa.target:   amdgcn-amd-amdhsa--gfx906
amdhsa.version:
  - 1
  - 2
...

	.end_amdgpu_metadata
	.section	.debug_line,"",@progbits
.Lline_table_start0:
