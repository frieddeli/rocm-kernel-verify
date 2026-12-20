"""P0-10: build the WIR for the hazard `expcnt` guards.

`expcnt` orders an export or GDS operation's **source** registers against
reuse: it says when the data has been read out, "at which time it is safe to
overwrite the contents of that VGPR". So deciding this needs to know which
register each instruction *writes*, and that is where a guess would report a
fault that is not one.

So the allow-list below is by exact mnemonic, not by prefix. Every entry has
one destination, at operand 0, and no second destination an export could be
waiting on. A prefix rule would be wrong here: `v_add_u32` writes one
register, and `v_add_co_u32` writes a carry register too, which a prefix
could not tell apart. Missing a write means missing a hazard, and that is a
wrong PASS -- the one answer this tool must never give.

Anything not on a list is refused, and the kernel gets no P0-10 verdict.
Widening the list needs the same evidence each entry had: the operand form,
and how many registers it writes.
"""

from __future__ import annotations

from isa import IsaRefusal, parse_function, regs_of, split_operands

# One destination, at operand 0. Checked against AMD's ISA guides for the
# operand form each takes. The `_e32`/`_e64`/`_sdwa`/`_dpp` suffix is
# stripped before the lookup; it changes the encoding, not which operand is
# the destination.
DEST0 = frozenset({
    # Vector moves and bit work.
    "v_mov_b32", "v_and_b32", "v_or_b32", "v_xor_b32", "v_not_b32",
    "v_lshlrev_b32", "v_lshrrev_b32", "v_ashrrev_i32",
    "v_lshlrev_b64", "v_lshrrev_b64",
    "v_bfe_u32", "v_bfe_i32", "v_bfi_b32",
    "v_cndmask_b32", "v_readfirstlane_b32",
    "v_mbcnt_lo_u32_b32", "v_mbcnt_hi_u32_b32",
    "v_bcnt_u32_b32", "v_ffbl_b32", "v_ffbh_u32",
    # Vector arithmetic, in the forms that write no carry register.
    "v_add_u32", "v_sub_u32", "v_subrev_u32",
    "v_mul_lo_u32", "v_mul_hi_u32", "v_mul_u32_u24", "v_mul_i32_i24",
    "v_add_f32", "v_sub_f32", "v_subrev_f32", "v_mul_f32",
    "v_max_f32", "v_min_f32", "v_max_u32", "v_min_u32",
    "v_max_i32", "v_min_i32",
    "v_fma_f32", "v_fmac_f32", "v_mac_f32", "v_madmk_f32",
    "v_rcp_f32", "v_rsq_f32", "v_sqrt_f32", "v_log_f32", "v_exp_f32",
    "v_trunc_f32", "v_ceil_f32", "v_floor_f32", "v_rndne_f32",
    "v_fract_f32", "v_med3_f32", "v_med3_u32", "v_med3_i32",
    "v_cvt_f32_u32", "v_cvt_f32_i32", "v_cvt_u32_f32", "v_cvt_i32_f32",
    "v_cvt_f32_f16", "v_cvt_f16_f32", "v_cvt_f64_f32", "v_cvt_f32_f64",
    "v_perm_b32", "v_alignbit_b32", "v_alignbyte_b32",
    # Scalar. These also write SCC, which is not a register an export or a
    # GDS operation reads, so it cannot carry this hazard.
    "s_mov_b32", "s_mov_b64", "s_cmov_b32", "s_cmov_b64",
    "s_and_b32", "s_and_b64", "s_or_b32", "s_or_b64",
    "s_xor_b32", "s_xor_b64", "s_not_b32", "s_not_b64",
    "s_nand_b32", "s_nand_b64", "s_nor_b32", "s_nor_b64",
    "s_andn2_b32", "s_andn2_b64", "s_orn2_b32", "s_orn2_b64",
    "s_lshl_b32", "s_lshl_b64", "s_lshr_b32", "s_lshr_b64",
    "s_ashr_i32", "s_ashr_i64",
    "s_add_u32", "s_sub_u32", "s_add_i32", "s_sub_i32",
    "s_mul_i32", "s_mul_hi_u32", "s_mul_hi_i32",
    "s_min_u32", "s_min_i32", "s_max_u32", "s_max_i32",
    "s_cselect_b32", "s_cselect_b64",
    "s_bfe_u32", "s_bfe_i32", "s_bfe_u64", "s_bfe_i64",
    "s_bfm_b32", "s_brev_b32", "s_brev_b64",
    "s_bcnt0_i32_b32", "s_bcnt1_i32_b32",
    "s_ff0_i32_b32", "s_ff1_i32_b32",
    "s_flbit_i32_b32", "s_flbit_i32_b64",
    "s_sext_i32_i8", "s_sext_i32_i16",
    "s_getpc_b64", "s_pack_ll_b32_b16", "s_pack_lh_b32_b16",
    "s_pack_hh_b32_b16",
})

# Writes no register that an export or a GDS operation could be reading.
WRITES_NOTHING = frozenset({
    "s_endpgm", "s_endpgm_saved", "s_nop", "s_sleep", "s_barrier",
    "s_branch", "s_setpc_b64", "s_icache_inv", "s_dcache_wb",
    "s_dcache_inv", "s_code_end", "s_clause", "s_delay_alu",
    "s_denorm_mode", "s_round_mode", "s_waitcnt_depctr",
    "s_set_inst_prefetch_distance", "s_sethalt", "s_trap",
    "s_set_gpr_idx_off", "s_wakeup", "s_sendmsghalt",
    "buffer_wbinvl1", "buffer_wbinvl1_vol", "buffer_gl0_inv",
    "buffer_gl1_inv", "s_inst_prefetch",
})
WRITES_NOTHING_PREFIX = ("s_cbranch_", "s_waitcnt_vscnt", "s_wait_")

# An export or a GDS operation: it reads its source registers some time
# after it is issued, and raises `expcnt` until it has.
GWS = frozenset({
    "ds_gws_init", "ds_gws_barrier", "ds_gws_sema_v", "ds_gws_sema_br",
    "ds_gws_sema_p", "ds_gws_sema_release_all",
})
EXPORT_PREFIX = ("exp", "export")

# A memory operation. Its own destination is a write, and its address and
# data operands are reads; neither raises `expcnt` on any target this tool
# covers, because the store path needs a generation before Sea Islands.
MEM_PREFIX = ("global_", "buffer_", "flat_", "scratch_", "image_",
              "s_load_", "s_store_", "s_buffer_load_", "s_buffer_store_",
              "ds_read", "ds_write", "ds_add", "ds_sub", "ds_min",
              "ds_max", "ds_and", "ds_or", "ds_xor", "ds_inc", "ds_dec",
              "ds_cmpst", "ds_mskor", "ds_permute", "ds_bpermute",
              "ds_swizzle", "ds_append", "ds_consume", "ds_ordered_count")
# Which of those return a value into operand 0.
MEM_RETURNS_PREFIX = ("global_load", "buffer_load", "flat_load",
                      "scratch_load", "image_load", "image_sample",
                      "s_load_", "s_buffer_load_", "ds_read",
                      "ds_permute", "ds_bpermute", "ds_swizzle",
                      "ds_append", "ds_consume", "ds_ordered_count")
MEM_RMW = "_rtn_"

_ENC = ("_e32", "_e64", "_sdwa", "_dpp", "_e64_dpp", "_dpp8")


def base_op(op: str) -> str:
    """Strip the encoding suffix. It changes the encoding, not which operand
    is the destination."""
    for suf in sorted(_ENC, key=len, reverse=True):
        if op.endswith(suf):
            return op[: -len(suf)]
    return op


def _exp_wait(raw: str) -> int | None:
    """The position an `s_waitcnt` waits `expcnt` to, or None when the wait
    does not name it."""
    import re
    m = re.search(r"expcnt\((\d+)\)", raw)
    return int(m.group(1)) if m else None


def build_ewir(fn) -> dict:
    """Build the P0-10 contract, or refuse.

    Refusing is the whole point when a shape is not understood: a guess at
    which register an instruction writes reports a fault that is not one.
    """
    refusals: list[dict] = []
    regs: dict[str, int] = {}
    sites: list[str] = []

    def rid(name: str) -> int:
        if name not in regs:
            regs[name] = len(regs)
        return regs[name]

    def site_of(ins) -> int:
        sites.append(ins.raw.strip())
        return len(sites) - 1

    # Drop blocks nothing reaches and that hold nothing, exactly as the
    # P0-5 contract does, so the two read the same graph.
    live = [l for l in fn.order
            if fn.blocks[l].instrs or fn.blocks[l].succs]
    if not live:
        raise IsaRefusal("the kernel body is empty")
    index = {l: i for i, l in enumerate(live)}

    eblocks: list[dict] = []
    for label in live:
        b = fn.blocks[label]
        steps: list[dict] = []
        for ins in b.instrs:
            op = base_op(ins.op)
            raw = ins.raw

            if op == "s_waitcnt":
                steps.append({"k": "ewait", "n": _exp_wait(raw),
                              "site": site_of(ins)})
                continue

            if op in WRITES_NOTHING or op.startswith(WRITES_NOTHING_PREFIX):
                continue

            try:
                operand_regs = [regs_of(t) for t in ins.operands]
            except IsaRefusal as r:
                refusals.append({"reason": r.reason, "where": raw})
                continue
            flat = [r for rs in operand_regs for r in rs]

            # An export or a GDS operation reads every register it names.
            if op in GWS or op.startswith(EXPORT_PREFIX) or (
                    op.startswith("ds_") and " gds" in raw):
                steps.append({"k": "source",
                              "uses": [rid(r) for r in flat],
                              "site": site_of(ins)})
                continue

            if op.startswith(MEM_PREFIX):
                if op.startswith(MEM_RETURNS_PREFIX) or MEM_RMW in op:
                    if operand_regs:
                        steps.append({"k": "write",
                                      "defs": [rid(r)
                                               for r in operand_regs[0]],
                                      "site": site_of(ins)})
                continue

            if op in DEST0:
                if operand_regs:
                    steps.append({"k": "write",
                                  "defs": [rid(r) for r in operand_regs[0]],
                                  "site": site_of(ins)})
                continue

            if not flat:
                continue

            refusals.append({
                "reason": f"'{op}' names registers, and this spec does not "
                          "know which of them it writes; deciding whether an "
                          "export or GDS operation still had to read one "
                          "needs that exactly",
                "where": raw})

        eblocks.append({"steps": steps,
                        "succs": [index[s] for s in b.succs if s in index],
                        "preds": []})

    for i, blk in enumerate(eblocks):
        for s in blk["succs"]:
            eblocks[s]["preds"].append(i)

    names = [""] * len(regs)
    for name, i in regs.items():
        names[i] = name
    return {"nregs": len(regs), "entry": 0, "blocks": eblocks,
            "sites": sites, "regs": names, "refusals": refusals}


def ewir_from_text(text: str, kernel: str) -> dict:
    return build_ewir(parse_function(text, kernel))
