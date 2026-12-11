import Arbitration
def address (i : Nat) := (List.range 8).map fun k => (2*i).testBit (7-k)
def main : IO Unit := do
  for i in List.range 16 do
    for j in List.range 16 do
      let bits := Arbitration.transmit (address i) (address j) true true
      IO.println <| String.mk <| bits.map fun b => if b then '1' else '0'
