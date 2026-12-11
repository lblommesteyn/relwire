open Relwire

let address n = List.init 8 (fun k -> if (2*n) land (1 lsl (7-k))=0 then L0 else L1)

let () =
  let p=I2c.address_byte in
  for i=0 to 15 do for j=0 to 15 do
    let controller x=make_agent ~issue:1 ~name:"contender" p (Run_as ["controller"])
      ~inputs:["addr",address x] in
    let a=controller i and b=controller j in
    let target=make_agent ~issue:1 ~name:"target" p (Run_as ["target"]) ~inputs:["ack",[L0]] in
    let observer=make_agent ~issue:1 ~name:"observer" p Observe_all ~inputs:[] in
    let agents=[a;b;target;observer] in
    ignore(simulate ~wires:p.wires ~agents ~ticks:1400 ());
    let got=field_value observer "addr" in
    assert(List.for_all (fun x-> x.pc=Array.length x.machine && field_value x "addr"=got) agents);
    assert(List.mem "controller" a.demoted = (i>j));
    assert(List.mem "controller" b.demoted = (j>i));
    print_endline got
  done done
