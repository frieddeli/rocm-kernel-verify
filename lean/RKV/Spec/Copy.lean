/-
  P0-9: a graph's memory-copy nodes stay inside their buffers.

  A graph node need not be a kernel. It may be a memory copy, and a copy
  that runs off the end of a buffer is as wrong as a store that does, and
  not visible to any spec that reads a kernel's instructions: there are no
  instructions to read.

  A copy is decided by arithmetic alone, with no IR and no interpreter. The
  capture library asks the runtime for each pointer's base and size, so a
  node gives an offset, a size and a byte count for each side, and the
  question is whether the bytes fit.

  Both sides are asked. A copy that reads past the end of its source is a
  fault even when the destination is large enough, because the bytes it
  reads are not the program's.

  What this spec does not answer: a host callback node. That runs
  arbitrary code on the processor, and nothing in a trace says what it
  touches. A graph holding one gets no verdict for it, and saying so is
  the only honest answer.
-/

namespace RKV

/-- One side of a copy: where it starts inside its buffer, how big the
    buffer is, and how many bytes move.

    `off` is already relative to the buffer's base. The capture library
    resolves an interior pointer through the runtime, so a pointer into
    the middle of an allocation arrives here as a base and an offset, not
    as a bare address. -/
structure CopySide where
  /-- Bytes from the buffer's base to where the copy starts. -/
  off  : Nat
  /-- The buffer's size in bytes, as the runtime reports it. -/
  size : Nat
  /-- Which buffer, so a report can name it. -/
  buf  : Nat := 0
  deriving Repr, Inhabited, DecidableEq

/-- A copy node: both sides, and the byte count they share. -/
structure CopyNode where
  dst   : CopySide
  src   : CopySide
  bytes : Nat
  /-- The node's name, for the report. -/
  site  : String := ""
  deriving Repr, Inhabited

/-- Whether one side holds the bytes.

    A zero-byte copy is refused rather than passed. It is not an access,
    and admitting one would let a trace claim an empty copy was checked
    when nothing was. The runtime treats a zero-byte copy as a no-op, so
    refusing one costs nothing and keeps the check honest. -/
def sideFits (s : CopySide) (bytes : Nat) : Bool :=
  0 < bytes && s.off + bytes ≤ s.size

/-- Whether a copy node stays inside both buffers. -/
def copyFits (n : CopyNode) : Bool :=
  sideFits n.dst n.bytes && sideFits n.src n.bytes

/-- What `sideFits` proves: every byte the copy touches on this side is
    inside the buffer.

    The statement is about one byte, named by its distance `i` from where
    the copy starts, because that is what a buffer overrun is: some byte
    of the copy landing at or past `size`. -/
theorem sideFits_sound {s : CopySide} {bytes : Nat}
    (h : sideFits s bytes = true) (i : Nat) (hi : i < bytes) :
    s.off + i < s.size := by
  simp only [sideFits, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨_, hle⟩ := h
  omega

/-- And that a copy which passes touches no byte outside either buffer. -/
theorem copyFits_sound {n : CopyNode} (h : copyFits n = true)
    (i : Nat) (hi : i < n.bytes) :
    n.dst.off + i < n.dst.size ∧ n.src.off + i < n.src.size := by
  simp only [copyFits, Bool.and_eq_true] at h
  exact ⟨sideFits_sound h.1 i hi, sideFits_sound h.2 i hi⟩

/-- A copy of no bytes never passes, on either side. -/
theorem sideFits_pos {s : CopySide} {bytes : Nat}
    (h : sideFits s bytes = true) : 0 < bytes := by
  simp only [sideFits, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.1

/-- Every node of a graph, in order. The first one that does not fit is
    the finding; `none` means they all do. -/
def copiesFit (ns : Array CopyNode) : Option CopyNode :=
  ns.find? (fun n => !copyFits n)

/-- When `copiesFit` says nothing, every node fits. That is the statement
    a verdict rests on: not that some node was checked, but that no node
    was missed. -/
theorem copiesFit_sound {ns : Array CopyNode} (h : copiesFit ns = none)
    (i : Nat) (hi : i < ns.size) : copyFits ns[i] = true := by
  simp only [copiesFit] at h
  by_cases hc : copyFits ns[i] = true
  · exact hc
  · exfalso
    have : (fun n => !copyFits n) ns[i] = true := by
      simp only [Bool.not_eq_true'] at *
      simp [Bool.eq_false_iff.mpr hc]
    rw [Array.find?_eq_none] at h
    exact absurd (h ns[i] (Array.getElem_mem hi)) (by simpa using this)

end RKV
