open Relwire
let rec lists n =
  if n = 0 then [[]] else
    List.concat_map (fun d -> List.map (List.cons d) (lists (n-1))) [Strong0; Strong1; HighZ]
let () =
  List.iter (fun resolution -> List.iter (fun bias ->
    for n = 0 to 4 do
      List.iter (fun ds -> print_endline (match resolve {name="w"; resolution; bias} ds with
        | V L0 -> "0" | V L1 -> "1" | Float -> "F" | Contention -> "X")) (lists n)
    done) [PullDown;PullUp;Floating]) [PushPull;DominantLow;DominantHigh]
