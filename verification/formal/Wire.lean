import Std

namespace RelWire
inductive Drive where | low | high | z deriving DecidableEq, Repr
inductive Bus where | bit (b : Bool) | floating | contention deriving DecidableEq, Repr
inductive Mode where | push | low | high deriving DecidableEq, Repr

def resolve (m : Mode) (idle : Option Bool) (ds : List Drive) : Bus :=
  match ds.contains .low, ds.contains .high with
  | false, false => idle.elim .floating Bus.bit
  | true, false => .bit false
  | false, true => .bit true
  | true, true => match m with
    | .push => .contention
    | .low => .bit false
    | .high => .bit true

structure Agent where
  roles : List Nat
  lost : List Nat
  bits : List Bool -- newest first, one ordinary data field in sample order

def supplies (s : Agent) (r : Nat) := s.roles.contains r && !s.lost.contains r

def drive (s : Agent) (r : Nat) (m : Mode) (b : Bool) : Drive :=
  if supplies s r then
    match m, b with
    | .low, true | .high, false => .z
    | _, true => .high
    | _, false => .low
  else .z

-- An ordinary data sample. Faults are excluded from the successful relation.
def sample (s : Agent) (r : Nat) (sent : Bool) : Bus → Option Agent
  | .bit b => some { s with bits := b :: s.bits,
                            lost := if supplies s r && sent != b then r :: s.lost else s.lost }
  | _ => none

theorem sample_value {s t : Agent} {r : Nat} {sent : Bool} {v : Bus}
    (h : sample s r sent v = some t) : v = .bit (t.bits.headD false) := by
  cases v <;> simp [sample] at h
  subst t
  rfl

theorem sample_agreement {a b x y : Agent} {r q : Nat} {i j : Bool} {v : Bus}
    (ha : sample a r i v = some x) (hb : sample b q j v = some y) :
    x.bits.headD false = y.bits.headD false :=
  Bus.bit.inj ((sample_value ha).symm.trans (sample_value hb))

theorem branch_agreement {a b x y : Agent} {r q : Nat} {i j test : Bool} {v : Bus}
    (ha : sample a r i v = some x) (hb : sample b q j v = some y) :
    (x.bits.headD false == test) = (y.bits.headD false == test) := by
  rw [sample_agreement ha hb]

theorem demotion_releases (s : Agent) (r : Nat) (b : Bool) (m : Mode)
    (h : supplies s r = true) :
    ((sample s r (!b) (.bit b)).map (fun next => drive next r m b)) = some .z := by
  cases b <;> simp [sample, h] <;> simp [drive, supplies]

def observe (s : Agent) (xs : List Bus) : Option Agent :=
  xs.foldlM (fun a v => sample a 0 false v) s

theorem reconstruct (s : Agent) (bs : List Bool) :
    (observe s (bs.map Bus.bit)).map Agent.bits = some (bs.reverse ++ s.bits) := by
  induction bs generalizing s with
  | nil => simp [observe]
  | cons b bs ih =>
    let next : Agent := { s with bits := b :: s.bits, lost := if supplies s 0 && false != b then 0 :: s.lost else s.lost }
    change (observe next (bs.map Bus.bit)).map Agent.bits = _
    rw [ih]
    simp [next]

end RelWire

namespace RelWire
-- Sampling can be asynchronous. Coincident readings require stability over
-- the actual aperture, including synchronizer and clock offsets.
def sampleAt (trace : Nat → Bus) (tick delay : Nat) := trace (tick - delay)

theorem synchronized {trace : Nat → Bus} {lo hi ta tb da db : Nat} {v : Bus}
    (stable : ∀ t, lo ≤ t → t ≤ hi → trace t = v)
    (a : lo ≤ ta-da ∧ ta-da ≤ hi) (b : lo ≤ tb-db ∧ tb-db ≤ hi) :
    sampleAt trace ta da = sampleAt trace tb db :=
  (stable _ a.1 a.2).trans (stable _ b.1 b.2).symm

inductive EdgeResult where | wait | complete | early | late deriving DecidableEq

def awaitEdge (elapsed first last : Nat) (target : Bool) (prev now : Bus) : EdgeResult :=
  if elapsed > last then .late
  else if now == .bit target && prev != now then
    if elapsed < first then .early else .complete
  else .wait

theorem stretch_wait (t first last : Nat) (h : t ≤ last) :
    awaitEdge t first last true (.bit false) (.bit false) = .wait := by
  simp [awaitEdge, Nat.not_lt.mpr h]

inductive Symbol where | matched | lost | collision | bad deriving DecidableEq
def checkToggle (sent : Bool) (prev : Bus) : Bus → Symbol
  | .bit b => if prev == .bit b then .collision else if b == sent then .matched else .lost
  | _ => .bad

theorem suppressed_edge (sent b : Bool) :
    checkToggle sent (.bit b) (.bit b) = .collision := by simp [checkToggle]

-- Replay of concatenated sampled histories composes, including failures.
theorem replay_append (s : Agent) (xs ys : List Bus) :
    observe s (xs ++ ys) = (observe s xs).bind (fun t => observe t ys) := by
  induction xs generalizing s with
  | nil => rfl
  | cons x xs ih =>
    cases x <;> simp [observe, sample, List.foldlM] at * <;> apply ih

def round (m : Mode) (idle : Option Bool) (r : Nat) (cells : List (Agent × Bool)) :=
  let v := resolve m idle (cells.map fun (s,b) => drive s r m b)
  cells.map fun (s,b) => sample s r b v

end RelWire

namespace RelWire
def encode : Mode → Bool → Drive
  | .low,true | .high,false => .z
  | _,true => .high
  | _,false => .low

def conventionalBias : Mode → Option Bool → Prop
  | .low, idle => idle = some true
  | .high, idle => idle = some false
  | .push, _ => True

theorem replay_electrical (m : Mode) (idle : Option Bool) (b : Bool)
    (h : conventionalBias m idle) : resolve m idle [encode m b] = .bit b := by
  cases m <;> cases b <;> simp_all [conventionalBias, resolve, encode]

example : resolve .low (some false) [Drive.high] = .bit true ∧
    resolve .low (some false) [encode .low true] = .bit false := by decide

theorem round_success (m : Mode) (idle : Option Bool) (r : Nat)
    (cells : List (Agent × Bool)) {a b : Agent}
    (ha : some a ∈ round m idle r cells) (hb : some b ∈ round m idle r cells) :
    a.bits.headD false = b.bits.headD false := by
  obtain ⟨⟨s,i⟩,_,hx⟩ := List.mem_map.mp ha
  obtain ⟨⟨t,j⟩,_,hy⟩ := List.mem_map.mp hb
  exact sample_agreement hx hy

inductive Event where
  | data (role : Nat) (intended : Bool) (v : Bus)
  | tick
def transition (s : Agent) : Event → Option Agent
  | .data r b v => sample s r b v
  | .tick => some s

theorem preserves_loss {q : Nat} {s t : Agent} {e : Event}
    (lost : q ∈ s.lost) (h : transition s e = some t) : q ∈ t.lost := by
  cases e with
  | tick => cases h; exact lost
  | data r b v =>
    cases v <;> simp [transition, sample] at h
    subst t
    split <;> simp_all

theorem persistent_surrender {q : Nat} {s t : Agent} (events : List Event)
    (lost : q ∈ s.lost) (h : events.foldlM transition s = some t)
    (m : Mode) (bit : Bool) : drive t q m bit = .z := by
  induction events generalizing s with
  | nil =>
    change some s = some t at h
    cases h
    simp [drive, supplies, lost]
  | cons e es ih =>
    cases hx : transition s e with
    | none => simp [List.foldlM,hx] at h
    | some u =>
      apply ih (preserves_loss lost hx)
      simpa [List.foldlM,hx] using h
end RelWire

namespace RelWire
-- Observer memory indexed by (field, bit). A sample overwrites only its
-- addressed cell. A later sample of the same address replaces the old value.
abbrev Addr := Nat × Nat
abbrev Memory := Addr → Option Bool
def storeBit (mem : Memory) (a : Addr) (b : Bool) : Memory :=
  fun k => if k = a then some b else mem k
def receive (mem : Memory) (xs : List (Addr × Bool)) : Memory :=
  xs.foldl (fun m pair => storeBit m pair.1 pair.2) mem

theorem untouched (m : Memory) (xs : List (Addr × Bool)) (a : Addr)
    (fresh : ∀ x ∈ xs, x.1 ≠ a) : receive m xs a = m a := by
  induction xs generalizing m with
  | nil => rfl
  | cons p ps ih =>
    change receive (storeBit m p.1 p.2) ps a = _
    rw [ih _ (fun x hx => fresh x (List.mem_cons_of_mem _ hx))]
    simp [storeBit, Ne.symm (fresh p (by simp))]

theorem last_transmitted (m : Memory) (pre post : List (Addr × Bool)) (a : Addr)
    (b : Bool) (lastWrite : ∀ x ∈ post, x.1 ≠ a) :
    receive m (pre ++ (a,b)::post) a = some b := by
  simp only [receive, List.foldl_append, List.foldl_cons]
  change receive (storeBit (receive m pre) a b) post a = some b
  rw [untouched _ _ _ lastWrite]
  simp [storeBit]

def runBranch (n : Nat) (hist : List Bool) : Bool :=
  let xs := hist.take n
  match xs with
  | [] => false
  | b :: rest => rest.length + 1 == n && rest.all (· == b)

theorem branch_on_shared_suffix {h k : List Bool} {n : Nat}
    (agreed : h.take n = k.take n) : runBranch n h = runBranch n k := by
  simp only [runBranch, agreed]
end RelWire

namespace RelWire
theorem replay_valid_trace (m : Mode) (idle : Option Bool) (bias : conventionalBias m idle)
    (xs : List Bool) (s : Agent) :
    observe s (xs.map (fun b => resolve m idle [encode m b])) =
    observe s (xs.map Bus.bit) := by
  simp only [replay_electrical m idle _ bias]
end RelWire
