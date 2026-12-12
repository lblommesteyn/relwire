open Relwire

let bit byte n = if byte land (1 lsl n) = 0 then L0 else L1
let digits ls = String.concat "" (List.map (function L0 -> "0" | L1 -> "1") ls)
let strong = function L0 -> Strong0 | L1 -> Strong1
let check h msg = if not h then failwith msg

(* A free-running 8N1 transmitter. Cell boundaries are absolute, with
   deterministic +/- one tick edge jitter. No RelWire instruction schedules it. *)
let uart byte start period bad_stop =
  let cells = L0 :: List.init 8 (bit byte) @ [if bad_stop then L0 else L1] in
  let raw ~tick =
    let idx = List.init 10 Fun.id |> List.filter (fun i ->
      start + i * period + ((i * 7) mod 3 - 1) <= tick) |> List.length in
    ["TXD", strong (if idx=0 || tick >= start+10*period then L1 else List.nth cells (idx-1))]
  in
  let agent = make_agent ~issue:1 ~in_sync:2 ~name:"receiver" Uart.frame Observe_all ~inputs:[] in
  ignore (simulate ~wires:Uart.wires ~agents:[agent] ~raw:[raw] ~ticks:1200 ());
  check (agent.pc = Array.length agent.machine) "receiver did not finish";
  check (field_value agent "data" = digits (List.init 8 (bit byte))) "UART payload";
  check ((List.exists (fun e -> e.outcome=Mismatch && e.var="stop_hi") agent.events) = bad_stop)
    "UART stop fault"

(* One external controller drives CS, SCLK and MOSI. MISO is read solely
   from the resolved trace on rising SCLK while selected. *)
let spi byte response half start =
  let tx = List.init 8 (fun i -> bit byte (7-i)) in
  let rx = List.init 8 (fun i -> bit response (7-i)) in
  let raw ~tick =
    let dt=tick-start in
    let active=dt>=0 && dt<17*half in
    let i=min 7 (max 0 (dt/(2*half))) in
    ["CS",strong (if active then L0 else L1);
     "SCLK",strong (if active && dt<16*half && dt mod (2*half)>=half then L1 else L0);
     "MOSI",strong (List.nth tx i)]
  in
  let target = make_agent ~issue:1 ~name:"target" Spi.exchange (Run_as ["target"]) ~inputs:["miso",rx] in
  let obs = make_agent ~issue:1 ~name:"observer" Spi.exchange Observe_all ~inputs:[] in
  let trace=simulate ~wires:Spi.wires ~agents:[target;obs] ~raw:[raw] ~ticks:900 () in
  let prev=ref L0 and received=ref [] in
  List.iter (fun (_,w) -> let clk=List.assoc "SCLK" w in
    if List.assoc "CS" w=L0 && !prev=L0 && clk=L1 then received:=List.assoc "MISO" w :: !received;
    prev:=clk) trace;
  check (List.rev !received=rx) "SPI external controller read";
  List.iter (fun a ->
    check (a.pc=Array.length a.machine && field_value a "mosi"=digits tx && field_value a "miso"=digits rx)
      "SPI target or observer";
    check (List.for_all (fun e -> e.outcome=Match) a.events) "SPI timing/event") [target;obs]

let () =
  List.iter (fun byte -> List.iter (fun start -> List.iter (fun period ->
    List.iter (uart byte start period) [false;true]) [99;100;101]) [20;23;31]) [0;255;0xa6;0x59];
  List.iter (fun half -> List.iter (spi 0xa6 0x59 half) [20;27]) [28;35;40];
  print_endline "72 UART frames and 6 full-duplex SPI mode-0 transactions passed"

(* Compare the compiler's high/low intervals to physical SCL transitions.
   Opposite receiver latencies and payloads vary per seed. External low pulses
   overlap the first controller release in a subset of trials. *)
let timing seed =
  let rng = Random.State.make [|seed|] in
  let sync = Random.State.int rng 4 and out = Random.State.int rng 4 in
  let jitter = Random.State.int rng 3 in
  let p = I2c.write_transaction in
  let ctrl = make_agent ~issue:1 ~in_sync:sync ~out_delay:out ~name:"ctrl" p
      (Run_as ["controller"]) ~inputs:["addr",List.init 8 (bit (Random.State.int rng 256));
                                      "data",List.init 8 (bit (Random.State.int rng 256))] in
  let target = make_agent ~issue:1 ~in_sync:(sync+jitter) ~out_delay:out ~name:"target" p
      (Run_as ["target"]) ~inputs:["ack",[L0];"ack2",[L0]] in
  let until = 110 + Random.State.int rng 48 in
  let raw ~tick = if tick>=70 && tick<until then ["SCL",Strong0] else [] in
  let trace=simulate ~wires:p.wires ~agents:[ctrl;target] ~raw:[raw] ~ticks:3000 () in
  let cert=certify ~issue:1 ~io:{sync;out;jitter;skew=0} p (Run_as ["controller"]) in
  let since=ref None and prev=ref L1 and pairs=ref 0 in
  List.iter (fun (tick,ws) ->
    let cur=List.assoc "SCL" ws in
    if cur <> !prev then begin
      Option.iter (fun start ->
        let key=if !prev=L0 then "tLOW" else "tHIGH" in
        let g=(List.find (fun l->l.constr.cname=key) cert).guaranteed in
        let dt=tick-start in
        check (dt>=g.lo && Option.fold ~none:true ~some:(fun hi->dt<=hi) g.hi)
          (Printf.sprintf "seed %d %s measured %d lower %d" seed key dt g.lo);
        incr pairs) !since;
      since:=Some tick; prev:=cur
    end) trace;
  check (!pairs=37 && ctrl.pc=Array.length ctrl.machine) "missing SCL phase";
  !pairs

let () =
  let n=List.init 100 timing |> List.fold_left (+) 0 in
  Printf.printf "%d high and low intervals checked under nonideal I/O\n" n

(* Regression for a level lost during replay. A raw external peer
   actively drives high on dominant-low with a pull-down. The trace records
   the high level, so playback must override the pull-down. *)
let () =
  let wire={name="D";resolution=DominantLow;bias=PullDown} in
  let p={wires=[wire];decls=[Field{name="f";width=1;owner="tx"}];
         body=[Sample{wire="D";field="f";idx=Const 0}];constraints=[]} in
  let run raw =
    let a=make_agent ~name:"observer" p Observe_all ~inputs:[] in
    let trace=simulate ~wires:[wire] ~agents:[a] ~raw:[raw] ~ticks:1 () in
    trace,field_value a "f"
  in
  let trace,original=run (fun ~tick:_ -> ["D",Strong1]) in
  let _,replayed=run (replay trace [wire]) in
  check (original="1" && replayed="1") "replay lost recessive level";
  print_endline "Opposite-bias replay preserved 1"

(* A source program may sample a supplied ordinary push-pull field without
   first driving it. The pull-up contradicts its declared value. *)
let () =
  let wire={name="D";resolution=PushPull;bias=PullUp} in
  let p={wires=[wire];decls=[Field{name="f";width=1;owner="sender"}];
    body=[Sample{wire="D";field="f";idx=Const 0}];constraints=[]} in
  let s=make_agent ~name:"sender" p (Run_as ["sender"]) ~inputs:["f",[L0]] in
  ignore(simulate ~wires:[wire] ~agents:[s] ~ticks:1 ());
  check (s.demoted=["sender"] && field_value s "f"="1" &&
    List.exists (fun e -> e.outcome=Arbitration_lost) s.events) "push-pull mismatch";
  print_endline "Single push-pull sample demotes a supplier on valid contradictory biased level"

let () =
  let count=ref 0 in
  List.iter (fun resolution -> List.iter (fun bias ->
    let wires=[{name="D";resolution;bias}] in
    let choices=[Strong0;Strong1;HighZ] in
    let rec gen n = if n=0 then [[]] else
      List.concat_map (fun l -> List.map (fun x -> x::l) choices) (gen (n-1)) in
    for n=0 to 4 do List.iter (fun ds ->
      let run f=simulate_values ~wires ~agents:[] ~raw:[f] ~ticks:1 () in
      let tr=run (fun ~tick:_ -> List.map (fun d -> "D",d) ds) in
      check (run (replay_values tr wires)=tr) "value replay"; incr count
    ) (gen n) done
  ) [PullUp;PullDown;Floating]) [PushPull;DominantLow;DominantHigh];
  Printf.printf "%d full-value replay cases passed\n" !count
