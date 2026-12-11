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
