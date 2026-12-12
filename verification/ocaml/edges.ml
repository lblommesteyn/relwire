open Relwire

let values = [V L0; V L1; Float; Contention]
let wire = {name="D"; resolution=DominantLow; bias=PullUp}
let test_edge target elapsed prev now =
  let p={wires=[wire];decls=[Time{name="t";owner="tx"}];constraints=[];
         body=[Edge{wire="D";level=target;time="t";min_after=2;max_after=4}]} in
  let a=make_agent ~name:"peer" ~issue:1 p (Run_as ["tx"]) ~inputs:[] in
  a.phase <- Awaiting; (* after a supplied release was held *)
  step a ~tick:elapsed ~prev:(fun _->prev) ~now:(fun _->now);
  match a.events with
  | {outcome=Early_edge;_}::_ -> "early"
  | {outcome=Deadline_missed;_}::_ -> "late"
  | [] when a.pc=1 -> "complete"
  | [] when a.pc=0 -> "wait"
  | _ -> failwith "unexpected awaiting event"

let test_toggle sent prev now =
  let p={wires=[wire];decls=[Field{name="x";width=1;owner="tx"};Time{name="t";owner="tx"}];
         constraints=[];body=[Toggle{wire="D";field="x";idx=Const 0;time="t";nominal=2;min_after=1;max_after=4}]} in
  let a=make_agent ~name:"tx" ~issue:1 p (Run_as ["tx"]) ~inputs:["x",[sent]] in
  a.phase <- Driven 2;
  step a ~tick:3 ~prev:(fun _->prev) ~now:(fun _->now);
  match a.events with
  | [{outcome=Collision;_}] -> assert(a.demoted=["tx"]); "collision"
  | [{outcome=Arbitration_lost;_}] -> assert(a.demoted=["tx"]); "lost"
  | [{outcome=Match;_}] -> "matched"
  | [{outcome=Bad_wire;_}] -> "bad"
  | _ -> failwith "unexpected toggle event"

let () =
  List.iter (fun target -> for elapsed=0 to 5 do
    List.iter(fun prev ->List.iter(fun now->print_endline(test_edge target elapsed prev now))values)values
  done) [L0;L1];
  List.iter (fun sent ->List.iter(fun prev ->List.iter(fun now->
    print_endline(test_toggle sent prev now))values)values) [L0;L1]
