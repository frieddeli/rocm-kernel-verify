import RKV.Spec.Order
/-!
# P0-16: operations ordered by streams and events

P0-14 decides whether a graph's nodes are ordered by its edges. A graph is
not the only way work is ordered. Two kernels on the same stream run one
after the other, an event recorded in one stream and waited on in another
orders them across streams, and the null stream synchronises with every
blocking stream.

This module builds the same dependency graph P0-14 already decides, from a
stream trace instead of a graph's edges. The claim and the decision
procedure are `RKV.Order`'s; what is new here is the construction, and the
theorems below are about the construction.

The null stream is the part worth stating. By default it waits for every
blocking stream and every blocking stream waits for it, which *adds*
ordering. A model that ignored that would report two operations as
unordered when the runtime does order them -- a false alarm, not a wrong
pass, but still wrong. `null_waits_for_blocking` is the theorem that says
this model does not ignore it.

A stream made with `hipStreamNonBlocking` is excluded from that, which is
what `blocking` records. Nothing here guesses it: a stream whose creation
the capture did not see is treated as blocking, because assuming it
non-blocking would drop ordering the runtime may have.
-/

namespace RKV.Stream

open RKV.Order

/-- One operation as the capture saw it, in issue order. -/
structure SOp where
  /-- The stream it was issued on. 0 is the null stream. -/
  stream   : Nat
  reads    : Array Span
  writes   : Array Span
  /-- False when the capture could not say what it touches. -/
  known    : Bool
  /-- False only for a stream the capture saw made non-blocking. -/
  blocking : Bool
  /-- Event ids recorded at this point. -/
  records  : Array Nat
  /-- Event ids this operation waits on before it starts. -/
  waits    : Array Nat
  deriving Repr, Inhabited

/-- The operation at an index, when there is one. -/
def opAt (t : Array SOp) (j : Nat) : Option SOp := t[j]?

/-- True when index `j` holds an operation on a blocking stream. -/
def blockingAt (t : Array SOp) (j : Nat) : Bool :=
  match opAt t j with
  | some o => o.blocking
  | none   => false

/-- True when index `j` holds an operation on stream `s`. -/
def onStream (t : Array SOp) (s j : Nat) : Bool :=
  match opAt t j with
  | some o => o.stream == s
  | none   => false

/-- True when index `j` records event `e`. -/
def recordsAt (t : Array SOp) (e j : Nat) : Bool :=
  match opAt t j with
  | some o => o.records.contains e
  | none   => false

/-! ## Building the dependencies

Each list below holds indices strictly below the one asked about, so the
graph it builds runs forward only. `deps_are_earlier` states that.
-/

/-- Every index below `i` on a blocking stream. -/
def blockingBefore (t : Array SOp) : Nat → List Nat
  | 0     => []
  | i + 1 => if blockingAt t i then i :: blockingBefore t i
             else blockingBefore t i

/-- The nearest index below `i` on stream `s`. -/
def prevOnStream (t : Array SOp) (s : Nat) : Nat → List Nat
  | 0     => []
  | i + 1 => if onStream t s i then [i] else prevOnStream t s i

/-- The nearest index below `i` that records event `e`. -/
def lastRecord (t : Array SOp) (e : Nat) : Nat → List Nat
  | 0     => []
  | i + 1 => if recordsAt t e i then [i] else lastRecord t e i

/-- What operation `i` must follow.

    Three sources, and no other: the stream it is on, the events it waits
    on, and the null stream's implicit synchronisation. -/
def depsOf (t : Array SOp) (i : Nat) : List Nat :=
  match opAt t i with
  | none   => []
  | some o =>
    let chain := prevOnStream t o.stream i
    let evs   := (o.waits.toList).flatMap (fun e => lastRecord t e i)
    let nulls := if o.stream == 0 then blockingBefore t i else []
    chain ++ evs ++ nulls

/-- One node of the graph P0-14 decides. -/
def nodeOf (t : Array SOp) (i : Nat) : ONode :=
  match opAt t i with
  | none   => { reads := #[], writes := #[], deps := #[], known := false }
  | some o => { reads := o.reads, writes := o.writes,
                deps := (depsOf t i).toArray, known := o.known }

/-- The trace as a graph.

    A stream trace has no edge removal and no separate census to disagree
    with, so both counts are the same number by construction. P0-14's
    `incomplete` and `edgesMoved` findings therefore cannot fire here, and
    `stream_graph_is_complete` says so. -/
def toGraph (t : Array SOp) : OGraph :=
  let ns := (List.range t.size).map (nodeOf t)
  let e  := ns.foldl (fun acc n => acc + n.deps.size) 0
  { nodes := ns.toArray, recordedEdges := e, censusEdges := e,
    edgesStable := true }

/-- The verdict, in P0-14's terms. -/
def streamFaults (t : Array SOp) (fuel : Nat) : Option OFinding :=
  graphFaults (toGraph t) fuel

def streamsOrdered (t : Array SOp) (fuel : Nat) : Bool :=
  (streamFaults t fuel).isNone

/-! ## Theorems -/

theorem blockingBefore_zero (t : Array SOp) :
    blockingBefore t 0 = [] := rfl

theorem prevOnStream_zero (t : Array SOp) (s : Nat) :
    prevOnStream t s 0 = [] := rfl

theorem lastRecord_zero (t : Array SOp) (e : Nat) :
    lastRecord t e 0 = [] := rfl

/-- Nothing outside the trace depends on anything. -/
theorem depsOf_of_outside {t : Array SOp} {i : Nat} (h : t.size ≤ i) :
    depsOf t i = [] := by
  unfold depsOf opAt
  rw [Array.getElem?_eq_none h]

/-- Every index a list of candidates holds is below the index asked
    about. The graph therefore runs forward only, and cannot close a
    cycle. -/
theorem mem_blockingBefore_lt {t : Array SOp} {i j : Nat}
    (h : j ∈ blockingBefore t i) : j < i := by
  induction i with
  | zero => simp [blockingBefore] at h
  | succ n ih =>
    unfold blockingBefore at h
    split at h
    · cases h with
      | head => omega
      | tail _ hm => have := ih hm; omega
    · have := ih h; omega

theorem mem_prevOnStream_lt {t : Array SOp} {s i j : Nat}
    (h : j ∈ prevOnStream t s i) : j < i := by
  induction i with
  | zero => simp [prevOnStream] at h
  | succ n ih =>
    unfold prevOnStream at h
    split at h
    · simp at h; omega
    · have := ih h; omega

theorem mem_lastRecord_lt {t : Array SOp} {e i j : Nat}
    (h : j ∈ lastRecord t e i) : j < i := by
  induction i with
  | zero => simp [lastRecord] at h
  | succ n ih =>
    unfold lastRecord at h
    split at h
    · simp at h; omega
    · have := ih h; omega

/-- No operation waits for itself or for anything issued after it. -/
theorem deps_are_earlier {t : Array SOp} {i j : Nat}
    (h : j ∈ depsOf t i) : j < i := by
  unfold depsOf at h
  split at h
  · simp at h
  · rename_i o _
    simp only [List.mem_append] at h
    rcases h with (hc | he) | hn
    · exact mem_prevOnStream_lt hc
    · simp only [List.mem_flatMap] at he
      obtain ⟨_, _, hm⟩ := he
      exact mem_lastRecord_lt hm
    · split at hn
      · exact mem_blockingBefore_lt hn
      · simp at hn

/-- The nearest earlier operation on the same stream is a dependency.

    Stream order is not an assumption about hardware; it is what a stream
    is. -/
theorem prev_on_stream_is_a_dep {t : Array SOp} {i j : Nat} {o : SOp}
    (ho : opAt t i = some o) (h : j ∈ prevOnStream t o.stream i) :
    j ∈ depsOf t i := by
  unfold depsOf
  rw [ho]
  simp only [List.mem_append]
  exact Or.inl (Or.inl h)

/-- An operation on the null stream waits for every earlier operation on a
    blocking stream.

    This is the direction a model is tempted to drop. Dropping it reports
    two operations as unordered when the runtime does order them. -/
theorem null_waits_for_blocking {t : Array SOp} {i j : Nat} {o : SOp}
    (ho : opAt t i = some o) (hnull : o.stream = 0)
    (h : j ∈ blockingBefore t i) : j ∈ depsOf t i := by
  unfold depsOf
  rw [ho]
  simp only [List.mem_append, hnull]
  exact Or.inr (by simp [h])

/-- An operation that waits on an event follows the operation that
    recorded it. -/
theorem wait_follows_record {t : Array SOp} {i j e : Nat} {o : SOp}
    (ho : opAt t i = some o) (he : e ∈ o.waits.toList)
    (h : j ∈ lastRecord t e i) : j ∈ depsOf t i := by
  unfold depsOf
  rw [ho]
  simp only [List.mem_append]
  refine Or.inl (Or.inr ?_)
  simp only [List.mem_flatMap]
  exact ⟨e, he, h⟩

/-- A blocking stream is the safe reading of a stream the capture did not
    see created, because it keeps ordering rather than dropping it. -/
theorem blocking_keeps_the_edge {t : Array SOp} {i j : Nat} {o : SOp}
    (ho : opAt t i = some o) (hnull : o.stream = 0)
    (hj : j < i) (hb : blockingAt t j = true) : j ∈ depsOf t i := by
  refine null_waits_for_blocking ho hnull ?_
  clear ho hnull
  induction i with
  | zero => omega
  | succ n ih =>
    unfold blockingBefore
    rcases Nat.lt_succ_iff_lt_or_eq.mp hj with h | h
    · split
      · exact List.mem_cons_of_mem _ (ih h)
      · exact ih h
    · subst h; simp [hb]

/-- P0-14's two bookkeeping findings cannot fire on a stream trace: the
    counts are one number by construction, and nothing removes an edge.
    So a finding here is always about a pair of operations. -/
theorem stream_graph_is_complete (t : Array SOp) :
    (toGraph t).edgesStable = true ∧
    (toGraph t).recordedEdges = (toGraph t).censusEdges := ⟨rfl, rfl⟩

theorem toGraph_size (t : Array SOp) :
    (toGraph t).nodes.size = t.size := by
  simp [toGraph]

/-- An empty trace is ordered, by P0-14's own lemma rather than by
    evaluating anything. -/
theorem empty_is_ordered (fuel : Nat) :
    streamsOrdered #[] fuel = true := by
  simp [streamsOrdered, streamFaults, graphFaults, toGraph, pairFaults]

theorem ordered_iff (t : Array SOp) (fuel : Nat) :
    streamsOrdered t fuel = true ↔ streamFaults t fuel = none := by
  unfold streamsOrdered
  exact Option.isNone_iff_eq_none

/-- Every finding carries the text that names it, so a report never says
    only that something is wrong. -/
theorem stream_faults_are_named {t : Array SOp} {fuel : Nat}
    {f : OFinding} (h : streamFaults t fuel = some f) :
    orderBriefOf (streamFaults t fuel) = f.brief := by
  rw [h]; rfl

end RKV.Stream
