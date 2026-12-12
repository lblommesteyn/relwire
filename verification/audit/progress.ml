open Relwire
let () =
  let p=Rw_parse.program_of_file "verification/audit/same.rw" in
  let run bias =
    let p={p with wires=List.map (fun w -> {w with bias}) p.wires} in
    let a=make_agent ~issue:1 ~name:"tx" p (Run_as ["tx"]) ~inputs:[] in
    let b=make_agent ~issue:1 ~name:"rx" p Observe_all ~inputs:[] in
    assert (reaction_hazards p Observe_all=[]);
    let tr=simulate ~wires:p.wires ~agents:[a;b] ~ticks:128 () in
    assert(a.pc=1 && b.pc=(if bias=PullUp then 0 else 1));
    if bias=PullUp then assert(List.for_all (fun (_,l)-> List.assoc "D" l=L1) tr);
    Printf.printf "idle=%d tx_pc=%d observer_pc=%d hazards=0 after 128 ticks\n"
      (if bias=PullUp then 1 else 0) a.pc b.pc in
  run PullUp; run PullDown;
  for role=0 to 3 do
    let src="wire D push_pull pull_up field x[1] from tx field y[1] from tx "^
      String.concat " " (List.init role (fun i->Printf.sprintf "time t%d from r%d" i i))^
      " protocol { sample D x[0] if x[0] == 1 { sample D y[0] } }" in
    let q=Rw_parse.program_of_string src in
    let code=(Hw.compile q).words in
    assert(code.(0)=(role lsl 24 lor 0x380000) && code.(1)=0x710001);
    List.iter (fun bit -> List.iter (fun sent ->
      List.iter (fun assignment ->
        let a=make_agent ~issue:1 ~name:"a" q assignment ~inputs:["x",[sent]] in
        let now _=V bit in
        for tick=0 to 1 do step a ~tick ~prev:now ~now done;
        assert(a.pc=(if bit=L1 then 2 else 3))
      ) [Observe_all;Run_as ["tx"]]) [L0;L1]) [L0;L1]
  done;
  print_endline "Four compiler prefixes and 32 ordinary branch executions matched Lean fragment"
