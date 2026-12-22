"""Parse the subset of AMDGPU LLVM IR that rocm-kernel-verify needs.

The parser is deliberately small and strict. It records every instruction.
It does not try to understand every instruction. An instruction it does not
model becomes an `Instr` with `op == "opaque"`. The slicer refuses a case when
an address or a predicate depends on an opaque instruction, so an unmodelled
instruction can never produce a wrong verdict. It can only produce a refusal.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
No code was copied; the PTX frontend there has no AMDGPU counterpart.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field


class ParseError(Exception):
    pass


# ---------------------------------------------------------------- data model


@dataclass
class Param:
    idx: int
    reg: str
    ty: str  # "ptr", "i1", "i8", "i16", "i32", "i64", "float", "double"
    addrspace: int | None = None
    name: str | None = None  # filled in from the case file


@dataclass
class Instr:
    dst: str | None
    op: str
    args: list[str] = field(default_factory=list)
    attrs: dict[str, object] = field(default_factory=dict)
    raw: str = ""
    line: int = 0
    block: str = ""


@dataclass
class Block:
    label: str
    instrs: list[Instr] = field(default_factory=list)
    term: Instr | None = None
    preds: list[str] = field(default_factory=list)


@dataclass
class Function:
    name: str
    params: list[Param]
    blocks: dict[str, Block]
    order: list[str]
    # Debug metadata, empty when the IR was built without line tables.
    dbg_line: dict[int, int] = field(default_factory=dict)
    source_file: str | None = None
    # LDS (`addrspace(3)`) globals, by symbol, with their size in bytes.
    lds: dict[str, int] = field(default_factory=dict)
    #: Each LDS global's element type, by symbol. P0-6 reads it,
    #: because a store's own type does not always say what the
    #: bytes hold.
    lds_ty: dict[str, str] = field(default_factory=dict)

    @property
    def entry(self) -> str:
        return self.order[0]

    def line_of(self, instr: Instr) -> int | None:
        """Source line of an instruction, when the IR carries line tables."""
        d = instr.attrs.get("dbg")
        if d is None:
            return None
        return self.dbg_line.get(int(d))


# ------------------------------------------------------------------ helpers

_INT_TY = re.compile(r"^i(\d+)$")


def int_width(ty: str) -> int | None:
    m = _INT_TY.match(ty)
    return int(m.group(1)) if m else None


def split_top(s: str, sep: str = ",") -> list[str]:
    """Split on `sep` at nesting depth zero. Honours () [] {} <> and quotes."""
    out, depth, cur, quote = [], 0, [], False
    openers, closers = "([{<", ")]}>"
    for ch in s:
        if quote:
            cur.append(ch)
            if ch == '"':
                quote = False
            continue
        if ch == '"':
            quote = True
            cur.append(ch)
        elif ch in openers:
            depth += 1
            cur.append(ch)
        elif ch in closers:
            depth -= 1
            cur.append(ch)
        elif ch == sep and depth == 0:
            out.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    tail = "".join(cur).strip()
    if tail:
        out.append(tail)
    return out


def strip_metadata(s: str) -> str:
    """Drop trailing `, !tbaa !13` style metadata from an instruction."""
    parts = split_top(s)
    keep = [p for p in parts if not p.lstrip().startswith("!")]
    return ", ".join(keep)


# Attributes that carry no semantics for address reasoning.
_NOISE = {
    "nsw", "nuw", "exact", "disjoint", "samesign", "inbounds", "noundef",
    "noalias", "readonly", "writeonly", "nonnull", "dereferenceable",
    "align", "tail", "musttail", "notail", "contract", "fast", "nnan",
    "ninf", "nsz", "arcp", "afn", "reassoc", "local_unnamed_addr", "poison",
    "immarg", "returned", "signext", "zeroext", "range", "captures",
    "nneg", "nofpclass", "noalias_addrspace", "initializes", "dead_on_unwind",
}


def _drop_noise(tokens: list[str]) -> list[str]:
    out = []
    for t in tokens:
        base = t.split("(")[0]
        if base in _NOISE:
            continue
        out.append(t)
    return out


def _operand(tok: str) -> str:
    """Normalise one operand token to a register, a literal or a symbol."""
    tok = tok.strip()
    if tok.startswith("%") or tok.startswith("@"):
        return tok
    return tok



# ------------------------------------------------- implicit kernel arguments

# A kernel that reads `blockDim` or `gridDim` does not get them in a
# register. The compiler calls `llvm.amdgcn.implicitarg.ptr` and loads them
# out of a block the runtime fills in. The layout below was measured, not
# recalled: the same kernel was compiled for gfx906, gfx90a, gfx942,
# gfx1030, gfx1100 and gfx1200, and every one emitted the same offsets and
# widths, with no arithmetic between the load and the use.
#
#   offset 0, 4, 8   i32   the block counts, which HIP calls gridDim.x/y/z
#   offset 12, 14, 16 i16  the group sizes, which HIP calls blockDim.x/y/z
#
# Every one of those compiles declared code object version 600. The layout
# differs in earlier versions, so a module that does not declare 600 is
# refused rather than read with these offsets.
IMPLICIT_ARG_PTR = "llvm.amdgcn.implicitarg.ptr"
DISPATCH_PTR = "llvm.amdgcn.dispatch.ptr"

# (byte offset, load width in bytes) -> which value.
#
# Code object 500 and 600 read the implicit argument block, and emitted
# byte-for-byte the same loads as each other. The three `i32` fields are
# the block counts, which is what HIP calls `gridDim`, and no arithmetic
# followed them.
_IMPLICIT_FIELD = {
    (0, 4): "grid_x", (4, 4): "grid_y", (8, 4): "grid_z",
    (12, 2): "block_x", (14, 2): "block_y", (16, 2): "block_z",
}

# Code object 400 reads the HSA dispatch packet instead, through a
# different intrinsic, and its `i32` fields are the grid size in **work
# items**, not in blocks. The compiler divides by the group size to get
# `gridDim`, and that division is an ordinary `udiv` this model already
# handles -- so the value supplied here is the work-item count and the
# division does the rest.
_DISPATCH_FIELD = {
    (4, 2): "block_x", (6, 2): "block_y", (8, 2): "block_z",
    (12, 4): "items_x", (16, 4): "items_y", (20, 4): "items_z",
}

CODE_OBJECT_VERSION = re.compile(
    r'!"amdhsa_code_object_version",\s*i32\s*(\d+)')

# Every version whose layout was measured. 500 and 600 share one layout
# and 400 has its own; a version outside this set is refused rather than
# read with either.
MEASURED_CODE_OBJECTS = {400, 500, 600}

SUPPORTED_CODE_OBJECT = 600


def layout_for(cov: int | None) -> tuple[str, dict] | None:
    """The intrinsic and field table for a code object version."""
    if cov in (500, 600):
        return IMPLICIT_ARG_PTR, _IMPLICIT_FIELD
    if cov == 400:
        return DISPATCH_PTR, _DISPATCH_FIELD
    return None


def code_object_version(text: str) -> int | None:
    """What the module says its code object version is."""
    m = CODE_OBJECT_VERSION.search(text)
    return int(m.group(1)) if m else None


class ImplicitArgRefusal(Exception):
    def __init__(self, reason: str, where: str = "") -> None:
        super().__init__(reason)
        self.reason = reason
        self.where = where


def fold_implicit_args(fn: "Function", dims: dict | None,
                       layout: tuple[str, dict] | None = None) -> list[dict]:
    """Replace a read of a launch dimension with the value it has.

    `dims` holds the six values for this launch, or is `None` when they
    are not to be trusted -- an unsupported code object version, or a case
    that declares a family, whose members have different launches while
    the KIR is shared.

    Returns the refusals. Nothing is guessed: a use of the implicit
    argument pointer this pass does not understand is refused by name, so
    the slicer's own sweep does not silently drop it.
    """
    refusals: list[dict] = []
    # Register -> byte offset into the block the intrinsic points at.
    off: dict[str, int] = {}
    consumed: set[str] = set()
    intrinsic, fields = layout or (IMPLICIT_ARG_PTR, _IMPLICIT_FIELD)

    for label in fn.order:
        for ins in fn.blocks[label].instrs:
            if ins.op == "opaque" and \
                    ins.attrs.get("callee") in (IMPLICIT_ARG_PTR,
                                                DISPATCH_PTR):
                if ins.attrs.get("callee") != intrinsic:
                    refusals.append({
                        "reason": f"this kernel reads "
                                  f"`{ins.attrs.get('callee')}`, which is "
                                  f"not the intrinsic this module's code "
                                  f"object version uses",
                        "where": ins.raw})
                    continue
                if ins.dst is None:
                    continue
                if dims is None:
                    refusals.append({
                        "reason": "this kernel reads an implicit argument, "
                                  "and the launch's dimensions are not "
                                  "available to fold in",
                        "where": ins.raw})
                    continue
                off[ins.dst] = 0
                consumed.add(ins.dst)
                ins.op = "nop"
                continue

            base = ins.args[0] if ins.args else None

            if ins.op == "gep" and base in off:
                idx = ins.args[1] if len(ins.args) > 1 else None
                elem = ins.attrs.get("elem_bytes")
                try:
                    step = int(idx)
                except (TypeError, ValueError):
                    step = None
                if step is None or elem is None or ins.dst is None:
                    refusals.append({
                        "reason": "an implicit argument address this pass "
                                  "cannot read; only a constant byte "
                                  "offset is understood",
                        "where": ins.raw})
                    continue
                off[ins.dst] = off[base] + step * int(elem)
                consumed.add(ins.dst)
                ins.op = "nop"
                continue

            if ins.op == "load" and base in off:
                width = int_width(ins.attrs.get("value_ty") or "")
                bytes_ = (width // 8) if width else None
                key = (off[base], bytes_)
                field = fields.get(key)
                if field is None:
                    refusals.append({
                        "reason": f"a read of the launch block at byte "
                                  f"{off[base]} of width {bytes_}, which "
                                  f"is not one of the six fields this "
                                  f"model knows",
                        "where": ins.raw})
                    continue
                ins.op = "copy"
                ins.args = [str(int(dims[field]))]
                ins.attrs["implicit_field"] = field
                continue

            # Any other use of the pointer leaves the model, and an
            # address built from a value it never saw cannot be bounded.
            # `intrinsic` is named in the refusals above.
            for a in ins.args:
                if a in off:
                    refusals.append({
                        "reason": "the implicit argument pointer is used "
                                  "in a way this pass does not model",
                        "where": ins.raw})
                    break

    return refusals

# ------------------------------------------------------------------- parsing

_DEFINE = re.compile(r"^define\s.*?@([A-Za-z0-9_.$]+)\s*\((.*)\)\s*[^)]*\{\s*$")
_LABEL = re.compile(r"^([A-Za-z0-9_.$]+):(?:\s*;\s*preds\s*=\s*(.*))?$")
_ASSIGN = re.compile(r"^(%[A-Za-z0-9_.$]+)\s*=\s*(.*)$")


def _parse_params(sig: str) -> list[Param]:
    params: list[Param] = []
    for i, raw in enumerate(split_top(sig)):
        if not raw:
            continue
        toks = raw.split()
        reg = next((t for t in reversed(toks) if t.startswith("%")), None)
        if reg is None:
            raise ParseError(f"parameter {i} has no register: {raw!r}")
        ty = toks[0]
        asp = None
        m = re.search(r"addrspace\((\d+)\)", raw)
        if m:
            asp = int(m.group(1))
        params.append(Param(idx=i, reg=reg, ty=ty, addrspace=asp))
    return params


def _parse_gep(body: str, instr: Instr) -> None:
    """getelementptr [inbounds] <ty>, ptr addrspace(N) <base>, <ity> <idx>"""
    rest = body[len("getelementptr"):].strip()
    toks = rest.split()
    while toks and toks[0].split("(")[0] in _NOISE:
        toks.pop(0)
    rest = " ".join(toks)
    parts = split_top(rest)
    if len(parts) < 2:
        raise ParseError(f"gep with too few operands: {instr.raw!r}")

    elem_ty = parts[0].strip()
    instr.attrs["elem_bytes"] = _ty_bytes(elem_ty)

    base_part = parts[1].strip()
    m = re.search(r"addrspace\((\d+)\)", base_part)
    instr.attrs["addrspace"] = int(m.group(1)) if m else 0
    base_tok = base_part.split()[-1]
    if "getelementptr" in base_part:
        # Nested constant gep: base is a constant offset from a global symbol.
        # Take the parenthesis that follows the inner `getelementptr`, not the
        # one inside `addrspace(N)`.
        gi = base_part.index("getelementptr")
        oi = base_part.index("(", gi)
        inner = base_part[oi + 1: base_part.rindex(")")]
        ip = split_top(inner)
        sym = next((p.split()[-1] for p in ip if "@" in p), None)
        off = None
        for p in ip:
            t = p.split()
            if t and int_width(t[0]) and t[-1].lstrip("-").isdigit():
                off = int(t[-1])
        if sym is None or off is None:
            raise ParseError(f"nested gep not understood: {instr.raw!r}")
        instr.attrs["base_sym"] = sym
        instr.attrs["base_const"] = off * _ty_bytes(ip[0].split()[0])
        base_tok = sym
    instr.args.append(_operand(base_tok))

    idx_part = parts[2].strip() if len(parts) > 2 else None
    if idx_part is None:
        instr.args.append("0")
        instr.attrs["index_width"] = 64
    else:
        it = idx_part.split()
        w = int_width(it[0])
        if w is None:
            raise ParseError(f"gep index type {it[0]!r}: {instr.raw!r}")
        instr.attrs["index_width"] = w
        instr.args.append(_operand(it[-1]))
    if len(parts) > 3:
        raise ParseError(f"multi-index gep not supported: {instr.raw!r}")


_TY_BYTES = {"i8": 1, "i16": 2, "i32": 4, "i64": 8, "float": 4, "double": 8,
             "half": 2, "ptr": 8}


def _ty_bytes(ty: str) -> int:
    ty = ty.strip()
    if ty in _TY_BYTES:
        return _TY_BYTES[ty]
    m = re.match(r"^\[\s*(\d+)\s*x\s*(.+?)\s*\]$", ty)
    if m:
        return int(m.group(1)) * _ty_bytes(m.group(2))
    # A vector, such as `<16 x float>`. The compiler emits these for a
    # widened LDS access, so they have to be understood exactly.
    m = re.match(r"^<\s*(\d+)\s*x\s*(.+?)\s*>$", ty)
    if m:
        return int(m.group(1)) * _ty_bytes(m.group(2))
    raise ParseError(f"unknown type width: {ty!r}")


def _lead_type(text: str) -> str:
    """The type at the start of `text`, keeping `[N x T]` and `<N x T>` whole.

    A plain `split()` would cut `<16 x float>` at the first space and report
    the width as `<16`, which is how a vector access came to be refused.
    """
    t = text.strip()
    if t[:1] in ("<", "["):
        close = ">" if t[0] == "<" else "]"
        depth = 0
        for i, ch in enumerate(t):
            if ch == t[0]:
                depth += 1
            elif ch == close:
                depth -= 1
                if depth == 0:
                    return t[:i + 1]
        return t
    return t.split()[0] if t.split() else t


_BIN = {
    "add", "sub", "mul", "shl", "lshr", "ashr", "and", "or", "xor",
    "udiv", "sdiv", "urem", "srem",
}
_CAST = {"zext", "sext", "trunc", "ptrtoint", "inttoptr", "bitcast"}

_INTRINSIC_ID = {
    "llvm.amdgcn.workgroup.id.x": "bx",
    "llvm.amdgcn.workgroup.id.y": "by",
    "llvm.amdgcn.workgroup.id.z": "bz",
    "llvm.amdgcn.workitem.id.x": "tx",
    "llvm.amdgcn.workitem.id.y": "ty",
    "llvm.amdgcn.workitem.id.z": "tz",
}
_INTRINSIC_BIN = {"smin": "smin", "smax": "smax", "umin": "umin",
                  "umax": "umax"}


def _parse_call(body: str, instr: Instr) -> None:
    m = re.search(r"@([A-Za-z0-9_.$]+)", body)
    if not m:
        instr.op = "opaque"
        return
    fn = m.group(1)
    if fn in _INTRINSIC_ID:
        instr.op = "id"
        instr.attrs["which"] = _INTRINSIC_ID[fn]
        return
    base = re.sub(r"^llvm\.", "", fn)
    base = re.sub(r"\.i\d+$", "", base)
    if base in _INTRINSIC_BIN:
        instr.op = "bin"
        instr.attrs["kind"] = _INTRINSIC_BIN[base]
        arglist = body[body.index("(") + 1: body.rindex(")")]
        for p in split_top(arglist):
            t = p.split()
            instr.args.append(_operand(t[-1]))
        return
    if fn == "llvm.amdgcn.s.barrier":
        instr.op = "barrier"
        return
    instr.op = "opaque"
    instr.attrs["callee"] = fn


def _parse_instr(text: str, lineno: int, block: str) -> Instr:
    raw = text
    text = strip_metadata(text.strip())
    instr = Instr(dst=None, op="opaque", raw=raw.strip(), line=lineno,
                  block=block)
    md = re.search(r"!dbg !(\d+)", raw)
    if md:
        instr.attrs["dbg"] = int(md.group(1))

    m = _ASSIGN.match(text)
    body = text
    if m:
        instr.dst = m.group(1)
        body = m.group(2).strip()

    toks = body.split()
    if not toks:
        instr.op = "nop"
        return instr
    head = toks[0]

    if head == "tail" or head == "musttail" or head == "notail":
        toks = toks[1:]
        body = " ".join(toks)
        head = toks[0] if toks else ""

    if head == "call":
        _parse_call(body, instr)
        if instr.op == "bin":
            # width comes from the return type: `call i32 @llvm.smin.i32(...)`
            for t in toks[1:]:
                w = int_width(t)
                if w:
                    instr.attrs["width"] = w
                    break
        return instr

    if head == "getelementptr":
        instr.op = "gep"
        _parse_gep(body, instr)
        return instr

    if head in _BIN:
        rest = _drop_noise(toks[1:])
        if not rest:
            raise ParseError(f"binary op without type: {raw!r}")
        w = int_width(rest[0])
        if w is None:
            instr.op = "opaque"
            return instr
        instr.op = "bin"
        instr.attrs["kind"] = head
        instr.attrs["width"] = w
        ops = split_top(" ".join(rest[1:]))
        if len(ops) != 2:
            raise ParseError(f"binary op needs 2 operands: {raw!r}")
        instr.args = [_operand(ops[0]), _operand(ops[1])]
        return instr

    if head in _CAST:
        # `zext i32 %14 to i64`, possibly with flags: `zext nneg i32 %3 to i64`
        rest = _drop_noise(toks[1:])
        if len(rest) != 4 or rest[2] != "to":
            instr.op = "opaque"
            instr.attrs["why"] = "cast shape not understood"
            return instr
        src_ty, val, dst_ty = rest[0], rest[1], rest[3]
        if head in ("bitcast", "ptrtoint", "inttoptr"):
            instr.op = "copy"
            instr.args = [_operand(val)]
            return instr
        fw, tw = int_width(src_ty), int_width(dst_ty)
        if fw is None or tw is None:
            instr.op = "opaque"
            return instr
        instr.op = "cast"
        instr.attrs["kind"] = head
        instr.attrs["from"] = fw
        instr.attrs["to"] = tw
        instr.args = [_operand(val)]
        return instr

    if head == "icmp":
        rest = _drop_noise(toks[1:])
        pred = rest[0]
        w = int_width(rest[1]) if len(rest) > 1 else None
        if w is None:
            # pointer comparison
            instr.op = "opaque"
            return instr
        instr.op = "icmp"
        instr.attrs["pred"] = pred
        instr.attrs["width"] = w
        ops = split_top(" ".join(rest[2:]))
        if len(ops) != 2:
            raise ParseError(f"icmp needs 2 operands: {raw!r}")
        instr.args = [_operand(ops[0]), _operand(ops[1])]
        return instr

    if head == "select":
        parts = split_top(body[len("select"):].strip())
        if len(parts) != 3:
            instr.op = "opaque"
            return instr
        w = int_width(parts[1].split()[0])
        instr.op = "select"
        instr.attrs["width"] = w if w else 0
        instr.args = [_operand(parts[0].split()[-1]),
                      _operand(parts[1].split()[-1]),
                      _operand(parts[2].split()[-1])]
        return instr

    if head == "phi":
        rest = _drop_noise(toks[1:])
        w = int_width(rest[0]) if rest else None
        instr.op = "phi"
        instr.attrs["width"] = w if w else 0
        instr.attrs["is_ptr"] = (rest[0] == "ptr") if rest else False
        for p in split_top(" ".join(rest[1:])):
            mm = re.match(r"^\[\s*(\S+)\s*,\s*(\S+)\s*\]$", p.strip())
            if not mm:
                raise ParseError(f"phi arm not understood: {p!r} in {raw!r}")
            instr.args.append(_operand(mm.group(1)))
            instr.attrs.setdefault("from", []).append(
                mm.group(2).lstrip("%"))
        return instr

    if head == "store":
        parts = split_top(body[len("store"):].strip())
        if len(parts) < 2:
            raise ParseError(f"store needs 2 operands: {raw!r}")
        vt = parts[0].split()
        pt = parts[1].split()
        instr.op = "store"
        vty = _lead_type(parts[0])
        instr.attrs["value_ty"] = vty
        instr.attrs["bytes"] = _ty_bytes(vty)
        mm = re.search(r"addrspace\((\d+)\)", parts[1])
        instr.attrs["addrspace"] = int(mm.group(1)) if mm else 0
        instr.args = [_operand(vt[-1]), _operand(pt[-1])]
        return instr

    if head == "load":
        parts = split_top(body[len("load"):].strip())
        instr.op = "load"
        if parts:
            instr.attrs["value_ty"] = _lead_type(parts[0])
        if len(parts) > 1:
            mm = re.search(r"addrspace\((\d+)\)", parts[1])
            instr.attrs["addrspace"] = int(mm.group(1)) if mm else 0
            instr.args = [_operand(parts[1].split()[-1])]
        return instr

    if head == "br":
        instr.op = "br"
        rest = split_top(body[len("br"):].strip())
        if len(rest) == 1:
            instr.attrs["kind"] = "jmp"
            instr.attrs["dest"] = rest[0].split()[-1].lstrip("%")
        else:
            instr.attrs["kind"] = "cond"
            instr.args = [_operand(rest[0].split()[-1])]
            instr.attrs["then"] = rest[1].split()[-1].lstrip("%")
            instr.attrs["else"] = rest[2].split()[-1].lstrip("%")
        return instr

    if head in ("ret", "unreachable"):
        instr.op = "ret"
        return instr

    if head in ("fence", "nop"):
        instr.op = "fence"
        return instr

    if head == "switch":
        instr.op = "switch"  # unsupported terminator; slicer will refuse
        return instr

    instr.op = "opaque"
    # Keep the register operands even though the instruction is not
    # modelled. The slicer still refuses an opaque instruction, so this
    # cannot widen what gets translated. What it allows is asking whether a
    # value depends on the lane id, which is a question about the graph
    # rather than about the instruction: `uitofp i32 %tx to float` cannot be
    # translated and still carries the lane id straight through.
    # Keep the opcode name too. The slicer still refuses to translate an
    # opaque instruction, but it needs the name to tell a conversion, which
    # is a function of its operand, from something that may not be.
    instr.attrs["head"] = head
    # Read the operands from the right of the `=`, so the instruction's own
    # destination is not counted as one of its inputs.
    rhs = text.split("=", 1)[1] if "=" in text else text
    instr.args = [_operand(t) for t in _OPAQUE_REG.findall(rhs)]
    return instr


# A register operand of an instruction this parser does not model. The `%`
# is kept, because that is how every other operand reaches the slicer.
_OPAQUE_REG = re.compile(r"(?<![\w.$])(%[A-Za-z0-9_.$]+)")

_DILOC = re.compile(
    r"^!(\d+)\s*=\s*!DILocation\(\s*line:\s*(\d+)"
    r"(?:.*?\bscope:\s*!(\d+))?")


def _parse_debug(text: str) -> tuple[dict[int, int], str | None]:
    """Map each `!DILocation` id to a line in the kernel's own source file.

    A location that came from an inlined header carries that header's line
    number, which would point at the wrong place. Each location is therefore
    resolved to its own file, and only the kernel's own lines are kept.
    """
    files: dict[int, str] = {}
    scope_file: dict[int, int] = {}
    locs: list[tuple[int, int, int]] = []       # id, line, scope id
    fname: str | None = None

    for s_ in text.splitlines():
        s_ = s_.strip()
        if not s_.startswith("!"):
            continue
        mf = _DIFILE_ID.match(s_)
        if mf:
            fid, name = int(mf.group(1)), mf.group(2)
            files[fid] = name
            if fname is None:
                fname = name
            continue
        ms = _DISCOPE.match(s_)
        if ms:
            scope_file[int(ms.group(1))] = int(ms.group(2))
            continue
        ml = _DILOC.match(s_)
        if ml:
            scope = ml.group(3)
            locs.append((int(ml.group(1)), int(ml.group(2)),
                         int(scope) if scope else -1))

    lines_by_id: dict[int, int] = {}
    for lid, line, scope in locs:
        fid = scope_file.get(scope)
        if fid is None:
            # No resolvable scope. Keep the line only when the module has
            # one file, where it cannot be attributed to the wrong one.
            if len(files) == 1:
                lines_by_id[lid] = line
            continue
        if files.get(fid) == fname:
            lines_by_id[lid] = line
    return lines_by_id, fname


_DIFILE_ID = re.compile(r'^!(\d+)\s*=\s*!DIFile\(filename:\s*"([^"]*)"')
# DISubprogram, DILexicalBlock and DILexicalBlockFile all name their file.
_DISCOPE = re.compile(
    r"^!(\d+)\s*=\s*(?:distinct\s+)?!DI(?:Subprogram|LexicalBlock"
    r"|LexicalBlockFile)\(.*?\bfile:\s*!(\d+)")

_LDS_GLOBAL = re.compile(
    r"^(@[\w.$\-]+)\s*=\s.*?addrspace\(3\)\s+global\s+"
    r"(\[[^\]]+\]|[\w.]+)")


def _lds_elem_ty(ty: str) -> str:
    """The element type of an LDS global's declared type.

    `[64 x float]` gives `float`, and a bare `float` gives itself. The
    element type is what every reader of those bytes sees, which is not
    always what a store writes: a compiler that folds a bitcast away
    stores `i32` into a buffer declared `float`.
    """
    ty = ty.strip()
    while ty.startswith("["):
        inner = ty[1:-1] if ty.endswith("]") else ty[1:]
        parts = inner.split(" x ", 1)
        if len(parts) != 2:
            return ty
        ty = parts[1].strip()
    return ty


def _parse_lds(text: str) -> tuple[dict[str, int], dict[str, str]]:
    """LDS globals, by symbol: their size in bytes, and their element type.

    The compiler knows the size, so a case file never has to state it.

    The element type is kept because a store's own type does not always
    say what the bytes hold. `__shared__ float s[1]` written through a
    bitcast compiles to `store i32` into a global declared `float`, and
    P0-6 needs the float to tell two patterns of one number from two
    numbers.
    """
    out: dict[str, int] = {}
    tys: dict[str, str] = {}
    for line in text.splitlines():
        m = _LDS_GLOBAL.match(line.strip())
        if not m:
            continue
        try:
            out[m.group(1)] = _ty_bytes(m.group(2))
        except ParseError:
            # An LDS global whose width is not understood. Leave it out; a
            # kernel that touches it is refused rather than guessed at.
            continue
        tys[m.group(1)] = _lds_elem_ty(m.group(2))
    return out, tys


def parse_module(text: str) -> dict[str, Function]:
    """Parse every `define`d function body in an .ll file."""
    funcs: dict[str, Function] = {}
    dbg_line, src_file = _parse_debug(text)
    lds, lds_ty = _parse_lds(text)
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        m = _DEFINE.match(lines[i].strip())
        if not m:
            i += 1
            continue
        name, sig = m.group(1), m.group(2)
        params = _parse_params(sig)
        blocks: dict[str, Block] = {}
        order: list[str] = []
        cur = Block(label="0")
        blocks["0"] = cur
        order.append("0")
        i += 1
        while i < len(lines) and lines[i].strip() != "}":
            s = lines[i].strip()
            if not s or s.startswith(";"):
                i += 1
                continue
            lm = _LABEL.match(s)
            if lm:
                label = lm.group(1)
                preds = []
                if lm.group(2):
                    preds = [p.strip().lstrip("%")
                             for p in lm.group(2).split(",") if p.strip()]
                cur = Block(label=label, preds=preds)
                blocks[label] = cur
                order.append(label)
                i += 1
                continue
            ins = _parse_instr(s, i + 1, cur.label)
            if ins.op in ("br", "ret", "switch"):
                cur.term = ins
            elif ins.op != "nop":
                cur.instrs.append(ins)
            i += 1
        _fix_entry_label(blocks, order)
        funcs[name] = Function(name=name, params=params, blocks=blocks,
                               order=order, dbg_line=dbg_line,
                               source_file=src_file, lds=lds,
                               lds_ty=lds_ty)
        i += 1
    return funcs


def _fix_entry_label(blocks: dict[str, Block], order: list[str]) -> None:
    """Give the entry block its real name.

    LLVM prints the entry block without a label line, but other blocks still
    refer to it by its implicit number (for example `preds = %9`). We parse it
    under the placeholder "0", then rename it to the one referenced label that
    has no block of its own.
    """
    referenced: set[str] = set()
    for b in blocks.values():
        referenced.update(b.preds)
        for ins in b.instrs:
            if ins.op == "phi":
                referenced.update(ins.attrs.get("from", []))
        if b.term is not None and b.term.op == "br":
            for key in ("dest", "then", "else"):
                if key in b.term.attrs:
                    referenced.add(str(b.term.attrs[key]))
    missing = sorted(referenced - set(blocks.keys()))
    if not missing:
        return
    if len(missing) > 1:
        raise ParseError(f"more than one undefined block label: {missing}")
    real = missing[0]
    entry = blocks.pop("0")
    entry.label = real
    for ins in entry.instrs:
        ins.block = real
    if entry.term is not None:
        entry.term.block = real
    blocks[real] = entry
    order[order.index("0")] = real
