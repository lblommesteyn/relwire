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
