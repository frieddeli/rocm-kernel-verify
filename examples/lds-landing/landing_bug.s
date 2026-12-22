; Hand-written, and assembled with llvm-mc for gfx906 to confirm every
; instruction and encoding is real.
;
; A direct-to-LDS load writes LDS at `m0`, so `m0` is set by an immediate
; and the landing's bytes can be read exactly. The read's address is in v0,
; also set by an immediate. The two cover the same four bytes.
;
; Here a barrier stands where the wait should be. `s_barrier` orders LDS
; instructions against each other, and a direct-to-LDS load is a
; vector-memory instruction tracked by vmcnt, so the barrier does not wait
; for it. Every work item is synchronised and the read still returns data
; that has not arrived.
	.amdgcn_target "amdgcn-amd-amdhsa--gfx906"
	.text
landing_bug:                             ; @landing_bug
; %bb.0:
	.file	0 "/fix" "landing.hip"
	.loc	0 3 1
	s_load_dwordx4 s[0:3], s[4:5], 0x0
	s_waitcnt lgkmcnt(0)
	s_mov_b32 m0, 0
	v_mov_b32_e32 v0, 0
	.loc	0 4 1
	buffer_load_dword v0, s[0:3], 0 offen lds
	.loc	0 5 1
	s_barrier
	.loc	0 6 1
	ds_read_b32 v1, v0
	s_waitcnt lgkmcnt(0)
	.loc	0 7 1
	global_store_dword v[2:3], v1, off
	s_endpgm
.Lfunc_end0:
