/-
  RKV.Expr -- the expression language that the frontend emits.

  A value of declared width `w` is stored as its unsigned `w`-bit value inside a
  `BitVec 64`. Every operation masks its result back to `w` bits, so wrap-around
  is modelled exactly. Signed operations sign-extend to 64 bits first.

  Lean 4 core only. No Mathlib. No `sorry`.
-/

namespace RKV

/-- The launch symbols a kernel may read. -/
inductive Sym where
  /-- workgroup (block) ids -/
  | gx | gy | gz
  /-- work item (thread) ids inside the workgroup -/
  | lx | ly | lz
  deriving Repr, DecidableEq, Inhabited

inductive BinOp where
  | add | sub | mul | shl | lshr | ashr | and_ | or_ | xor_
  | udiv | sdiv | urem | srem | smin | smax | umin | umax
  deriving Repr, DecidableEq, Inhabited

inductive CastOp where
  | zext | sext | trunc
  deriving Repr, DecidableEq, Inhabited

inductive CmpOp where
  | eq | ne | slt | sle | sgt | sge | ult | ule | ugt | uge
  deriving Repr, DecidableEq, Inhabited

inductive Expr where
  | const (w : Nat) (v : BitVec 64)
  | sym   (s : Sym)
  | bin   (op : BinOp) (w : Nat) (a b : Expr)
  | cast  (op : CastOp) (frm w : Nat) (a : Expr)
  | icmp  (op : CmpOp) (w : Nat) (a b : Expr)
  | sel   (w : Nat) (c a b : Expr)
  | not1  (a : Expr)
  | and1  (a b : Expr)
  | or1   (a b : Expr)
  deriving Repr, Inhabited

/-- The ids of the work item this evaluation stands for. -/
structure Ctx where
  gx : Nat
  gy : Nat
  gz : Nat
  lx : Nat
  ly : Nat
  lz : Nat
  deriving Repr, Inhabited

@[inline] def wmask (w : Nat) : BitVec 64 :=
  if w == 0 then 0
  else if w ≥ 64 then BitVec.allOnes 64
  else (BitVec.allOnes 64) >>> (64 - w)

/-- Keep only the low `w` bits. -/
@[inline] def zx (w : Nat) (x : BitVec 64) : BitVec 64 := x &&& wmask w

/-- Interpret the low `w` bits of `x` as a signed value, widened to 64 bits. -/
@[inline] def sx (w : Nat) (x : BitVec 64) : BitVec 64 :=
  if w == 0 || w ≥ 64 then x
  else
    let v := zx w x
    if v.getLsbD (w - 1) then v ||| (~~~(wmask w)) else v

@[inline] def ofBool (b : Bool) : BitVec 64 := if b then 1 else 0

def evalBin (op : BinOp) (w : Nat) (a b : BitVec 64) : BitVec 64 :=
  match op with
  | .add  => zx w (a + b)
  | .sub  => zx w (a - b)
  | .mul  => zx w (a * b)
  | .and_ => zx w (a &&& b)
  | .or_  => zx w (a ||| b)
  | .xor_ => zx w (a ^^^ b)
  | .shl  => zx w ((zx w a) <<< (zx w b).toNat)
  | .lshr => zx w ((zx w a) >>> (zx w b).toNat)
  | .ashr => zx w (BitVec.sshiftRight (sx w a) (zx w b).toNat)
  | .udiv => let d := zx w b; if d == 0 then 0 else zx w (BitVec.udiv (zx w a) d)
  | .urem => let d := zx w b; if d == 0 then 0 else zx w (BitVec.umod (zx w a) d)
  | .sdiv => let d := sx w b; if d == 0 then 0 else zx w (BitVec.sdiv (sx w a) d)
  | .srem => let d := sx w b; if d == 0 then 0 else zx w (BitVec.srem (sx w a) d)
  | .smin => if BitVec.slt (sx w a) (sx w b) then zx w a else zx w b
  | .smax => if BitVec.slt (sx w a) (sx w b) then zx w b else zx w a
  | .umin => if BitVec.ult (zx w a) (zx w b) then zx w a else zx w b
  | .umax => if BitVec.ult (zx w a) (zx w b) then zx w b else zx w a

def evalCmp (op : CmpOp) (w : Nat) (a b : BitVec 64) : BitVec 64 :=
  let ua := zx w a
  let ub := zx w b
  let sa := sx w a
  let sb := sx w b
  ofBool <|
    match op with
    | .eq  => ua == ub
    | .ne  => ua != ub
    | .slt => BitVec.slt sa sb
    | .sle => BitVec.sle sa sb
    | .sgt => BitVec.slt sb sa
    | .sge => BitVec.sle sb sa
    | .ult => BitVec.ult ua ub
    | .ule => BitVec.ule ua ub
    | .ugt => BitVec.ult ub ua
    | .uge => BitVec.ule ub ua

def evalCast (op : CastOp) (frm w : Nat) (a : BitVec 64) : BitVec 64 :=
  match op with
  | .zext  => zx w (zx frm a)
  | .sext  => zx w (sx frm a)
  | .trunc => zx w a

@[inline] def Ctx.get (c : Ctx) : Sym → BitVec 64
  | .gx => BitVec.ofNat 64 c.gx
  | .gy => BitVec.ofNat 64 c.gy
  | .gz => BitVec.ofNat 64 c.gz
  | .lx => BitVec.ofNat 64 c.lx
  | .ly => BitVec.ofNat 64 c.ly
  | .lz => BitVec.ofNat 64 c.lz

def eval (c : Ctx) : Expr → BitVec 64
  | .const w v      => zx w v
  | .sym s          => zx 32 (c.get s)
  | .bin op w a b   => evalBin op w (eval c a) (eval c b)
  | .cast op f w a  => evalCast op f w (eval c a)
  | .icmp op w a b  => evalCmp op w (eval c a) (eval c b)
  | .sel _ cnd a b  => if eval c cnd == 0 then eval c b else eval c a
  | .not1 a         => ofBool (eval c a == 0)
  | .and1 a b       => ofBool (eval c a != 0 && eval c b != 0)
  | .or1 a b        => ofBool (eval c a != 0 || eval c b != 0)

/-- True when the expression is a non-zero i1. -/
@[inline] def evalBool (c : Ctx) (e : Expr) : Bool := eval c e != 0

end RKV
