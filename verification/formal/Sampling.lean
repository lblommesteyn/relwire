import Wire
open RelWire
def main : IO Unit := do
  for m in [Mode.push,.low,.high] do
    for owns in [false,true] do
      for lost in [false,true] do
        for sent in [false,true] do
          for v in [Bus.bit false,.bit true,.floating,.contention] do
            let s : Agent := ⟨if owns then [0] else [], if lost then [0] else [], []⟩
            match sample s 0 sent v with
            | none => IO.println "fault"
            | some t =>
              let b := t.bits.headD false
              let d := match drive t 0 m b with
                | .low => "0" | .high => "1" | .z => "z"
              IO.println s!"{if b then 1 else 0} {if t.lost.contains 0 then 1 else 0} {d}"
