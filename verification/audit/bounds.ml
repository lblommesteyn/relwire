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

let () =
  let accepts text =
    try ignore(Hw.compile (Rw_parse.program_of_string text)); true
    with Failure _ -> false in
  let check b s = if accepts s <> b then failwith s in
  check false "protocol { after delay 0 - 1 }";
  check true "protocol { after delay 0 }";
  let block text="protocol { "^text^" }" in
  let repeat n body=Printf.sprintf "repeat i %d { %s }" n body in
  for i=0 to 132 do
    check (i<=127) (block (String.concat " " (List.init i (fun _ -> "after x 1"))));
    check (i<=126) (block (repeat 1 (repeat i "after x 1")));
    check (i>=1 && i<=64) (Printf.sprintf "field x[%d] from tx protocol { }" i)
  done;
  for i=250 to 260 do check (i<=255) (block (repeat i "after x 1")) done;
  for i=0 to 10 do
    check (i<=8) (block (String.concat " " (List.init i (Printf.sprintf "after x %d"))))
  done;
  check false (block (repeat 1 (repeat 1000000000 "after t 1")));
  check true (block (repeat 1 (repeat 1000000000 "")));
  print_endline "425 roleless, word, memory, repeat and constant limit checks passed"
