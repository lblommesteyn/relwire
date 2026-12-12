open Relwire
let () =
  let p=Rw_parse.program_of_file "examples/spi.rw" in
  let tx role field byte=make_agent ~name:role ~issue:1 p (Run_as [role])
    ~inputs:[field,List.init 8 (fun i -> if byte land (128 lsr i)=0 then L0 else L1)] in
  let target ()=tx "target" "miso" 0x96 in
  let tr=simulate ~wires:p.wires ~agents:[tx "controller" "mosi" 0x53;target ()] ~ticks:500 () in
  let bus=Array.of_list (List.map snd tr) in
  let high t w=List.assoc_opt w bus.(t)=Some L1 in
  let rises=List.filter (fun t -> t>0 && high t "SCLK" && not(high (t-1) "SCLK"))
      (List.init 500 Fun.id) in
  assert(List.length rises=8);
  (* Cut the frame before each generated sampling edge, then stop the clock. *)
  List.iter (fun cut ->
    let stimulus ~tick =
      if tick>=cut then ["CS",Strong1;"SCLK",Strong0]
      else List.filter_map (fun (w,b) -> if w="MISO" then None else
        Some (w,if b=L1 then Strong1 else Strong0)) bus.(tick) in
    let s=target () in
    ignore(simulate ~wires:p.wires ~agents:[s] ~ticks:500 ~raw:[stimulus] ());
    let stuck=Hashtbl.find s.drives "MISO" <> HighZ in
    Printf.printf "%d %b " cut stuck;
    for t=0 to 499 do
      let cs=t>=cut || high t "CS" and clk=t<cut && high t "SCLK" in
      print_int ((if cs then 2 else 0)+(if clk then 1 else 0))
    done;
    print_newline ()
  ) (rises@[500])
