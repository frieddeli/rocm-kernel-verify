"""P2-1: classify each write to a buffer element by how it reorders.

A kernel may add floating-point values atomically on purpose, so this spec is
opt-in per case. What it asks is narrower than reproducibility: for each
element, either at most one write reaches it, or every write that reaches it
commutes with the others.

The classes come from the hardware's own mnemonics. The allow-list is by
exact operation name after the encoding suffix is stripped, never by prefix:
`global_atomic_add_f32` and `global_atomic_add_u32` share a prefix and belong
to different classes, and that is the whole point of the spec.
"""

from __future__ import annotations

from . import isa
from .isa import IsaRefusal

# Order-free: these commute, but only with the same operation. Starting from
# 0, an `or 1` and an `and 0` give 1 or 0 depending on which lands last, so
# the operation itself is the key, not merely the fact of being order-free.
FREE = {
    # Measured, not assumed. On gfx906 an integer `atomicAdd` compiles to
    # `global_atomic_add`, with no type suffix at all -- see
    # `tests/fixtures/splitk_u32.s`. A float add is always spelled with its
    # type (`_f32`, `_f64`), so the bare name is the integer form.
    "add": "add",
    "and": "band", "or": "bor", "xor": "bxor",
    "add_u32": "add", "add_u64": "add",
    "add_i32": "add", "add_i64": "add",
    "smin": "umin", "umin": "umin", "smin_x2": "umin", "umin_x2": "umin",
    "smax": "umax", "umax": "umax", "smax_x2": "umax", "umax_x2": "umax",
    "and_x2": "band", "or_x2": "bor", "xor_x2": "bxor",
}

# Order-sensitive: the order changes the result.
#   * a floating-point add rounds, so the sum depends on the order;
#   * a compare-and-swap, a swap, an increment and a decrement each read the
#     value they replace.
SENSITIVE = {
    "add_f32", "add_f64", "add_f16", "pk_add_f16", "pk_add_bf16",
    "add_f32_x2", "add_f64_x2",
    # Also measured: a float `atomicAdd` on gfx906 does not compile to a
    # float add at all. It compiles to a compare-and-swap loop
    # (`tests/fixtures/splitk_f32.s`), and a compare-and-swap reads the
    # value it replaces, so it is order-sensitive for a second reason.
    "cmpswap", "cmpswap_x2", "cmpswap_b32", "cmpswap_b64",
    "swap", "swap_x2", "swap_b32", "swap_b64",
    "inc", "dec", "inc_u32", "dec_u32", "inc_x2", "dec_x2",
    "sub", "sub_u32", "sub_i32", "sub_x2",
}

# Everything else is unknown. A floating-point min or max is the case worth
# naming: a signed zero can depend on which value landed first, so it is not
# order-free even though the integer form is.
UNKNOWN_NAMED = {
    "min_f32", "max_f32", "min_f64", "max_f64",
    "min_num_f32", "max_num_f32", "pk_min_f16", "pk_max_f16",
}

ATOMIC_PREFIX = ("global_atomic_", "buffer_atomic_", "flat_atomic_",
                 "ds_atomic_", "global_atomic_pk_", "buffer_atomic_pk_")
STORE_PREFIX = ("global_store_", "buffer_store_", "flat_store_")
_ENC = ("_e32", "_e64", "_sdwa", "_dpp", "_e64_dpp", "_dpp8", "_vi", "_gfx9",
        "_gfx10", "_gfx11", "_gfx12")


def base_op(op: str) -> str:
    """Strip an encoding suffix. Never strip anything that names a type."""
    for suffix in _ENC:
        if op.endswith(suffix):
            return op[: -len(suffix)]
    return op


def atomic_tail(op: str) -> str | None:
    """The operation name of an atomic, or None if it is not one."""
    base = base_op(op)
    for prefix in sorted(ATOMIC_PREFIX, key=len, reverse=True):
        if base.startswith(prefix):
            return base[len(prefix):]
    return None


def classify(op: str) -> tuple[str, str | None]:
    """Return (class, key). Class is 'free', 'sensitive' or 'unknown'.

    A plain store is 'sensitive': two stores of different values to one
    element give whichever landed last.
    """
    base = base_op(op)
    if base.startswith(STORE_PREFIX):
        return ("sensitive", None)
    tail = atomic_tail(op)
    if tail is None:
        return ("unknown", None)
    if tail in FREE:
        return ("free", FREE[tail])
    if tail in SENSITIVE:
        return ("sensitive", None)
    # Named explicitly so the refusal reads as a measurement, not a gap.
    if tail in UNKNOWN_NAMED:
        return ("unknown", None)
    return ("unknown", None)


def writes_of(fn: isa.IsaFunction) -> list[dict]:
    """Every instruction that writes a buffer element, with its class.

    The element is the address operand as written. This model holds no data,
    so two different registers are two different elements even when a run
    would make them equal: that makes a conflict harder to see, never
    easier, so it cannot turn a fault into a pass.
    """
    out: list[dict] = []
    for label in fn.order:
        for ins in fn.blocks[label].instrs:
            base = base_op(ins.op)
            if not (base.startswith(STORE_PREFIX)
                    or atomic_tail(ins.op) is not None):
                continue
            cls, key = classify(ins.op)
            addr = ins.operands[0] if ins.operands else "?"
            out.append({
                "op": ins.op,
                "addr": addr,
                "cls": cls,
                "key": key,
                "text": f"{ins.op} {', '.join(ins.operands)}".strip(),
            })
    return out


def build_dwrites(fn: isa.IsaFunction) -> dict:
    """The P2-1 contract for one kernel.

    Every work item of every workgroup runs this same code, so an
    instruction that writes an element is a write from *every* workgroup.
    Two workgroups therefore conflict on an element whenever one
    instruction writing it is not order-free -- which is exactly the
    split-K pattern.
    """
    ws = writes_of(fn)
    if not ws:
        raise IsaRefusal("the kernel writes no buffer element, so there is "
                         "nothing for this spec to decide")
    # Group by address, as written.
    elems: dict[str, list[dict]] = {}
    for w in ws:
        elems.setdefault(w["addr"], []).append(w)
    return {"writes": ws, "elems": elems}


def dwir_from_text(text: str, kernel: str) -> dict:
    fn = isa.parse_function(text, kernel)
    out = build_dwrites(fn)
    out["target"] = isa.target_of(text)
    return out
