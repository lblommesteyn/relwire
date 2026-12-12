import Wire
open RelWire
def drives : Nat → List (List Drive)
  | 0 => [[]]
  | n+1 => [Drive.low, .high, .z].flatMap (fun d => (drives n).map (d :: ·))
def main : IO Unit := do
  for m in [Mode.push, .low, .high] do
    for idle in [some false, some true, none] do
      for n in List.range 5 do
        for ds in drives n do
          IO.println <| match resolve m idle ds with
            | .bit false => "0" | .bit true => "1" | .floating => "F" | .contention => "X"
