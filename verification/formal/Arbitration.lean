import Wire
open RelWire

namespace Arbitration
-- One ordinary message role, two contenders. There is one synchronized
-- put/resolve/sample round per transmitted bit, idle high and dominant low.
def pad (enabled b : Bool) : Drive :=
  if enabled then encode .low b else .z

def transmit : List Bool → List Bool → Bool → Bool → List Bool
  | a::as, b::bs, left, right =>
    match resolve .low (some true) [pad left a, pad right b] with
    | .bit v => v :: transmit as bs (left && (a == v)) (right && (b == v))
    | _ => []
  | _, _, _, _ => []

-- Compare complete bit strings in wire order (false precedes true).
def earlier : List Bool → List Bool → List Bool
  | a::as, b::bs => if a == b then a :: earlier as bs else if a then b::bs else a::as
  | _, _ => []

theorem solo_left (xs ys : List Bool) (h : xs.length = ys.length) :
    transmit xs ys true false = xs := by
  induction xs generalizing ys with
  | nil => rfl
  | cons a as ih =>
    cases ys with
    | nil => simp at h
    | cons b bs =>
      simp only [List.length_cons, Nat.succ.injEq] at h
      cases a <;> cases b <;> simp [transmit, resolve, pad, encode, ih bs h]

theorem solo_right (xs ys : List Bool) (h : xs.length = ys.length) :
    transmit xs ys false true = ys := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp_all [transmit]
  | cons a as ih =>
    cases ys with
    | nil => simp at h
    | cons b bs =>
      simp only [List.length_cons, Nat.succ.injEq] at h
      cases a <;> cases b <;> simp [transmit, resolve, pad, encode, ih bs h]

theorem winning_message (xs ys : List Bool) (h : xs.length = ys.length) :
    transmit xs ys true true = earlier xs ys := by
  induction xs generalizing ys with
  | nil => rfl
  | cons a as ih =>
    cases ys with
    | nil => simp at h
    | cons b bs =>
      simp only [List.length_cons, Nat.succ.injEq] at h
      cases a <;> cases b <;>
        simp [transmit, resolve, pad, encode, earlier, ih bs h, solo_left as bs h, solo_right as bs h]

end Arbitration
