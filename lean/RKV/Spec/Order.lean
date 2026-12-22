/-
  RKV.Spec.Order -- spec P0-14, "ordering between launches".

  The last row of the parent project's evidence table that neither project
  decided. CUTLASS issue 2760: SM90 array and grouped GEMMs never called
  `wait_on_dependent_grids()`, so under programmatic dependent launch they
  could read their inputs before the previous kernel's writes were visible.
  Rare wrong results.

  ROCm has no programmatic dependent launch, so there is no call to leave
  out. Ordering between launches comes from stream order, from an event, or
  -- in a graph -- from an edge. A node that reads a buffer another node
  writes, with no path between them in the graph, is the same defect in the
  form this hardware has: the read may land before the write is visible,
  and nothing in the program says otherwise.

  ## Why this spec can be sound at all

  A graph's edges are the whole of the ordering, so the verdict is only as
  good as the record of them. Two things could hide an edge:

  * `hipGraphAddDependencies` adds edges after the nodes exist, and the
    add-node hooks never see those; and
  * stream capture builds a graph's edges from stream order and passes no
    dependency array at all.

  Either would make a correctly ordered graph read as unordered, which is a
  false fault rather than a wrong PASS -- still wrong. The capture therefore
  records the runtime's own edge count beside its node count, and this spec
  refuses any graph whose recorded edges do not add up to it. The first
  gap is closed by interposing that entry point; the second is caught by
  the count.
-/
import RKV.Kir

namespace RKV.Order

/-- One flat byte range. `len = 0` touches nothing. -/
structure Span where
  base : Nat
  len  : Nat
  deriving Repr, Inhabited, DecidableEq

/-- Two ranges share at least one byte. -/
def overlaps (a b : Span) : Bool :=
  a.len != 0 && b.len != 0 &&
    a.base < b.base + b.len && b.base < a.base + a.len

/-- A node of one graph: what it reads, what it writes, and the nodes it
    waits for, by index.

    A node touches a list of ranges, not one. A copy touches one, and so
    does a memset, but a kernel reads as many buffers as it has pointer
    arguments, and folding those into a single range would cover bytes it
    never touches. A conflict with a byte a node never touched is a
    correct program reported as broken. -/
structure ONode where
  reads  : Array Span
  writes : Array Span
  deps   : Array Nat
  /-- False when the capture could not say what this node touches. A
      kernel node with no footprint is the usual case. -/
  known  : Bool
  deriving Repr, Inhabited

/-- One graph as captured, with the runtime's own edge count. -/
structure OGraph where
  nodes : Array ONode
  /-- How many dependencies the records hold, summed over the nodes. -/
  recordedEdges : Nat
  /-- How many edges the runtime says the graph has. -/
  censusEdges : Nat
  /-- False when an edge was removed, which makes every earlier record of
      it stale. -/
  edgesStable : Bool
  deriving Repr, Inhabited

inductive OFinding where
  /-- Two nodes touch one byte, one of them writes it, and neither waits
      for the other. -/
  | unordered (writer reader base : Nat)
  /-- The records do not add up to the runtime's edge count, so an edge is
      missing from them and no verdict is possible. -/
  | incomplete (recorded census : Nat)
  /-- An edge was removed after it was recorded. -/
  | edgesMoved
  /-- A node whose footprint the capture could not state. -/
  | footprintUnknown (node : Nat)
  deriving Repr, Inhabited, DecidableEq

def OFinding.brief : OFinding → String
  | .unordered w r b =>
      s!"unordered writer={w} reader={r} byte={b} " ++
      "(neither waits for the other)"
  | .incomplete rec cen =>
      s!"incomplete recordedEdges={rec} runtimeEdges={cen} " ++
      "(an edge is missing from the records)"
  | .edgesMoved => "edgesMoved (an edge was removed after it was recorded)"
  | .footprintUnknown n => s!"footprintUnknown node={n}"

def orderBriefOf : Option OFinding → String
  | none => "ok"
  | some f => f.brief

/-- Does node `b` wait, directly or through other nodes, for node `a`? -/
def dependsOn (g : OGraph) : Nat → Nat → Nat → Bool
  | 0, _, _ => false
  | fuel + 1, b, a =>
    if h : b < g.nodes.size then
      let ds := g.nodes[b].deps
      ds.any (fun d => d == a || dependsOn g fuel d a)
    else false

/-- One range meets any of a list of ranges. -/
def touches (ss : Array Span) (s : Span) : Bool :=
  ss.any (fun t => overlaps s t)

/-- The two nodes conflict: one writes a byte the other touches. -/
def conflict (x y : ONode) : Bool :=
  x.writes.any (fun w => touches y.reads w || touches y.writes w)

/-- A byte the writer writes, for the finding to name. -/
def firstWriteBase (x : ONode) : Nat :=
  match x.writes[0]? with
  | some s => s.base
  | none   => 0

/-! ## Theorems -/

theorem overlaps_comm (a b : Span) : overlaps a b = overlaps b a := by
  unfold overlaps
  cases ha : a.len == 0 <;> cases hb : b.len == 0 <;>
    simp_all [Bool.and_comm, Bool.and_left_comm]

theorem overlaps_of_empty_left {a b : Span} (h : a.len = 0) :
    overlaps a b = false := by
  simp [overlaps, h]

theorem overlaps_of_empty_right {a b : Span} (h : b.len = 0) :
    overlaps a b = false := by
  simp [overlaps, h]

/-- An empty list of ranges meets nothing. -/
theorem touches_empty (s : Span) : touches #[] s = false := by
  simp [touches]

/-- A range that holds no byte meets nothing. -/
theorem touches_of_empty {ss : Array Span} {s : Span} (h : s.len = 0) :
    touches ss s = false := by
  unfold touches
  simp [overlaps_of_empty_left h]

/-- A node that writes nothing conflicts with nothing. -/
theorem conflict_of_no_write {x y : ONode} (h : x.writes = #[]) :
    conflict x y = false := by
  simp [conflict, h]

/-- No fuel, no path. -/
theorem dependsOn_zero (g : OGraph) (b a : Nat) :
    dependsOn g 0 b a = false := by
  rfl

/-- A node outside the graph waits for nothing. -/
theorem dependsOn_of_outside {g : OGraph} {b : Nat}
    (h : ¬ b < g.nodes.size) (fuel a : Nat) :
    dependsOn g fuel b a = false := by
  cases fuel with
  | zero => rfl
  | succ n => simp [dependsOn, h]

/-- A direct dependency is a dependency, with one unit of fuel. -/
theorem dependsOn_of_dep {g : OGraph} {b a : Nat}
    (hb : b < g.nodes.size) (h : g.nodes[b].deps.any (· == a) = true)
    (fuel : Nat) : dependsOn g (fuel + 1) b a = true := by
  simp only [dependsOn, hb, reduceDIte]
  rw [Array.any_eq_true] at h ⊢
  obtain ⟨i, hi, hv⟩ := h
  exact ⟨i, hi, by simp_all⟩

/-- The verdict for one ordered pair of nodes. -/
def pairVerdict (g : OGraph) (fuel : Nat) (w r : Nat) : Option OFinding :=
  if hw : w < g.nodes.size then
    if hr : r < g.nodes.size then
      if !g.nodes[w].known then some (.footprintUnknown w)
      else if !g.nodes[r].known then some (.footprintUnknown r)
      else if conflict g.nodes[w] g.nodes[r]
             && !dependsOn g fuel r w
             && !dependsOn g fuel w r then
        some (.unordered w r (firstWriteBase g.nodes[w]))
      else none
    else none
  else none

/-- A finding about a pair always names a real conflict. -/
theorem unordered_needs_conflict {g : OGraph} {fuel w r b : Nat}
    (h : pairVerdict g fuel w r = some (.unordered w r b)) :
    ∃ (hw : w < g.nodes.size) (hr : r < g.nodes.size),
      conflict g.nodes[w] g.nodes[r] = true := by
  unfold pairVerdict at h
  split at h
  · rename_i hw
    split at h
    · rename_i hr
      refine ⟨hw, hr, ?_⟩
      split at h
      · exact absurd h (by simp)
      · split at h
        · exact absurd h (by simp)
        · split at h
          · rename_i hc
            simp only [Bool.and_eq_true] at hc
            exact hc.1.1
          · exact absurd h (by simp)
    · exact absurd h (by simp)
  · exact absurd h (by simp)

/-- Two nodes that do not conflict are never reported. -/
theorem pair_ok_of_no_conflict {g : OGraph} {fuel w r : Nat}
    (hw : w < g.nodes.size) (hr : r < g.nodes.size)
    (hk : g.nodes[w].known = true) (hk2 : g.nodes[r].known = true)
    (h : conflict g.nodes[w] g.nodes[r] = false) :
    pairVerdict g fuel w r = none := by
  simp [pairVerdict, hw, hr, hk, hk2, h]

/-- Walk every ordered pair. -/
def pairFaults (g : OGraph) (fuel : Nat) : Option OFinding :=
  Id.run do
    for w in [0:g.nodes.size] do
      for r in [0:g.nodes.size] do
        if w != r then
          match pairVerdict g fuel w r with
          | some f => return some f
          | none => pure ()
    return none

/-- The verdict for one graph.

    The completeness checks come first: a graph whose edge records do not
    add up to the runtime's own count cannot be judged at all, and saying
    so is the only sound answer. -/
def graphFaults (g : OGraph) (fuel : Nat) : Option OFinding :=
  if !g.edgesStable then some .edgesMoved
  else if g.recordedEdges != g.censusEdges then
    some (.incomplete g.recordedEdges g.censusEdges)
  else pairFaults g fuel

/-- PASS when every conflicting pair is ordered by a path. -/
def ordered (g : OGraph) (fuel : Nat) : Bool :=
  (graphFaults g fuel).isNone

/-- A graph with no nodes has nothing to order. -/
theorem pairFaults_empty {g : OGraph} (h : g.nodes.size = 0) (fuel : Nat) :
    pairFaults g fuel = none := by
  simp [pairFaults, h]

/-- A record that does not match the runtime's count is a finding, never
    silence. This is the theorem that keeps a missing edge from reading as
    a correct graph. -/
theorem incomplete_is_a_finding {g : OGraph} (fuel : Nat)
    (hs : g.edgesStable = true) (h : g.recordedEdges ≠ g.censusEdges) :
    graphFaults g fuel = some (.incomplete g.recordedEdges g.censusEdges) := by
  simp [graphFaults, hs, h]

/-- A removed edge is a finding too. -/
theorem moved_is_a_finding {g : OGraph} (fuel : Nat)
    (h : g.edgesStable = false) : graphFaults g fuel = some .edgesMoved := by
  simp [graphFaults, h]

theorem ordered_iff (g : OGraph) (fuel : Nat) :
    ordered g fuel = true ↔ graphFaults g fuel = none := by
  simp [ordered, Option.isNone_iff_eq_none]

/-- Every fault the spec reports is one of the four it can name. -/
theorem faults_are_named {g : OGraph} {fuel : Nat} {f : OFinding}
    (h : graphFaults g fuel = some f) :
    (∃ w r b, f = .unordered w r b) ∨
    (∃ a b, f = .incomplete a b) ∨
    f = .edgesMoved ∨
    (∃ n, f = .footprintUnknown n) := by
  cases f with
  | unordered w r b => exact Or.inl ⟨w, r, b, rfl⟩
  | incomplete a b => exact Or.inr (Or.inl ⟨a, b, rfl⟩)
  | edgesMoved => exact Or.inr (Or.inr (Or.inl rfl))
  | footprintUnknown n => exact Or.inr (Or.inr (Or.inr ⟨n, rfl⟩))

end RKV.Order
