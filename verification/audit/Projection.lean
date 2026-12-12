import Wire
namespace Check
open RelWire

-- Restricted grammar: ordinary SAMPLE of x[0] on wire 0, then
-- BRANCH_BIT x[0] == 1, skipping one instruction. No CRC or loop index.
def lower (role : Nat) := [role * 2^24 + 0x380000, 0x710001]
def next (bit : Bool) : Nat := if bit then 2 else 3

def execute (words : List Nat) (s : Agent) (sent bus : Bool) : Option (Agent × Nat) := do
  let sampleWord ← words[0]?
  let branchWord ← words[1]?
  if sampleWord % 2^24 != 0x380000 || branchWord / 128 != 0x710001 / 128 then none
  else
    let t ← sample s (sampleWord / 2^24 % 4) sent (.bit bus)
    let pc := if t.bits.headD false then 2 else 2 + branchWord % 128
    return (t, pc)

theorem lower_correct (role : Nat) (small : role < 4) (s : Agent) (sent bus : Bool) :
    execute (lower role) s sent bus =
      (sample s role sent (.bit bus)).map (fun t => (t, next bus)) := by
  have h : role = 0 ∨ role = 1 ∨ role = 2 ∨ role = 3 := by omega
  rcases h with h|h|h|h <;> subst role <;> cases bus <;> rfl

-- Existence as well as agreement, with arbitrary roles and initial states.
theorem projection (r : Nat) (hr : r < 4) (x y : Agent) (a b bus : Bool) :
    ∃ u v, execute (lower r) x a bus = some (u,next bus) ∧
           execute (lower r) y b bus = some (v,next bus) := by
  rw [lower_correct r hr, lower_correct r hr]
  simp [sample]

-- Counting issue slots since the previous anchor. Wait t ticks, but
-- execution cannot complete before the g-th instruction is issued.
def runTimers : List (Nat × Nat) → Nat
  | [] => 0
  | (g,t)::xs => (if g < t then t else g) + runTimers xs

def timerBound (xs : List (Nat × Nat)) :=
  (xs.map (fun p => max p.1 p.2)).sum

theorem timer_exact (xs : List (Nat × Nat)) : runTimers xs = timerBound xs := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨g,t⟩
    simp only [runTimers, ih, timerBound, List.map_cons, List.sum_cons]
    split <;> omega

-- Outward subtraction used by the parser. The inequality also holds for signed scales.
theorem subtraction (a b loA hiA loB hiB unit : Int)
    (ha : loA*unit ≤ a ∧ a ≤ hiA*unit)
    (hb : loB*unit ≤ b ∧ b ≤ hiB*unit) :
    (loA-hiB)*unit ≤ a-b ∧ a-b ≤ (hiA-loB)*unit := by
  simp only [Int.sub_mul]
  omega

theorem certified (xs : List (Nat × Nat)) (need : Nat) (requested : Nat)
    (unit : Nat) (rounded : requested ≤ need*unit)
    (pass : need ≤ timerBound xs) : requested ≤ runTimers xs * unit := by
  rw [timer_exact]
  exact Nat.le_trans rounded (Nat.mul_le_mul_right unit pass)

def playback (m : Mode) (bias : Option Bool) (b : Bool) : Drive :=
  if resolve m bias [encode m b] == .bit b then encode m b
  else if b then .high else .low

theorem arbitrary_bias (m : Mode) (bias : Option Bool) (b : Bool) :
    resolve m bias [playback m bias b] = .bit b := by
  cases m <;> cases bias with
  | none => cases b <;> decide
  | some x => cases x <;> cases b <;> decide

#print axioms lower_correct
#print axioms projection
#print axioms timer_exact
#print axioms subtraction
#print axioms certified
#print axioms arbitrary_bias
end Check
