import Wire
open RelWire
def values : List Bus := [.bit false,.bit true,.floating,.contention]
def main : IO Unit := do
  for target in [false,true] do
    for elapsed in List.range 6 do
      for prev in values do
        for now in values do
          IO.println <| match awaitEdge elapsed 2 4 target prev now with
            | .early => "early" | .late => "late" | .complete => "complete" | .wait => "wait"
  for sent in [false,true] do
    for prev in values do
      for now in values do
        IO.println <| match checkToggle sent prev now with
          | .collision => "collision" | .lost => "lost" | .matched => "matched" | .bad => "bad"
