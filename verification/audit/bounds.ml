open Relwire
let role = Run_as ["tx"]
let gap issue p =
  let a=make_agent ~issue ~name:"tx" p role ~inputs:[] in
  ignore (simulate ~wires:p.wires ~agents:[a] ~ticks:8 ());
  match a.trail with [(_,b);(_,a)] -> b-a | _ -> failwith "missing timer"
let line issue p = List.hd (certify ~issue p role)
let () =
  let p=Rw_parse.program_of_file "verification/audit/issue.rw" in
  let q=Rw_parse.program_of_file "verification/audit/round.rw" in
  let cert issue p = try string_of_bool (line issue p).pass with Invalid_argument _ -> "rejected" in
  Printf.printf "issue=2 gap=%d ticks required=1 pass=%s\n" (gap 2 p) (cert 2 p);
  Printf.printf "issue=1 gap=%dns required=39ns pass=%s\n%!" (20*gap 1 q) (cert 1 q);
  let n=ref 0 and bad=ref 0 in
  for a=1 to 80 do for b=0 to a do
    let src=Printf.sprintf "wire D push_pull pull_up field x[1] from tx const y = %dns protocol { after a 0 after b 1 } constraint \"gap\": a -> b >= %dns - y" b a in
    let p=Rw_parse.program_of_string src in
    if (line 1 p).pass && gap 1 p * 20 < a-b then incr bad;
    incr n
  done done;
  Printf.printf "bounded subtraction pairs=%d false passes=%d\n%!" !n !bad;
  assert (!bad=0 && cert 2 p="rejected" && not (line 1 q).pass && (line 1 p).pass)

let () =
  let timer text =
    let p=Rw_parse.program_of_string ("wire W push_pull pull_up protocol { after a "^text^" }") in
    match p.body with [After {ticks;_}] -> ticks | _ -> assert false in
  assert (timer "60ns / 2" = 2 && timer "3 / 2" = 1);
  let p=Rw_parse.program_of_string "wire W push_pull pull_up time t from tx protocol { edge W -> 0 @t in [0,40ns - 1ns] }" in
  match p.body with [Edge {max_after;_}] -> assert (max_after=1) | _ -> assert false
