; The same loop with the wait the other one is missing: lgkmcnt(0) at the
; top of the body drains the read the previous iteration issued.
; Hand-written. The load sits at the bottom of the loop body and the use at
; the top, so the hazard only exists on the second iteration and later. A
; scan of each block on its own sees nothing: the pending state has to
; travel along the back edge before the use looks wrong. This is the case
; that needs the fixpoint rather than one pass.
	.amdgcn_target "amdgcn-amd-amdhsa--gfx906"
	.text
loop_carried:                           ; @loop_carried
; %bb.0:
	.file	0 "/fix" "loop_carried.hip"
	.loc	0 3 1
	s_load_dword s0, s[4:5], 0x8
	s_waitcnt lgkmcnt(0)
	.loc	0 4 1
	v_mov_b32_e32 v0, 0
	v_mov_b32_e32 v1, 0
	v_mov_b32_e32 v4, 0
	v_mov_b32_e32 v5, 0
.LBB0_1:
	.loc	0 6 1
	s_waitcnt lgkmcnt(0)
	v_add_f32_e32 v2, 1.0, v1
	.loc	0 7 1
	ds_read_b32 v1, v0
	.loc	0 8 1
	s_add_i32 s0, s0, -1
	s_cmp_eq_u32 s0, 0
	s_cbranch_scc0 .LBB0_1
; %bb.2:
	.loc	0 10 1
	s_waitcnt lgkmcnt(0)
	global_store_dword v[4:5], v2, off
	s_endpgm
.Lfunc_end0:
