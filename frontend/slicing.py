"""Slice a parsed AMDGPU function into KIR.

KIR keeps the kernel's integer and control skeleton: every instruction that
feeds a global store address, a store predicate or a branch condition. Nothing
else can move an address, so everything else is dropped.

Control flow is kept whole. Loops are kept as loops. The Lean interpreter runs
them, so a loop-carried address needs no closed form.

If any needed value cannot be translated exactly, the slicer raises `Refusal`.
A refusal is reported as UNDECIDED. It is never reported as a PASS.

Derived from the design of facebookresearch/lean_kernel_verify (MIT).
"""

from __future__ import annotations

import re

from llir import Function, Instr

MASK64 = (1 << 64) - 1


class Refusal(Exception):
    """The slicer cannot translate this construct exactly."""

    def __init__(self, reason: str, where: str = ""):
        super().__init__(reason + (f" at {where}" if where else ""))
        self.reason = reason
        self.where = where


_ID_SYM = {"bx": "bx", "by": "by", "bz": "bz",
           "tx": "tx", "ty": "ty", "tz": "tz"}

_LOAD_TY_BYTES = {"i8": 1, "i16": 2, "i32": 4, "i64": 8, "float": 4,
                  "double": 8, "half": 2, "ptr": 8}

_VECTOR_TY = re.compile(r"^<\s*(\d+)\s*x\s*(.+?)\s*>$")


def _vector_bytes(ty: str) -> int | None:
    """Width of a vector type, such as `<16 x float>`, else None."""
    m = _VECTOR_TY.match(ty.strip())
    if m is None:
        return None
    elem = _LOAD_TY_BYTES.get(m.group(2).strip())
    return None if elem is None else int(m.group(1)) * elem


_FP_TYS = {"float": 32, "double": 64, "half": 16, "bfloat": 16,
           "fp128": 128, "x86_fp80": 80}


_INT_TYS = {"i16": 16, "i32": 32, "i64": 64, "i128": 128}


def _fp_width_of(ins, buf_ty: str = "") -> int:
    """The stored value's width in bits if it holds a float, else 0.

    The type is read from the instruction's own text first, which is where
    LLVM writes it: `store float %x, ptr addrspace(3) %p`.

    That is not always enough, and a compiled kernel showed why. A value
    built as a bit pattern and bitcast to a float gets the bitcast folded
    away, so `__shared__ float s[1]` written through `__uint_as_float`
    compiles to `store i32 %3` into a global declared `float`. The store
    says integer; the buffer, and every reader of those bytes, says float.

    So when the store writes an integer of the same width as the buffer's
    element type, and that element type is a float, the buffer wins. The
    bytes hold a float whatever the store called it.

    A type neither table names reads as 0, which keeps the stricter
    answer: P0-6 then compares bit patterns.

    Reading the buffer cannot produce a wrong PASS. Calling a site a float
    only moves a fault to undecided, and undecided is not a pass. A
    program that deliberately stores integers into a float buffer and
    reads them back as integers would get undecided where a fault was
    meant, which is the honest ask: read the site and decide.
    """
    ty = (ins.attrs.get("value_ty") or "").strip()
    w = _FP_TYS.get(ty, 0)
    if w:
        return w
    iw = _INT_TYS.get(ty, 0)
    if iw and buf_ty:
        bw = _FP_TYS.get(buf_ty.strip(), 0)
        if bw == iw:
            return bw
    return 0


def _ty_bytes_of(ins: Instr) -> int:
    ty = str(ins.attrs.get("value_ty", ""))
    b = _LOAD_TY_BYTES.get(ty)
    if b is None:
        b = _vector_bytes(ty)
    if b is None:
        raise Refusal(f"load of unknown width `{ty}`", ins.raw)
    return b


_BIN_OK = {"add", "sub", "mul", "shl", "lshr", "ashr", "and", "or", "xor",
           "udiv", "sdiv", "urem", "srem", "smin", "smax", "umin", "umax"}
_CMP_OK = {"eq", "ne", "slt", "sle", "sgt", "sge", "ult", "ule", "ugt", "uge"}


class Slicer:
    def __init__(self, fn: Function, arg_names: dict[int, str]):
        self.fn = fn
        self.arg_names = arg_names
        self.param_of = {p.reg: p.idx for p in fn.params}
        self.ptr_params = {p.reg for p in fn.params if p.ty == "ptr"}
        # LDS (`addrspace(3)`) globals become extra buffers, numbered after
        # the kernel parameters. The compiler states their size, so a case
        # file never has to.
        self.lds_sizes: dict[str, int] = dict(fn.lds)
        #: Each LDS global's element type. P0-6 reads it when a
        #: store's own type does not say what the bytes hold.
        self.lds_ty: dict[str, str] = dict(fn.lds_ty)
        self.lds_buf: dict[str, int] = {}
        self.lds_base = len(fn.params)
        # LDS accesses that could not be sliced. These disable the race spec
        # only: a missed access could hide a race, so it must not report PASS.
        self.lds_refusals: list[dict] = []
        self.kept_lds: set[int] = set()
        self.defs: dict[str, Instr] = {}
        for b in fn.blocks.values():
            for ins in b.instrs:
                if ins.dst:
                    self.defs[ins.dst] = ins
        self.order = [l for l in fn.order if l in fn.blocks]
        self.bidx = {l: i for i, l in enumerate(self.order)}
        self.needed: set[str] = set()
        self.reg_index: dict[str, int] = {}
        # LDS store instruction id -> the token it stores, for the stores
        # whose value the slicer could translate. P0-6 compares two lanes
        # with it; an absent entry means the value is not known.
        self.lds_values: dict[int, str] = {}
        self.refusals: list[dict] = []
        # Loads whose address could not be sliced. These disable the bounds
        # spec, but they do not disable the coverage spec, which never looks
        # at a load.
        self.load_refusals: list[dict] = []
        self.kept_loads: set[int] = set()

    # ---------------------------------------------------------- resolution

    def resolve(self, tok: str, depth: int = 0) -> str:
        """Follow `bitcast`/`ptrtoint`/`inttoptr` chains to their source."""
        if depth > 64:
            raise Refusal("copy chain longer than 64")
        ins = self.defs.get(tok)
        if ins is not None and ins.op == "copy":
            return self.resolve(ins.args[0], depth + 1)
        return tok

    def _literal(self, tok: str) -> int | None:
        t = tok.strip()
        if t == "true":
            return 1
        if t in ("false", "null", "zeroinitializer"):
            return 0
        if t in ("poison", "undef"):
            raise Refusal(f"operand is {t}")
        try:
            return int(t, 0)
        except ValueError:
            return None

    # -------------------------------------------------------------- needs

    def mark(self, tok: str) -> None:
        """Mark a value as needed, and everything it depends on.

        Atomic: if any dependency cannot be translated, nothing is marked.
        A half-marked graph would emit an instruction whose operand has no
        register, so this has to be all or nothing.
        """
        snapshot = set(self.needed)
        try:
            self._mark(tok)
        except Refusal:
            self.needed = snapshot
            raise

    def _mark(self, tok: str) -> None:
        stack = [tok]
        while stack:
            cur = self.resolve(stack.pop())
            if cur in self.needed:
                continue
            if self._literal(cur) is not None:
                continue
            if cur in self.lds_sizes:
                if cur not in self.lds_buf:
                    self.lds_buf[cur] = self.lds_base + len(self.lds_buf)
                self.needed.add(cur)
                continue
            if cur.startswith("@"):
                raise Refusal(f"global {cur} is not an LDS buffer")
            if not cur.startswith("%"):
                raise Refusal(f"operand {cur!r} is neither register nor literal")
            if cur in self.param_of:
                self.needed.add(cur)
                continue
            ins = self.defs.get(cur)
            if ins is None:
                raise Refusal(f"no definition for {cur}")
            self._check_supported(ins)
            self.needed.add(cur)
            if ins.op == "phi":
                stack.extend(ins.args)
            elif ins.op == "gep":
                stack.append(ins.args[0])
                stack.append(ins.args[1])
            else:
                stack.extend(ins.args)

    # Which lane ids a value may depend on. `_mark` asks whether a value
    # can be translated; this asks only whether it reaches a lane id, so it
    # must walk through instructions `_mark` would refuse. A float
    # conversion cannot be translated and still carries the lane id
    # straight through.
    _LANE_IDS = ("tx", "ty", "tz")

    # Instructions this slicer does not translate but which are plain
    # functions of their operands: the same operand always gives the same
    # result. Reaching no lane id through only these does prove every lane
    # stores one value. Arithmetic is deliberately absent. `fadd` is a
    # function of its operands under the default floating-point
    # environment, and nothing here has checked that it is compiled under
    # one, so it is left out rather than assumed.
    _PURE_OPAQUE = ("uitofp", "sitofp", "fptoui", "fptosi",
                    "fpext", "fptrunc", "bitcast")

    def _lds_sym_of(self, tok: str) -> str:
        """The LDS global a pointer operand resolves to, or "".

        A store's pointer may be the global itself or a `getelementptr`
        from it, so the walk follows definitions until it finds a symbol
        this kernel's LDS table names.
        """
        seen: set[str] = set()
        stack = [tok]
        while stack:
            cur = stack.pop()
            try:
                cur = self.resolve(cur)
            except Refusal:
                continue
            if cur in seen:
                continue
            seen.add(cur)
            if cur in self.lds_sizes:
                return cur
            ins = self.defs.get(cur)
            if ins is None or not ins.args:
                continue
            stack.extend(ins.args)
        return ""

    def lane_dep(self, tok: str) -> str:
        """`invariant`, `varying` or `unknown` for one stored value.

        `invariant` means every lane of a wavefront stores the same thing,
        which makes a write to one byte by many lanes a legal broadcast
        whatever order they land in.

        `varying` means the value reads a lane id. That is **not** enough to
        call the store a fault: dependence over-approximates difference, and
        `t / 1000` reads the lane id while being 0 for every lane of a
        64-lane wavefront. Deciding a fault needs the values compared, not
        their dependence.

        `unknown` means the walk stopped at something it cannot see
        through, such as a load or an opaque call.
        """
        seen: set[str] = set()
        stack = [tok]
        unknown = False
        # An instruction this slicer does not model may not be a pure
        # function of its operands, so reaching no lane id through one does
        # not prove the value is the same in every lane. Such an
        # instruction is still walked, because finding a lane id behind it
        # does prove dependence, but it rules out answering `invariant`.
        impure = False
        while stack:
            cur = stack.pop()
            try:
                cur = self.resolve(cur)
            except Refusal:
                unknown = True
                continue
            if cur in seen:
                continue
            seen.add(cur)
            if self._literal(cur) is not None:
                continue
            if cur in self.lds_sizes or cur.startswith("@"):
                # A buffer address is the same for every lane.
                continue
            if not cur.startswith("%"):
                unknown = True
                continue
            if cur in self.param_of:
                # A kernel argument is the same for every work item.
                continue
            ins = self.defs.get(cur)
            if ins is None:
                unknown = True
                continue
            if ins.op == "id":
                if ins.attrs.get("which") in self._LANE_IDS:
                    return "varying"
                # A workgroup id is the same for every lane in the group.
                continue
            if ins.op == "opaque":
                if ins.attrs.get("head") not in self._PURE_OPAQUE:
                    impure = True
            elif ins.op in ("load", "call"):
                impure = True
            if not ins.args:
                unknown = True
                continue
            stack.extend(ins.args)
        return "unknown" if unknown or impure else "invariant"

    def _check_supported(self, ins: Instr) -> None:
        if ins.op == "bin":
            if ins.attrs.get("kind") not in _BIN_OK:
                raise Refusal(f"binary op `{ins.attrs.get('kind')}`", ins.raw)
        elif ins.op == "icmp":
            if ins.attrs.get("pred") not in _CMP_OK:
                raise Refusal(f"compare `{ins.attrs.get('pred')}`", ins.raw)
        elif ins.op == "cast":
            if ins.attrs.get("kind") not in ("zext", "sext", "trunc"):
                raise Refusal(f"cast `{ins.attrs.get('kind')}`", ins.raw)
        elif ins.op == "gep":
            if "index_width" not in ins.attrs:
                raise Refusal("getelementptr without an index", ins.raw)
        elif ins.op == "id":
            if ins.attrs.get("which") not in _ID_SYM:
                raise Refusal("unknown id intrinsic", ins.raw)
        elif ins.op in ("select", "phi"):
            pass
        elif ins.op == "load":
            raise Refusal("an address or a condition depends on a memory load",
                          ins.raw)
        else:
            raise Refusal(f"unsupported instruction `{ins.op}`", ins.raw)

    # ------------------------------------------------------------ emitting

    def opd(self, tok: str) -> dict:
        tok = self.resolve(tok)
        lit = self._literal(tok)
        if lit is not None:
            return {"i": lit & MASK64}
        if tok not in self.reg_index:
            raise Refusal(f"register {tok} was not marked as needed")
        return {"r": self.reg_index[tok]}

    def emit_instr(self, ins: Instr) -> dict:
        dst = self.reg_index[ins.dst]
        if ins.op == "id":
            return {"dst": dst, "op": "sym",
                    "sym": _ID_SYM[ins.attrs["which"]]}
        if ins.op == "bin":
            return {"dst": dst, "op": "bin", "kind": ins.attrs["kind"],
                    "w": int(ins.attrs["width"]),
                    "a": self.opd(ins.args[0]), "b": self.opd(ins.args[1])}
        if ins.op == "cast":
            return {"dst": dst, "op": "cast", "kind": ins.attrs["kind"],
                    "frm": int(ins.attrs["from"]), "w": int(ins.attrs["to"]),
                    "a": self.opd(ins.args[0])}
        if ins.op == "icmp":
            return {"dst": dst, "op": "icmp", "kind": ins.attrs["pred"],
                    "w": int(ins.attrs["width"]),
                    "a": self.opd(ins.args[0]), "b": self.opd(ins.args[1])}
        if ins.op == "select":
            return {"dst": dst, "op": "sel", "c": self.opd(ins.args[0]),
                    "a": self.opd(ins.args[1]), "b": self.opd(ins.args[2])}
        if ins.op == "gep":
            return {"dst": dst, "op": "gep",
                    "base": self.opd(ins.args[0]),
                    "idx": self.opd(ins.args[1]),
                    "idxw": int(ins.attrs["index_width"]),
                    "scale": int(ins.attrs["elem_bytes"]),
                    "off": int(ins.attrs.get("base_const", 0)) & MASK64}
        raise Refusal(f"cannot emit `{ins.op}`", ins.raw)

    def emit_phi(self, ins: Instr) -> dict:
        froms = ins.attrs.get("from", [])
        if len(froms) != len(ins.args):
            raise Refusal("phi arms and labels disagree", ins.raw)
        arms = []
        for val, lab in zip(ins.args, froms):
            if lab not in self.bidx:
                raise Refusal(f"phi names unknown block {lab}", ins.raw)
            arms.append([self.bidx[lab], self.opd(val)])
        return {"dst": self.reg_index[ins.dst], "arms": arms}

    def emit_term(self, label: str) -> dict:
        t = self.fn.blocks[label].term
        if t is None:
            raise Refusal(f"block {label} has no terminator")
        if t.op == "ret":
            return {"t": "ret"}
        if t.op == "switch":
            raise Refusal("switch terminator", t.raw)
        if t.attrs.get("kind") == "jmp":
            dest = str(t.attrs["dest"])
            if dest not in self.bidx:
                raise Refusal(f"branch to unknown block {dest}", t.raw)
            return {"t": "jmp", "b": self.bidx[dest]}
        th, el = str(t.attrs["then"]), str(t.attrs["else"])
        if th not in self.bidx or el not in self.bidx:
            raise Refusal("branch to unknown block", t.raw)
        return {"t": "br", "c": self.opd(t.args[0]),
                "then": self.bidx[th], "else": self.bidx[el]}

    # ----------------------------------------------------------------- run

    # Opaque heads that cannot touch memory. Anything else found in a live
    # block is refused by `_sweep_memory`, which is the only safe default:
    # an instruction this model drops is an access it never saw, and an
    # access it never saw cannot be bounded.
    _NO_MEMORY_OPAQUE = (
        # Floating-point arithmetic.
        "fadd", "fsub", "fmul", "fdiv", "frem", "fneg", "fcmp",
        # Conversions.
        "uitofp", "sitofp", "fptoui", "fptosi", "fpext", "fptrunc",
        "bitcast", "inttoptr", "ptrtoint", "addrspacecast",
        # Vectors and aggregates, which move values and not memory.
        "extractelement", "insertelement", "shufflevector",
        "extractvalue", "insertvalue",
        "freeze",
    )

    def _sweep_memory(self) -> None:
        """Refuse any unmodelled instruction in a live block.

        `_check_supported` only sees instructions the backward slice
        reaches, so an instruction whose result nothing uses is never
        checked. A dead `atomicrmw` was dropped in exactly that way, and
        P0-1 then reported PASS over a kernel whose only out-of-bounds
        access was that atomic. A wrong PASS is the one answer this tool
        must never give, so the sweep runs over every instruction whether
        or not anything depends on it.
        """
        for label in self.order:
            for ins in self.fn.blocks[label].instrs:
                if ins.op != "opaque":
                    continue
                head = ins.attrs.get("head")
                if head not in self._NO_MEMORY_OPAQUE:
                    # A call carries its callee, not a head. Saying
                    # "`None` is not modelled" named nothing.
                    what = head or ins.attrs.get("callee") or "this call"
                    raise Refusal(
                        f"`{what}` is not modelled, and an instruction this "
                        "model drops is an access it never saw; an access "
                        "it never saw cannot be bounded",
                        ins.raw)

    def build(self, addrspace: int = 1) -> dict:
        fn = self.fn
        src = fn.source_file.split("/")[-1] if fn.source_file else None

        # 0. Nothing unmodelled may be dropped, dead or not.
        self._sweep_memory()

        # 1. Collect the stores we care about, plus every branch condition.
        stores: list[tuple[str, Instr]] = []
        for label in self.order:
            for ins in fn.blocks[label].instrs:
                if ins.op == "store" and ins.attrs.get("addrspace") == addrspace:
                    stores.append((label, ins))
            t = fn.blocks[label].term
            if t is not None and t.op == "br" and t.attrs.get("kind") == "cond":
                self.mark(t.args[0])
            if t is not None and t.op == "switch":
                raise Refusal("switch terminator", t.raw)

        loads: list[tuple[str, Instr]] = []
        for label in self.order:
            for ins in fn.blocks[label].instrs:
                if ins.op == "load" \
                        and ins.attrs.get("addrspace") == addrspace:
                    loads.append((label, ins))

        site_names: list[str] = []
        site_of: dict[int, int] = {}
        seen_at: dict[str, int] = {}

        # At -O2 the compiler drops the line table on about half of the LDS
        # accesses, and a line inlined from a header is dropped on purpose,
        # because it belongs to that header and not to this kernel. Fall back
        # to the last line of this kernel seen before the instruction, in IR
        # order, and mark it `~`, which reads as "at or after this line". The
        # IR line goes in the name too, so the exact instruction is never
        # lost.
        approx: dict[int, int] = {}
        last: int | None = None
        for label in self.order:
            for ins in fn.blocks[label].instrs:
                ln = fn.line_of(ins)
                if ln is not None:
                    last = ln
                elif last is not None:
                    approx[id(ins)] = last

        def name_of(ins: Instr, tag: str) -> str:
            sline = fn.line_of(ins)
            near = False
            if sline is None:
                sline = approx.get(id(ins))
                near = sline is not None
            if src and sline:
                key = f"{src}:{sline}"
                if near:
                    key += f"~ir{ins.line}"
                n = seen_at.get(key, 0)
                seen_at[key] = n + 1
                return f"{key}#{n}"
            return f"ir:{ins.line}{tag}"

        for label, ins in stores:
            self.mark(ins.args[1])
            site_of[id(ins)] = len(site_names)
            site_names.append(name_of(ins, ""))

        for label in self.order:
            for ins in fn.blocks[label].instrs:
                if ins.op == "barrier":
                    site_of[id(ins)] = len(site_names)
                    site_names.append(name_of(ins, "B"))

        # LDS accesses, for the race spec. A refusal here blocks that spec
        # only, because no other spec looks at LDS.
        lds_acc: list[tuple[str, Instr]] = []
        for label in self.order:
            for ins in fn.blocks[label].instrs:
                if ins.op in ("store", "load") \
                        and ins.attrs.get("addrspace") == 3:
                    lds_acc.append((label, ins))

        for label, ins in loads:
            if not ins.args:
                self.load_refusals.append(
                    {"reason": "load without an address", "where": ins.raw})
                continue
            try:
                self.mark(ins.args[0])
            except Refusal as r:
                self.load_refusals.append(
                    {"reason": r.reason, "where": r.where or ins.raw})
                continue
            self.kept_loads.add(id(ins))
            site_of[id(ins)] = len(site_names)
            site_names.append(name_of(ins, "L"))

        for label, ins in lds_acc:
            arg = ins.args[1] if ins.op == "store" else (
                ins.args[0] if ins.args else None)
            if arg is None:
                self.lds_refusals.append(
                    {"reason": "LDS access without an address",
                     "where": ins.raw})
                continue
            try:
                self.mark(arg)
                # Work the width out now, inside the guard, so an access
                # this tool cannot read blocks the race spec alone.
                if ins.op == "store":
                    int(ins.attrs["bytes"])
                else:
                    _ty_bytes_of(ins)
            except (Refusal, KeyError, ValueError) as r:
                reason = r.reason if isinstance(r, Refusal) else \
                    f"LDS access of unknown width: {r}"
                where = (r.where if isinstance(r, Refusal) else None) \
                    or ins.raw
                self.lds_refusals.append({"reason": reason, "where": where})
                continue
            self.kept_lds.add(id(ins))
            site_of[id(ins)] = len(site_names)
            # The letter says load or store, as it does for global
            # accesses. Every LDS access used to be named `S`, so a P0-13
            # finding about a read pointed the reader at a store that is
            # not there.
            site_names.append(name_of(ins, "S" if ins.op == "store" else "L"))

        # 1b. Mark the value each kept LDS store writes, where it can be
        #     translated. This has to run before the next step, which hands
        #     out register slots: a value marked after that has no slot and
        #     cannot be emitted. A value that cannot be translated is left
        #     out and the kernel is still accepted, because only P0-6 reads
        #     a stored value and it treats an absent one as unknown.
        for label in self.order:
            for ins in fn.blocks[label].instrs:
                if ins.op != "store" or id(ins) not in self.kept_lds:
                    continue
                try:
                    self.mark(ins.args[0])
                except Refusal:
                    continue
                self.lds_values[id(ins)] = ins.args[0]

        # 2. Give every needed value a register index. Parameters come first,
        #    so the case file can bind them by position. LDS buffers follow.
        for p in fn.params:
            self.reg_index[p.reg] = len(self.reg_index)
        for sym in self.lds_buf:
            self.reg_index[sym] = len(self.reg_index)
        for label in self.order:
            for ins in fn.blocks[label].instrs:
                if ins.dst and ins.dst in self.needed \
                        and ins.dst not in self.reg_index:
                    self.reg_index[ins.dst] = len(self.reg_index)

        # 3. Emit the blocks, keeping control flow whole.
        blocks = []
        for label in self.order:
            blk = fn.blocks[label]
            phis, steps = [], []
            for ins in blk.instrs:
                if ins.op == "phi":
                    if ins.dst in self.needed:
                        phis.append(self.emit_phi(ins))
                    continue
                if ins.op == "store" \
                        and ins.attrs.get("addrspace") == addrspace:
                    steps.append({"op": "store", "site": site_of[id(ins)],
                                  "ptr": self.opd(ins.args[1]),
                                  "bytes": int(ins.attrs["bytes"])})
                    continue
                if ins.op == "barrier":
                    steps.append({"op": "barrier",
                                  "site": site_of[id(ins)]})
                    continue
                if ins.op in ("store", "load") \
                        and ins.attrs.get("addrspace") == 3:
                    if id(ins) in self.kept_lds:
                        is_st = ins.op == "store"
                        step = {
                            "op": "ldsStore" if is_st else "ldsLoad",
                            "site": site_of[id(ins)],
                            "ptr": self.opd(ins.args[1] if is_st
                                            else ins.args[0]),
                            "bytes": int(ins.attrs["bytes"]) if is_st
                            else _ty_bytes_of(ins)}
                        if is_st:
                            # Whether every lane stores the same thing.
                            # P0-6 needs this to tell a legal broadcast
                            # from an unordered write.
                            step["lane"] = self.lane_dep(ins.args[0])
                            # And whether the value is a float, with its
                            # width. P0-6 needs it to tell two patterns of
                            # one number from two numbers: `-0.0` and
                            # `0.0` differ in bits and not in value, and
                            # so do two `nan` payloads.
                            step["fp"] = _fp_width_of(
                                ins, self.lds_ty.get(
                                    self._lds_sym_of(ins.args[1]), ""))
                            # And the value itself when step 1b could
                            # translate it, so two lanes can be compared
                            # rather than only their dependence.
                            tok = self.lds_values.get(id(ins))
                            if tok is not None:
                                step["value"] = self.opd(tok)
                        steps.append(step)
                    continue
                if ins.op == "load" and id(ins) in self.kept_loads:
                    steps.append({"op": "load", "site": site_of[id(ins)],
                                  "ptr": self.opd(ins.args[0]),
                                  "bytes": _ty_bytes_of(ins)})
                    continue
                if ins.dst and ins.dst in self.needed:
                    steps.append(self.emit_instr(ins))
            blocks.append({"phis": phis, "steps": steps,
                           "term": self.emit_term(label)})

        params = [{"index": p.idx,
                   "name": self.arg_names.get(p.idx, f"arg{p.idx}"),
                   "reg": self.reg_index[p.reg],
                   "is_ptr": p.ty == "ptr"} for p in fn.params]

        return {
            "kir_version": "0.3",
            "kernel": fn.name,
            "source_file": src,
            "nregs": len(self.reg_index),
            "entry": self.bidx[fn.entry],
            "params": params,
            "blocks": blocks,
            "sites": site_names,
            "refusals": self.refusals,
            "load_refusals": self.load_refusals,
            "n_stores": len(stores),
            "n_loads": len(self.kept_loads),
            "n_barriers": sum(1 for b in fn.blocks.values()
                              for i in b.instrs if i.op == "barrier"),
            "lds": [{"sym": sym, "reg": self.reg_index[sym], "buf": buf,
                     "bytes": self.lds_sizes[sym]}
                    for sym, buf in self.lds_buf.items()],
            "n_lds": len(self.kept_lds),
            "lds_refusals": self.lds_refusals,
        }


def build_kir(fn: Function, arg_names: dict[int, str],
              addrspace: int = 1) -> dict:
    """Slice `fn` into KIR, or record why it cannot be sliced."""
    s = Slicer(fn, arg_names)
    try:
        return s.build(addrspace)
    except Refusal as r:
        return {
            "kir_version": "0.3",
            "kernel": fn.name,
            "source_file": fn.source_file,
            "nregs": 0, "entry": 0, "params": [], "blocks": [], "sites": [],
            "refusals": [{"reason": r.reason, "where": r.where}],
            "load_refusals": [], "n_stores": 0, "n_loads": 0,
            "n_barriers": 0, "lds": [], "n_lds": 0, "lds_refusals": [],
        }
