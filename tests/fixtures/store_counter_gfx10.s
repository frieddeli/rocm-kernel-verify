; Hand-written, and the same instructions in both files. Only the target
; differs. A load is issued, then a store, then `s_waitcnt vmcnt(1)`, then
; the loaded register is read.
;
; On gfx10 and gfx11 the store counts in vscnt, so the load is the only
; thing in vmcnt. vmcnt(1) allows one operation to remain outstanding, and
; that one is the load. The read is too early.
	.amdgcn_target "amdgcn-amd-amdhsa--gfx1100"
	.text
store_counter:                          ; @store_counter
; %bb.0:
	.file	0 "/fix" "store_counter.hip"
	.loc	0 3 1
	s_load_dwordx4 s[0:3], s[4:5], 0x0
	s_waitcnt lgkmcnt(0)
	v_mov_b32_e32 v0, 0
	v_mov_b32_e32 v1, 0
	v_mov_b32_e32 v2, 0
	v_mov_b32_e32 v3, 0
	v_mov_b32_e32 v6, 1.0
	.loc	0 5 1
	global_load_dword v5, v[0:1], off
	.loc	0 6 1
	global_store_dword v[2:3], v6, off
	.loc	0 7 1
	s_waitcnt vmcnt(1)
	.loc	0 8 1
	v_add_f32_e32 v7, 1.0, v5
	global_store_dword v[2:3], v7, off
	s_endpgm
.Lfunc_end0:
