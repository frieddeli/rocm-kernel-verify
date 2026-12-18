; The same kernel with the wait the other one is missing. vmcnt(0) drains
; the global load before the LDS read is allowed to write the register.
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
	s_waitcnt vmcnt(0)
	ds_read_b32 v5, v0
	.loc	0 6 1
	s_waitcnt lgkmcnt(0)
	.loc	0 7 1
	v_add_f32_e32 v6, 1.0, v5
	global_store_dword v[0:1], v6, off
	s_endpgm
.Lfunc_end0:
