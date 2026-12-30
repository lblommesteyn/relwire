/- Which conversations can one shared program describe? See docs/limits.md.
   Values only: no timing, no memory limits, one bit at a time, no lost bits.
   Check with: lean verification/limits/Limits.lean -/
namespace Limits
variable {R X : Type}

/-- One program for every role: stop, or let `who` put a bit on the wire,
    then continue in a way that may depend on the bit everyone saw. -/
inductive Prog (R : Type) where
  | stop
  | say (who : R) (next : Bool → Prog R)

/-- Whose turn it is after the bits `h` have been on the wire. -/
def Prog.turn : Prog R → List Bool → Option R
  | .stop, _ => none
  | .say who _, [] => some who
  | .say _ next, b :: h => (next b).turn h

/-- A conversation: whose turn it is after every possible history. It ends
    within `n` bits, and once over it stays over. -/
structure Bounded (s : List Bool → Option R) (n : Nat) : Prop where
  ends : ∀ h, n ≤ h.length → s h = none
  stays : ∀ h b, s h = none → s (h ++ [b]) = none

def build (s : List Bool → Option R) : Nat → List Bool → Prog R
  | 0, _ => .stop
  | n + 1, h => match s h with
    | none => .stop
    | some who => .say who (fun b => build s n (h ++ [b]))

theorem over (s : List Bool → Option R) {n : Nat} (hs : Bounded s n) (h g : List Bool)
    (e : s h = none) : s (h ++ g) = none := by
  induction g generalizing h with
  | nil => simpa using e
  | cons b g ih => simpa using ih (h ++ [b]) (hs.stays h b e)

theorem build_turn (s : List Bool → Option R) {n : Nat} (hs : Bounded s n) :
    ∀ (k : Nat) (h g : List Bool), n ≤ h.length + k → (build s k h).turn g = s (h ++ g) := by
  intro k
  induction k with
  | zero =>
    intro h g hk
    simp [build, Prog.turn, over s hs h g (hs.ends h (by simpa using hk))]
  | succ k ih =>
    intro h g hk
    cases e : s h with
    | none => simp [build, e, Prog.turn, over s hs h g e]
    | some who =>
      cases g with
      | nil => simp [build, e, Prog.turn]
      | cons b g =>
        have := ih (h ++ [b]) g (by simp; omega)
        simpa [build, e, Prog.turn] using this

/-- Enough: if the wire's past settles whose turn it is, some program does it. -/
theorem every_public_conversation (s : List Bool → Option R) (n : Nat) (hs : Bounded s n) :
    ∃ p : Prog R, ∀ h, p.turn h = s h :=
  ⟨build s n [], fun h => by simpa using build_turn s hs n [] h (by simp)⟩

/-- Needed: if whose turn it is depends on something private (`x` against `y`)
    that the wire has not shown yet, no program does it. -/
theorem no_private_turn (act : X → List Bool → Option R) (x y : X) (h : List Bool)
    (differ : act x h ≠ act y h) : ¬ ∃ p : Prog R, ∀ z g, p.turn g = act z g := by
  rintro ⟨p, hp⟩
  exact differ ((hp x h).symm.trans (hp y h))

#print axioms every_public_conversation
#print axioms no_private_turn
end Limits
