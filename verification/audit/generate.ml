open Relwire
let () =
  let rng=Random.State.make [|4711|] in
  let bits s=List.init (String.length s) (fun i -> if s.[i]='1' then L1 else L0) in
  let run n x y wait high =
    let fmt x=String.init n (fun i -> if x land (1 lsl (n-i-1))=0 then '0' else '1') in
    let a,b=fmt x,fmt y in
    let mode=if high then "dominant_high pull_down" else "dominant_low pull_up" in
    let src=Printf.sprintf "wire D %s field x[%d] from tx protocol { repeat i %d { put D x[i] after t %d sample D x[i] } if x[0] == 1 { after mark 3 } }" mode n n wait in
    let p=Rw_parse.program_of_string src in
    let sender v=make_agent ~name:"tx" ~issue:1 p (Run_as ["tx"]) ~inputs:["x",bits v] in
    let obs=make_agent ~name:"rx" ~issue:1 p Observe_all ~inputs:[] in
    let aa=sender a and bb=sender b in
    let agents=[aa;bb;obs] in
    ignore(simulate ~agents ~wires:p.wires ~ticks:160 ());
    let win=if high then max a b else min a b in
    List.iter (fun s -> assert(s.pc=Array.length s.machine && field_value s "x"=win)) agents;
    assert ((aa.demoted<>[])=(win<>a) && (bb.demoted<>[])=(win<>b));
    let c=Hw.compile p in
    let nums xs=String.concat "," (List.map string_of_int (Array.to_list xs)) in
    Printf.printf "%s %s %d %d %s %s %s\n" a b wait (if high then 2 else 1) win (nums c.words) (nums c.consts)
  in
  List.iter (fun high ->
    for i=0 to 3 do for j=0 to 3 do run 2 i j 1 high done done;
    for _=1 to 8 do run 8 (Random.State.int rng 256) (Random.State.int rng 256) (Random.State.int rng 7) high done
  ) [false;true]
