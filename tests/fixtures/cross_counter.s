; Hand-written. Two loads on different counters land in the same register,
; with no wait between them. vmcnt and lgkmcnt retire independently, so the
; order the two results arrive in is not known: v5 may end up holding either.
	.amdgcn_target "amdgcn-amd-amdhsa--gfx906"
	.text
cross_counter:                          ; @cross_counter
; %bb.0:
	.file	0 "/fix" "cross_counter.hip"
	.loc	0 3 1
	s_load_dwordx2 s[0:1], s[4:5], 0x0
	s_waitcnt lgkmcnt(0)
	v_mov_b32_e32 v0, 0
	.loc	0 4 1
	global_load_dword v5, v[0:1], off
	.loc	0 5 1
	ds_read_b32 v5, v0
	.loc	0 6 1
	s_waitcnt lgkmcnt(0)
	.loc	0 7 1
	v_add_f32_e32 v6, 1.0, v5
	global_store_dword v[0:1], v6, off
	s_endpgm
.Lfunc_end0:
