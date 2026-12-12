open Relwire
let () =
 List.iter (fun resolution -> List.iter (fun owns ->
 List.iter (fun already_lost -> List.iter (fun sent -> List.iter (fun bus ->
 let wire={name="D";resolution;bias=PullUp} in
 let p={wires=[wire];decls=[Field{name="x";width=1;owner="r"}];
   body=[Sample{wire="D";field="x";idx=Const 0};Put{wire="D";field="x";idx=Const 0}];constraints=[]} in
 let asg=if owns then Run_as ["r"] else Observe_all in
 let s=make_agent ~issue:1 ~name:"s" p asg ~inputs:["x",[sent]] in
 if already_lost then s.demoted<-["r"];
 let now _=bus in
 step s ~tick:0 ~now ~prev:now;
 step s ~tick:1 ~now ~prev:now;
 if List.exists (fun e->e.outcome=Bad_wire) s.events then print_endline "fault"
 else Printf.printf "%s %d %s\n" (field_value s "x") (if List.mem "r" s.demoted then 1 else 0)
   (match Hashtbl.find s.drives "D" with Strong0->"0"|Strong1->"1"|HighZ->"z")
 ) [V L0;V L1;Float;Contention]) [L0;L1]) [false;true]) [false;true])
 [PushPull;DominantLow;DominantHigh]
