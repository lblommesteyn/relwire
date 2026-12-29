(* Semantic spike: one I2C program, four runs, no mode conditionals. *)
open Relwire

let failures = ref 0

let check name cond =
  Printf.printf "  [%s] %s\n" (if cond then "PASS" else "FAIL") name;
  if not cond then incr failures

let bits s =
  List.init (String.length s) (fun i -> if s.[i] = '1' then L1 else L0)

let prog = I2c.address_byte
let ctrl name addr = make_agent ~name prog (Run_as [ "controller" ]) ~inputs:[ ("addr", bits addr) ]
let target () = make_agent ~name:"T" prog (Run_as [ "target" ]) ~inputs:[ ("ack", bits "0") ]
let observer name = make_agent ~name prog Observe_all ~inputs:[]
let observer_of p name = make_agent ~name p Observe_all ~inputs:[]

let clean a =
  outcomes a Deadline_missed = [] && outcomes a Early_edge = [] && outcomes a Bad_wire = []

let done_ a = a.pc = Array.length a.machine

let () =
  (* A = 1011011+W, B = 1010011+W; they differ at bit 3, A sends recessive 1. *)
  print_endline "1. two controllers collide";
  let a = ctrl "A" "10110110" and b = ctrl "B" "10100110" in
  let t = target () and o = observer "O" in
  let tr = simulate ~wires:I2c.wires ~agents:[ a; b; t; o ] ~ticks:2000 () in
  let lost = outcomes a Arbitration_lost in
  check "A loses exactly once, at addr[3]"
    (match lost with [ { var = "addr"; bit = 3; _ } ] -> true | _ -> false);
  check "B never loses" (outcomes b Arbitration_lost = []);
  check "A now holds B's address" (field_value a "addr" = "10100110");
  check "observer decodes B's address" (field_value o "addr" = "10100110");
  check "everyone sees ACK=0"
    (List.for_all (fun x -> field_value x "ack" = "0") [ a; b; o ]);
  check "no timing violations" (List.for_all clean [ a; b; t; o ]);
  check "all agents finished" (List.for_all done_ [ a; b; t; o ]);

  print_endline "2. passive decode of the recorded capture";
  let o2 = observer "O2" in
  ignore (simulate ~wires:I2c.wires ~agents:[ o2 ] ~raw:[ replay tr I2c.wires ] ~ticks:2100 ());
  check "replay decodes B's address" (field_value o2 "addr" = "10100110");
  check "replay decodes ACK=0" (field_value o2 "ack" = "0");
  check "replay clean and finished" (clean o2 && done_ o2);

  print_endline "3. target stretches SCL before ACK";
  let c = ctrl "C" "10100110" and t3 = target () and o3 = observer "O3" in
  let stretch ~tick = if tick >= 820 && tick < 1000 then [ ("SCL", Strong0) ] else [] in
  ignore (simulate ~wires:I2c.wires ~agents:[ c; t3; o3 ] ~raw:[ stretch ] ~ticks:2500 ());
  let pa = outcomes c Peer_asserted in
  check "controller's SCL rise was bound by the peer"
    (match pa with [ { var = "scl_rise"; tick; _ } ] -> tick < 1000 | _ -> false);
  check "no data lost, ACK still read"
    (outcomes c Arbitration_lost = [] && field_value c "ack" = "0");
  check "observer decodes address and ACK"
    (field_value o3 "addr" = "10100110" && field_value o3 "ack" = "0");
  check "no timing violations" (List.for_all clean [ c; t3; o3 ]);
  check "all agents finished" (List.for_all done_ [ c; t3; o3 ]);

  print_endline "4. single controller, ideal target (baseline)";
  let c4 = ctrl "C4" "11110000" and t4 = target () in
  ignore (simulate ~wires:I2c.wires ~agents:[ c4; t4 ] ~ticks:2000 ());
  check "target observes the address" (field_value t4 "addr" = "11110000");
  check "controller reads ACK" (field_value c4 "ack" = "0");
  check "only Match outcomes"
    (List.for_all (fun e -> e.outcome = Match) c4.events && clean t4);

  print_endline "5. collision with roles swapped";
  let a = ctrl "A" "10100110" and b = ctrl "B" "10110110" in
  ignore (simulate ~wires:I2c.wires ~agents:[ a; b; target () ] ~ticks:2000 ());
  check "now B loses at addr[3] and A never loses"
    ((match outcomes b Arbitration_lost with [ { bit = 3; _ } ] -> true | _ -> false)
     && outcomes a Arbitration_lost = []);

  print_endline "6. full write transaction (START addr ACK data ACK STOP)";
  let wt = I2c.write_transaction in
  let c = make_agent ~name:"C" wt (Run_as [ "controller" ])
      ~inputs:[ ("addr", bits "10100110"); ("data", bits "01011101") ] in
  let t6 = make_agent ~name:"T" wt (Run_as [ "target" ])
      ~inputs:[ ("ack", bits "0"); ("ack2", bits "0") ] in
  let o6 = make_agent ~name:"O" wt Observe_all ~inputs:[] in
  let tr6 = simulate ~wires:I2c.wires ~agents:[ c; t6; o6 ] ~ticks:2500 () in
  check "observer decodes addr, data, both ACKs"
    (field_value o6 "addr" = "10100110" && field_value o6 "data" = "01011101"
     && field_value o6 "ack" = "0" && field_value o6 "ack2" = "0");
  check "target receives data" (field_value t6 "data" = "01011101");
  check "no mismatches or violations, all finished"
    (List.for_all (fun x -> clean x && outcomes x Mismatch = [] && done_ x) [ c; t6; o6 ]);

  print_endline "7. timing certificate for the controller";
  let cert = certify wt (Run_as [ "controller" ]) in
  print_certificate "  I2C Fast-mode @ 50 MHz, role controller" cert;
  check "certificate passes" (List.for_all (fun l -> l.pass) cert);
  let inst n = (List.find (fun l -> l.constr.cname = n) cert).instances in
  check "START and STOP constraints have exactly one instance each"
    (inst "tHD;STA" = 1 && inst "tSU;STO" = 1);
  check "tHIGH is exact: falls are dominant, nobody can delay them"
    (let g = (List.find (fun l -> l.constr.cname = "tHIGH") cert).guaranteed in
     g.hi = Some g.lo);
  (* Cross-check: measured minima in the simulated trace must equal the
     certificate's lower bounds (no peer stretched in run 6). *)
  let edges w lv =
    let rec go acc prev = function
      | [] -> List.rev acc
      | (t, vs) :: rest ->
          let v = List.assoc w vs in
          go (if prev <> Some v && v = lv then t :: acc else acc) (Some v) rest
    in
    go [] None tr6
  in
  let level_at w t = List.assoc w (List.assoc t tr6) in
  let gaps froms tos =
    List.filter_map
      (fun t ->
        match List.rev (List.filter (fun f -> f < t) froms) with
        | f :: _ -> Some (t - f) | [] -> None)
      tos
  in
  let minl = List.fold_left min max_int in
  let cert_lo name = (List.find (fun l -> l.constr.cname = name) cert).guaranteed.lo in
  let scl_f = edges "SCL" L0 and scl_r = edges "SCL" L1 in
  let sda_f = edges "SDA" L0 and sda_r = edges "SDA" L1 in
  let stop_t = List.nth sda_r (List.length sda_r - 1) in
  let measured =
    [ ("tLOW", minl (gaps scl_f scl_r));
      ("tHIGH", minl (gaps scl_r scl_f));
      ("tHD;STA", List.hd scl_f - List.hd sda_f);
      ("tSU;STO", minl (gaps scl_r [ stop_t ])) ]
  in
  List.iter
    (fun (n, m) -> check (Printf.sprintf "%s measured %d ticks = certified %d" n m (cert_lo n))
        (m = cert_lo n))
    measured;
  let data_changes =
    List.filter (fun t -> level_at "SCL" t = L0) (sda_f @ sda_r) |> List.sort compare in
  let su = minl (gaps data_changes scl_r) in
  check (Printf.sprintf "tSU;DAT measured %d >= certified %d" su (cert_lo "tSU;DAT"))
    (su >= cert_lo "tSU;DAT");

  print_endline "8. mutated captures (record, edit, replay)";
  let mutate tr w (t0, t1) lv =
    List.map (fun (t, vs) ->
        (t, if t >= t0 && t < t1 then (w, lv) :: List.remove_assoc w vs else vs)) tr
  in
  let r = List.nth scl_r 3 in
  let o8 = make_agent ~name:"O8" wt Observe_all ~inputs:[] in
  ignore (simulate ~wires:I2c.wires ~agents:[ o8 ]
            ~raw:[ replay (mutate tr6 "SCL" (r - 20, r) L1) I2c.wires ] ~ticks:2600 ());
  check "SCL rise 400 ns early is flagged Early_edge"
    (List.exists (fun e -> e.var = "scl_rise") (outcomes o8 Early_edge));
  let last_fall = List.nth scl_f (List.length scl_f - 1) in
  let o9 = make_agent ~name:"O9" wt Observe_all ~inputs:[] in
  ignore (simulate ~wires:I2c.wires ~agents:[ o9 ]
            ~raw:[ replay (mutate tr6 "SDA" (last_fall + 2, 2500) L1) I2c.wires ] ~ticks:2600 ());
  check "SDA high before STOP is flagged Mismatch on stop_lo"
    (List.exists (fun e -> e.var = "stop_lo") (outcomes o9 Mismatch));

  print_endline "9. push-pull contention and missed deadlines";
  let tiny max_after =
    { wires = [ { name = "D"; resolution = PushPull; bias = Floating };
                { name = "C"; resolution = DominantLow; bias = PullUp } ];
      decls = [ Field { name = "x"; width = 1; owner = "tx" }; Time { name = "t"; owner = "tx" } ];
      body = [ Put { wire = "D"; field = "x"; idx = Const 0 };
               Edge { wire = "C"; level = L0; time = "t"; min_after = 5; max_after };
               Sample { wire = "D"; field = "x"; idx = Const 0 } ];
      constraints = [] } in
  let p0 = make_agent ~name:"P0" (tiny 100) (Run_as [ "tx" ]) ~inputs:[ ("x", bits "0") ]
  and p1 = make_agent ~name:"P1" (tiny 100) (Run_as [ "tx" ]) ~inputs:[ ("x", bits "1") ] in
  ignore (simulate ~wires:(tiny 100).wires ~agents:[ p0; p1 ] ~ticks:50 ());
  check "two push-pull drivers disagreeing -> Bad_wire"
    (outcomes p0 Bad_wire <> [] && outcomes p1 Bad_wire <> []);
  let q = make_agent ~name:"Q" (tiny 20) Observe_all ~inputs:[] in
  ignore (simulate ~wires:(tiny 20).wires ~agents:[ q ] ~ticks:100 ());
  check "silent bus with 20-tick window -> Deadline_missed" (outcomes q Deadline_missed <> []);

  print_endline "10. UART: same frame program as transmitter, receiver, sniffer";
  let lsb_first = "10110010" (* 0x4D *) in
  let uart_run ?(clock = 1.0) ?(mutate_tr = fun t -> t) () =
    let tx = make_agent ~name:"TX" Uart.frame (Run_as [ "tx" ]) ~inputs:[ ("data", bits lsb_first) ] in
    let rx = make_agent ~clock ~name:"RX" Uart.frame (Run_as [ "rx" ]) ~inputs:[] in
    let tr = simulate ~wires:Uart.wires ~agents:[ tx ] ~ticks:1200 () in
    ignore (simulate ~wires:Uart.wires ~agents:[ rx ] ~raw:[ replay (mutate_tr tr) Uart.wires ] ~ticks:1200 ());
    (tx, rx)
  in
  let tx, rx = uart_run () in
  check "receiver decodes the byte" (field_value rx "data" = lsb_first);
  check "no mismatches, both finished"
    (outcomes rx Mismatch = [] && outcomes tx Arbitration_lost = [] && done_ rx && done_ tx);
  let _, rx3 = uart_run ~clock:1.03 () in
  let _, rx3s = uart_run ~clock:0.97 () in
  check "receiver clock +/-3% still decodes"
    (List.for_all (fun r -> field_value r "data" = lsb_first && outcomes r Mismatch = []) [ rx3; rx3s ]);
  let _, rx8 = uart_run ~clock:1.08 () in
  check "receiver clock +8% fails visibly (wrong data or Mismatch)"
    (field_value rx8 "data" <> lsb_first || outcomes rx8 Mismatch <> []);
  let hold_low tr = List.map (fun (t, vs) -> (t, if t >= 900 then [ ("TXD", L0) ] else vs)) tr in
  let _, rxb = uart_run ~mutate_tr:hold_low () in
  check "line held low through stop bit -> framing Mismatch on stop_hi"
    (List.exists (fun e -> e.var = "stop_hi") (outcomes rxb Mismatch));

  print_endline "11. SPI mode 0: full duplex, one program";
  let sc = make_agent ~name:"SC" Spi.exchange (Run_as [ "controller" ]) ~inputs:[ ("mosi", bits "10100101") ]
  and st = make_agent ~name:"ST" Spi.exchange (Run_as [ "target" ]) ~inputs:[ ("miso", bits "00111100") ]
  and so = make_agent ~name:"SO" Spi.exchange Observe_all ~inputs:[] in
  ignore (simulate ~wires:Spi.wires ~agents:[ sc; st; so ] ~ticks:800 ());
  check "target receives MOSI, controller receives MISO"
    (field_value st "mosi" = "10100101" && field_value sc "miso" = "00111100");
  check "sniffer sees both directions"
    (field_value so "mosi" = "10100101" && field_value so "miso" = "00111100");
  check "no violations, all finished"
    (List.for_all (fun x -> clean x && outcomes x Arbitration_lost = [] && done_ x) [ sc; st; so ]);

  print_endline "12. Manchester: per-bit resync";
  let word = "10110010011100001111010100110101" in
  let m = Manchester.frame 32 in
  let man_run ?(clock = 1.0) ?(mutate_tr = fun t -> t) () =
    let tx = make_agent ~name:"MTX" m (Run_as [ "tx" ]) ~inputs:[ ("data", bits word) ] in
    let rx = make_agent ~clock ~name:"MRX" m Observe_all ~inputs:[] in
    let tr = simulate ~wires:Manchester.wires ~agents:[ tx ] ~ticks:3600 () in
    ignore (simulate ~wires:Manchester.wires ~agents:[ rx ]
              ~raw:[ replay (mutate_tr tr) Manchester.wires ] ~ticks:3600 ());
    (tx, rx)
  in
  let mtx, mrx = man_run () in
  check "32-bit frame decodes" (field_value mrx "data" = word && done_ mrx && done_ mtx);
  check "receiver clock off by 8% and 15% still decodes 32 bits"
    (List.for_all
       (fun c -> let _, r = man_run ~clock:c () in
         field_value r "data" = word && outcomes r Deadline_missed = [])
       [ 0.85; 0.92; 1.08; 1.15 ]);
  let _, r40 = man_run ~clock:1.4 () in
  check "receiver clock off by 40% fails visibly"
    (field_value r40 "data" <> word || not (clean r40) || not (done_ r40));
  (* A 3-tick glitch inside a blanking window is ignored. *)
  let glitch tr =
    let t0 = 10 + 1 + 50 + 1 + (5 * 100) + 50 + 10 in
    List.map
      (fun (t, vs) ->
        if t >= t0 && t < t0 + 3 then
          (t, [ ("LINE", if List.assoc "LINE" vs = L0 then L1 else L0) ])
        else (t, vs))
      tr
  in
  let _, rg = man_run ~mutate_tr:glitch () in
  check "glitch inside the blanking window is ignored" (field_value rg "data" = word);

  print_endline "13. io model: 2-cycle synchronizer, 1-cycle output delay";
  let io = { sync = 2; out = 1; skew = 0; jitter = 0 } in
  let ci = make_agent ~in_sync:2 ~out_delay:1 ~name:"CI" wt (Run_as [ "controller" ])
      ~inputs:[ ("addr", bits "10100110"); ("data", bits "01011101") ] in
  let ti = make_agent ~in_sync:2 ~out_delay:1 ~name:"TI" wt (Run_as [ "target" ])
      ~inputs:[ ("ack", bits "0"); ("ack2", bits "0") ] in
  let oi = make_agent ~name:"OI" wt Observe_all ~inputs:[] in
  let tri = simulate ~wires:I2c.wires ~agents:[ ci; ti; oi ] ~ticks:3000 () in
  check "transaction still decodes with io delays on both ends"
    (field_value oi "data" = "01011101" && field_value ti "data" = "01011101"
     && field_value ci "ack2" = "0"
     && List.for_all (fun x -> clean x && outcomes x Mismatch = [] && done_ x) [ ci; ti; oi ]);
  let certi = certify ~io wt (Run_as [ "controller" ]) in
  let edges_in tr w lv =
    let rec go acc prev = function
      | [] -> List.rev acc
      | (t, vs) :: rest ->
          let v = List.assoc w vs in
          go (if prev <> Some v && v = lv then t :: acc else acc) (Some v) rest
    in
    go [] None tr
  in
  let lo name = (List.find (fun l -> l.constr.cname = name) certi).guaranteed.lo in
  let sf = edges_in tri "SCL" L0 and sr = edges_in tri "SCL" L1 in
  let df = edges_in tri "SDA" L0 and dr = edges_in tri "SDA" L1 in
  let lvl t w = List.assoc w (List.assoc t tri) in
  let changes = List.filter (fun t -> lvl t "SCL" = L0) (df @ dr) |> List.sort compare in
  let exact =
    [ ("tLOW", minl (gaps sf sr)); ("tHIGH", minl (gaps sr sf));
      ("tHD;STA", List.hd sf - List.hd df);
      ("tSU;STO", minl (gaps sr [ List.nth dr (List.length dr - 1) ])) ] in
  List.iter
    (fun (n, m) -> check (Printf.sprintf "%s on the bus %d ticks = certified %d" n m (lo n)) (m = lo n))
    exact;
  let su = minl (gaps changes sr) and hd = minl (gaps sf changes) in
  check (Printf.sprintf "tSU;DAT on the bus %d >= certified %d" su (lo "tSU;DAT")) (su >= lo "tSU;DAT");
  check (Printf.sprintf "tHD;DAT on the bus %d >= certified %d" hd (lo "tHD;DAT")) (hd >= lo "tHD;DAT");
  print_certificate "  I2C Fast-mode, controller, io sync=2 out=1 skew=1 jitter=1"
    (certify ~io:{ sync = 2; out = 1; skew = 1; jitter = 1 } wt (Run_as [ "controller" ]));

  print_endline "14. .rw sources parse to exactly the OCaml-built programs";
  let ex f = Rw_parse.program_of_file ("../examples/" ^ f) in
  check "i2c.rw = I2c.write_transaction" (ex "i2c.rw" = I2c.write_transaction);
  check "uart.rw = Uart.frame" (ex "uart.rw" = Uart.frame);
  check "spi.rw = Spi.exchange" (ex "spi.rw" = Spi.exchange);
  check "manchester.rw = Manchester.frame 32" (ex "manchester.rw" = Manchester.frame 32);
  let bad src =
    match Rw_parse.program_of_string src with
    | _ -> None
    | exception Rw_parse.Parse_error (line, msg) -> Some (line, msg)
  in
  check "undeclared field is a parse error with its line"
    (bad "wire D push_pull floating\nprotocol {\n  put D x[0]\n}" = Some (3, "undeclared field x"));
  check "there is no syntax for asking the mode"
    (bad "wire D push_pull floating\nprotocol {\n  if mode {\n}\n}" <> None);

  print_endline "15. CAN: bit stuffing as a branch on shared wire history";
  let crc15 lvls =
    List.fold_left
      (fun crc b ->
        let nxt = (if b = L1 then 1 else 0) lxor ((crc lsr 14) land 1) in
        let crc = (crc lsl 1) land 0x7fff in
        if nxt = 1 then crc lxor 0x4599 else crc)
      0 lvls
  in
  let to_bits n v = String.init n (fun i -> if (v lsr (n - 1 - i)) land 1 = 1 then '1' else '0') in
  let header id dlc data = bits ("0" ^ id ^ "000" ^ dlc ^ data) in
  let crc_of id dlc data = to_bits 15 (crc15 (header id dlc data)) in
  (* reference stuffer: stuff bits inserted into SOF..CRC *)
  let stuff_count lvls =
    let rec go cnt last run = function
      | [] -> cnt
      | b :: r ->
          if Some b = last then
            if run + 1 = 5 then go (cnt + 1) (Some (if b = L0 then L1 else L0)) 1 r
            else go cnt last (run + 1) r
          else go cnt (Some b) 1 r
    in
    go 0 None 0 lvls
  in
  let can_tx name id data =
    make_agent ~name Can.frame (Run_as [ "tx" ])
      ~inputs:[ ("id", bits id); ("dlc", bits "0001"); ("data", bits data);
                ("crc", bits (crc_of id "0001" data)) ]
  in
  let can_rx name = make_agent ~name Can.frame (Run_as [ "rx" ]) ~inputs:[ ("ack", bits "0") ] in
  let id1 = "00000111111" and d1 = "11111111" in
  let t1 = can_tx "TX" id1 d1 and r1 = can_rx "RX" and o1 = observer_of Can.frame "CO" in
  let trc = simulate ~wires:Can.wires ~agents:[ t1; r1; o1 ] ~ticks:8000 () in
  let expected_stuff =
    stuff_count (header id1 "0001" d1 @ bits (crc_of id1 "0001" d1)) in
  let got_stuff = List.length (List.filter (fun e -> e.var = "stuff") t1.events) in
  check (Printf.sprintf "transmitter inserts %d stuff bits, reference stuffer says %d"
           got_stuff expected_stuff)
    (got_stuff = expected_stuff && got_stuff > 0);
  check "receiver and observer de-stuff: id, data, CRC decode"
    (List.for_all
       (fun x -> field_value x "id" = id1 && field_value x "data" = d1
                 && field_value x "crc" = crc_of id1 "0001" d1)
       [ r1; o1 ]);
  check "transmitter sees the ACK; no mismatches; all finished"
    (field_value t1 "ack" = "0"
     && List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ t1; r1; o1 ]);

  let ida = "00000111111" and idb = "00000101111" in
  let ta = can_tx "A" ida "10101010" and tb = can_tx "B" idb "11110000" in
  let r2 = can_rx "RX2" and o2 = observer_of Can.frame "CO2" in
  ignore (simulate ~wires:Can.wires ~agents:[ ta; tb; r2; o2 ] ~ticks:8000 ());
  check "A loses arbitration at id[6], B never loses"
    ((match outcomes ta Arbitration_lost with [ { var = "id"; bit = 6; _ } ] -> true | _ -> false)
     && outcomes tb Arbitration_lost = []);
  check "loser and observer decode B's frame, and its CRC checks"
    (List.for_all
       (fun x -> field_value x "id" = idb && field_value x "data" = "11110000"
                 && field_value x "crc" = crc_of idb "0001" "11110000")
       [ ta; o2 ]);
  check "stuffing stays in lockstep across the collision (no Mismatch anywhere)"
    (List.for_all (fun x -> outcomes x Mismatch = [] && done_ x) [ ta; tb; r2; o2 ]);

  let first_stuff = (List.find (fun e -> e.var = "stuff") (List.rev t1.events)).tick in
  let o3 = observer_of Can.frame "CO3" in
  let flip tr =
    List.map
      (fun (t, vs) ->
        if t >= first_stuff - 74 && t < first_stuff + 26 then
          (t, [ ("CAN", if List.assoc "CAN" vs = L0 then L1 else L0) ])
        else (t, vs))
      tr
  in
  ignore (simulate ~wires:Can.wires ~agents:[ o3 ] ~raw:[ replay (flip trc) Can.wires ] ~ticks:8000 ());
  check "a flipped stuff bit is reported as a stuff error (Mismatch on stuff)"
    (List.exists (fun e -> e.var = "stuff") (outcomes o3 Mismatch));

  print_endline "15b. CAN with the CRC computed by every agent: nobody is given the checksum";
  let canc = Rw_parse.program_of_file "../examples/can_crc.rw" in
  let cc_tx name id data =
    make_agent ~name canc (Run_as [ "tx" ])
      ~inputs:[ ("id", bits id); ("dlc", bits "0001"); ("data", bits data) ]
  in
  let cc_rx name = make_agent ~name canc (Run_as [ "rx" ]) ~inputs:[ ("ack", bits "0") ] in
  let t4 = cc_tx "TX" id1 d1 and r4 = cc_rx "RX" and o4 = observer_of canc "CO" in
  let tr4 = simulate ~wires:canc.wires ~agents:[ t4; r4; o4 ] ~ticks:8000 () in
  check "the wire carries the same frame as with a host-computed CRC, tick for tick" (tr4 = trc);
  check "receiver and observer bind the CRC the reference computes"
    (List.for_all (fun x -> field_value x "crc15" = crc_of id1 "0001" d1) [ r4; o4 ]);
  check "no mismatches; all finished"
    (List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ t4; r4; o4 ]);
  let tc = cc_tx "A" ida "10101010" and td = cc_tx "B" idb "11110000" in
  let r5 = cc_rx "RX" and o5 = observer_of canc "CO" in
  ignore (simulate ~wires:canc.wires ~agents:[ tc; td; r5; o5 ] ~ticks:8000 ());
  check "the loser of arbitration checks the winner's CRC with its own register"
    (field_value tc "crc15" = crc_of idb "0001" "11110000"
     && (match outcomes tc Arbitration_lost with [ { var = "id"; bit = 6; _ } ] -> true | _ -> false)
     && List.for_all (fun x -> outcomes x Mismatch = [] && done_ x) [ tc; td; r5; o5 ]);
  (* corrupt one data bit of a frame whose stuffing the flip does not disturb *)
  let id6 = "01010101010" and d6 = "01010101" in
  let t6 = cc_tx "TX" id6 d6 and r6 = cc_rx "RX" in
  let tr6 = simulate ~wires:canc.wires ~agents:[ t6; r6 ] ~ticks:8000 () in
  let at = (List.find (fun e -> e.var = "data" && e.bit = 2) (List.rev t6.events)).tick in
  let flip6 tr =
    List.map
      (fun (t, vs) ->
        if t >= at - 74 && t < at + 26 then
          (t, [ ("CAN", if List.assoc "CAN" vs = L0 then L1 else L0) ])
        else (t, vs))
      tr
  in
  let o6 = observer_of canc "CO" in
  ignore (simulate ~wires:canc.wires ~agents:[ o6 ] ~raw:[ replay (flip6 tr6) canc.wires ] ~ticks:8000 ());
  check "a corrupted data bit is caught by the CRC (Mismatch on crc15, none on stuff)"
    (field_value o6 "data" = "01110101"
     && List.exists (fun e -> e.var = "crc15") (outcomes o6 Mismatch)
     && not (List.exists (fun e -> e.var = "stuff") (outcomes o6 Mismatch)));

  print_endline "15c. protocols added as programs only: JTAG, 1-Wire, PS/2, SWD";
  let ex220 f = Rw_parse.program_of_file ~tick_ns:220 ("../examples/" ^ f) in
  let jt = ex220 "jtag.rw" in
  let jp = make_agent ~name:"P" jt (Run_as [ "probe" ])
      ~inputs:[ ("ir", bits "1010"); ("dr_in", bits "11001010") ]
  and jg = make_agent ~name:"T" jt (Run_as [ "target" ])
      ~inputs:[ ("ir_cap", bits "0001"); ("dr_out", bits "01011100") ]
  and jo = observer_of jt "O" in
  ignore (simulate ~wires:jt.wires ~agents:[ jp; jg; jo ] ~ticks:1500 ());
  check "JTAG: the probe reads what the target shifts out, the target what the probe shifts in"
    (field_value jp "ir_cap" = "0001" && field_value jp "dr_out" = "01011100"
     && List.for_all
          (fun x -> field_value x "ir" = "1010" && field_value x "dr_in" = "11001010")
          [ jg; jo ]
     && field_value jo "ir_cap" = "0001" && field_value jo "dr_out" = "01011100");
  check "JTAG: TMS walks the TAP as written (no mismatch); all finished"
    (List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ jp; jg; jo ]);

  let ow = ex220 "onewire.rw" in
  let ow_master () =
    make_agent ~name:"M" ow (Run_as [ "master" ]) ~inputs:[ ("cmd", bits "11001100") ] in
  let om = ow_master ()
  and od1 = make_agent ~name:"D" ow (Run_as [ "device" ]) ~inputs:[ ("rom", bits "00010100") ]
  and oo = observer_of ow "O" in
  ignore (simulate ~wires:ow.wires ~agents:[ om; od1; oo ] ~ticks:9500 ());
  check "1-Wire: write slots carry the command to the device, read slots its byte to the master"
    (List.for_all (fun x -> field_value x "cmd" = "11001100") [ od1; oo ]
     && List.for_all (fun x -> field_value x "rom" = "00010100") [ om; oo ]);
  check "1-Wire: presence inside its window, no faults, all finished"
    (List.for_all
       (fun x -> clean x && outcomes x Arbitration_lost = [] && outcomes x Mismatch = [] && done_ x)
       [ om; od1; oo ]);
  let lone = ow_master () in
  ignore (simulate ~wires:ow.wires ~agents:[ lone ] ~ticks:9500 ());
  check "1-Wire: with no device on the wire, the master reports the missed presence"
    (List.exists (fun e -> e.var = "presence") (outcomes lone Deadline_missed));

  let ps = ex220 "ps2.rw" in
  let ps_run data =
    let d = make_agent ~name:"D" ps (Run_as [ "device" ]) ~inputs:[ ("data", bits data) ]
    and h = make_agent ~name:"H" ps (Run_as [ "host" ]) ~inputs:[] in
    let tr = simulate ~wires:ps.wires ~agents:[ d; h ] ~ticks:4800 () in
    (d, h, tr)
  in
  let pd, ph, ptr = ps_run "01101000" in
  let _, ph1, _ = ps_run "01100000" in
  check "PS/2: the host reads the byte and an odd parity nobody was given"
    (field_value ph "data" = "01101000" && field_value ph "par" = "0"
     && field_value ph1 "par" = "1"
     && List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ pd; ph; ph1 ]);
  let at = (List.find (fun e -> e.var = "data" && e.bit = 4) (List.rev pd.events)).tick in
  let flipd tr =
    List.map
      (fun (t, vs) ->
        if t >= at - 100 && t < at + 50 then
          (t, List.map (fun (w, l) -> if w = "DATA" then (w, if l = L0 then L1 else L0) else (w, l)) vs)
        else (t, vs))
      tr
  in
  let ph2 = make_agent ~name:"H" ps (Run_as [ "host" ]) ~inputs:[] in
  ignore (simulate ~wires:ps.wires ~agents:[ ph2 ] ~raw:[ replay (flipd ptr) ps.wires ] ~ticks:4800 ());
  check "PS/2: a corrupted data bit is a parity error (Mismatch on par)"
    (field_value ph2 "data" = "01100000"
     && List.exists (fun e -> e.var = "par") (outcomes ph2 Mismatch));

  let pk = ex220 "ps2_host.rw" in
  let pk_run cmd =
    let h = make_agent ~name:"H" pk (Run_as [ "host" ]) ~inputs:[ ("cmd", bits cmd) ]
    and d = make_agent ~name:"D" pk (Run_as [ "device" ]) ~inputs:[]
    and o = observer_of pk "O" in
    ignore (simulate ~wires:pk.wires ~agents:[ h; d; o ] ~ticks:7000 ());
    (h, d, o)
  in
  (* 0xED (Set LEDs), LSB first: six ones, so the parity bit is 1 *)
  let kh, kd, ko = pk_run "10110111" in
  let _, kd1, _ = pk_run "00101111" in   (* 0xF4: five ones, parity 0 *)
  check "PS/2 host to device: the device reads the command and an odd parity nobody was given"
    (List.for_all (fun x -> field_value x "cmd" = "10110111" && field_value x "par" = "1") [ kd; ko ]
     && field_value kd1 "par" = "0");
  check "PS/2 host to device: clock ownership passes to the device; it ACKs; all finished"
    (List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ kh; kd; ko; kd1 ]
     && field_value kh "ack" = "0");
  let lone_host = make_agent ~name:"H" pk (Run_as [ "host" ]) ~inputs:[ ("cmd", bits "10110111") ] in
  ignore (simulate ~wires:pk.wires ~agents:[ lone_host ] ~ticks:48000 ());
  check "PS/2 host to device: with no device, the host reports the clock that never came"
    (List.exists (fun e -> e.var = "first") (outcomes lone_host Deadline_missed));

  (* SWD: the data field has its own role, so one binary reads and writes;
     the turnaround bit is owned by a role nobody plays. *)
  let sw = ex220 "swd.rw" in
  let word = "11101110001010000000010111010100" in   (* 0x2BA01477, LSB first *)
  let sw_run ?(ack = "100") ?target ~rnw a rpar =
    let hr, tr_ = if rnw then ([ "host" ], [ "target"; "source" ])
      else ([ "host"; "source" ], [ "target" ]) in
    let data side = if side then [ ("data", bits word) ] else [] in
    let h = make_agent ~name:"H" sw (Run_as hr)
        ~inputs:([ ("apndp", bits "0"); ("rnw", bits (if rnw then "1" else "0"));
                   ("a", bits a); ("rpar", bits rpar) ] @ data (not rnw))
    and t = make_agent ~name:"T" sw (Run_as tr_) ~inputs:(("ack", bits ack) :: data rnw)
    and o = observer_of sw "O" in
    let agents = if target = Some false then [ h; o ] else [ h; t; o ] in
    let tr = simulate ~wires:sw.wires ~agents ~ticks:1600 () in
    (h, t, o, tr)
  in
  let good x = clean x && outcomes x Mismatch = [] && outcomes x Arbitration_lost = [] && done_ x in
  let h, t, o, rtr = sw_run ~rnw:true "00" "1" in
  check "SWD read: the target supplies the word; host and observer read it, all finished"
    (List.for_all (fun x -> field_value x "data" = word && field_value x "ack" = "100" && good x) [ h; t; o ]);
  let h, t, o, _ = sw_run ~rnw:false "10" "1" in
  check "SWD write: same binary, the host supplies the word; target and observer read it"
    (List.for_all (fun x -> field_value x "data" = word && field_value x "a" = "10" && good x) [ h; t; o ]);
  List.iter (fun (name, ack) ->
      List.iter (fun rnw ->
          let h, _, o, _ = sw_run ~ack ~rnw "00" (if rnw then "1" else "0") in
          check (Printf.sprintf "SWD %s: %s skips the data phase" (if rnw then "read" else "write") name)
            (field_value h "ack" = ack && good h && good o
             && field_value o "data" = String.make 32 '?'))
        [ true; false ])
    [ ("WAIT", "010"); ("FAULT", "001") ];
  let h, _, _, _ = sw_run ~target:false ~rnw:true "00" "1" in
  check "SWD: with no target the pull-up reads ACK as 111 and the data phase is skipped"
    (field_value h "ack" = "111" && done_ h && field_value h "data" = String.make 32 '?');
  let _, owner, _, _ = sw_run ~rnw:true "00" "1" in
  let at = (List.find (fun e -> e.var = "data" && e.bit = 9) (List.rev owner.events)).tick in
  let flips =
    List.map (fun (t, vs) ->
        if t >= at - 3 && t <= at + 3 then
          (t, List.map (fun (w, l) -> if w = "SWDIO" then (w, if l = L0 then L1 else L0) else (w, l)) vs)
        else (t, vs)) rtr in
  let so = observer_of sw "O" in
  ignore (simulate ~wires:sw.wires ~agents:[ so ] ~raw:[ replay flips sw.wires ] ~ticks:1600 ());
  check "SWD: one corrupted data bit is a parity error (Mismatch on par)"
    (field_value so "data" <> word && List.exists (fun e -> e.var = "par") (outcomes so Mismatch));

  print_endline "15d. checksums that start at all ones or are sent complemented";
  (* The reference model against the published check values: the checksum of
     the nine characters "123456789", each named CRC with its own polynomial,
     start value, final complement and bit order. *)
  let nine = "123456789" in
  let catalogue (name, width, poly, init, inv, reflected, chk) =
    let src =
      Printf.sprintf
        "wire C push_pull pull_down\nwire D push_pull pull_up\nfield msg[72] from tx\n\
         crc c[%d] poly %d init %d%s from tx\ntime r, f from tx\nprotocol {\n\
         repeat i 72 {\nput D msg[i]\nedge C -> 1 @r in [5, inf]\nsample D msg[i] into c\n\
         edge C -> 0 @f in [5, inf]\n}\n\
         repeat i %d {\nput D c[i]\nedge C -> 1 @r in [5, inf]\nsample D c[i]\n\
         edge C -> 0 @f in [5, inf]\n}\n}\n"
        width poly init (if inv then " invert" else "") width
    in
    let p = Rw_parse.program_of_string src in
    let bit v k = if (v lsr k) land 1 = 1 then '1' else '0' in
    let msg =
      String.concat ""
        (List.init 9 (fun j ->
             String.init 8 (fun k -> bit (Char.code nine.[j]) (if reflected then k else 7 - k))))
    in
    let want = String.init width (fun i -> bit chk (if reflected then i else width - 1 - i)) in
    let t = make_agent ~name:"T" p (Run_as [ "tx" ]) ~inputs:[ ("msg", bits msg) ]
    and o = observer_of p "O" in
    ignore (simulate ~wires:p.wires ~agents:[ t; o ] ~ticks:2500 ());
    check (Printf.sprintf "%s: the wire carries 0x%x" name chk)
      (field_value o "c" = want && outcomes o Mismatch = [] && clean o && done_ t && done_ o)
  in
  List.iter catalogue
    [ ("CRC-5/USB (ones, complemented, LSB first)", 5, 0x05, 0x1f, true, true, 0x19);
      ("CRC-7/MMC", 7, 0x09, 0, false, false, 0x75);
      ("CRC-8/MAXIM, 1-Wire (LSB first)", 8, 0x31, 0, false, true, 0xa1);
      ("CRC-15/CAN", 15, 0x4599, 0, false, false, 0x059e);
      ("CRC-16/XMODEM", 16, 0x1021, 0, false, false, 0x31c3);
      ("CRC-16/ARC (LSB first)", 16, 0x8005, 0, false, true, 0xbb3d);
      ("CRC-16/IBM-3740 (ones)", 16, 0x1021, 0xffff, false, false, 0x29b1);
      ("CRC-16/GENIBUS (ones, complemented)", 16, 0x1021, 0xffff, true, false, 0xd64e);
      ("CRC-16/MODBUS (ones, LSB first)", 16, 0x8005, 0xffff, false, true, 0x4b37);
      ("CRC-16/USB (ones, complemented, LSB first)", 16, 0x8005, 0xffff, true, true, 0xb4c8);
      ("CRC-16/X-25, HDLC (ones, complemented, LSB first)", 16, 0x1021, 0xffff, true, true, 0x906e) ];
  (* an independent reference in the usual right-shifting form *)
  let crc_ref ~width ~polyrev ~init ~xorout lvls =
    let v =
      List.fold_left
        (fun c b ->
          let fb = (c lxor (if b = L1 then 1 else 0)) land 1 in
          let c = c lsr 1 in
          if fb = 1 then c lxor polyrev else c)
        init lvls
    in
    let v = v lxor xorout in
    String.init width (fun i -> if (v lsr i) land 1 = 1 then '1' else '0')
  in
  let mb = ex220 "modbus.rw" in
  let mb_run addr func =
    let m = make_agent ~name:"M" mb (Run_as [ "master" ])
        ~inputs:[ ("addr", bits addr); ("func", bits func) ]
    and s = make_agent ~name:"S" mb (Run_as [ "slave" ]) ~inputs:[]
    and o = observer_of mb "O" in
    ignore (simulate ~wires:mb.wires ~agents:[ m; s; o ] ~ticks:12000 ());
    (m, s, o)
  in
  (* slave 0x11, function 07: the frame is 11 07 4C 22 *)
  let mm, ms, mo = mb_run "10001000" "11100000" in
  check "Modbus RTU: 11 07 goes out with CRC 4C 22, which nobody was given"
    (List.for_all (fun x -> field_value x "crc16" = "0011001001000100") [ ms; mo ]
     && List.for_all (fun x -> field_value x "addr" = "10001000" && field_value x "func" = "11100000") [ ms; mo ]
     && List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ mm; ms; mo ]);
  let _, ms2, _ = mb_run "01010101" "11000000" in
  check "Modbus RTU: another frame agrees with the right-shifting reference (0xA001)"
    (field_value ms2 "crc16"
     = crc_ref ~width:16 ~polyrev:0xA001 ~init:0xffff ~xorout:0 (bits "0101010111000000"));
  let ut = ex220 "usb_token.rw" in
  let ut_host addr endp =
    make_agent ~name:"H" ut (Run_as [ "host" ])
      ~inputs:[ ("pid", bits "10000111"); ("addr", bits addr); ("endp", bits endp) ]
  in
  (* OUT to address 0x15, endpoint 0xE *)
  let uh = ut_host "1010100" "0111" and ud = make_agent ~name:"D" ut (Run_as [ "device" ]) ~inputs:[]
  and uo = observer_of ut "O" in
  let utr = simulate ~wires:ut.wires ~agents:[ uh; ud; uo ] ~ticks:1200 () in
  check "USB token: address 0x15, endpoint 0xE carry CRC-5 10111"
    (List.for_all (fun x -> field_value x "crc5" = "10111") [ ud; uo ]
     && crc_ref ~width:5 ~polyrev:0x14 ~init:0x1f ~xorout:0x1f (bits "10101000111") = "10111"
     && List.for_all (fun x -> outcomes x Mismatch = [] && clean x && done_ x) [ uh; ud; uo ]);
  let uh2 = ut_host "0101110" "1000" and uo2 = observer_of ut "O" in
  ignore (simulate ~wires:ut.wires ~agents:[ uh2; uo2 ] ~ticks:1200 ());
  check "USB token: another token agrees with the right-shifting reference (0x14)"
    (field_value uo2 "crc5"
     = crc_ref ~width:5 ~polyrev:0x14 ~init:0x1f ~xorout:0x1f (bits "01011101000")
     && outcomes uo2 Mismatch = [] && done_ uo2);
  let at = (List.find (fun e -> e.var = "addr" && e.bit = 3) (List.rev uh.events)).tick in
  let flipu tr =
    List.map
      (fun (t, vs) ->
        if t >= at - 5 && t < at + 5 then
          (t, List.map (fun (w, l) -> if w = "DATA" then (w, if l = L0 then L1 else L0) else (w, l)) vs)
        else (t, vs))
      tr
  in
  let uo3 = observer_of ut "O" in
  ignore (simulate ~wires:ut.wires ~agents:[ uo3 ] ~raw:[ replay (flipu utr) ut.wires ] ~ticks:1200 ());
  check "USB token: a corrupted address bit is a CRC error (Mismatch on crc5)"
    (field_value uo3 "addr" = "1011100"
     && List.exists (fun e -> e.var = "crc5") (outcomes uo3 Mismatch));

  print_endline "15e. timing certificates for the protocols added as programs (220 ns tick, single issue)";
  List.iter
    (fun (file, owners) ->
      let p = ex220 file in
      (* each constraint is certified for the role that owns its times *)
      let certs =
        List.map
          (fun owner ->
            let c = certify ~issue:1 p (Run_as [ owner ]) in
            (* print only the constraints this role's times reach *)
            print_certificate ~tick_ns:220 (Printf.sprintf "  %s, role %s" file owner)
              (List.filter (fun l -> l.instances > 0) c);
            c)
          owners
      in
      let ok l =
        l.pass
        && match l.constr.spec_ns with Some ns -> l.guaranteed.lo * 220 >= ns | None -> true
      in
      check
        (Printf.sprintf "%s: every constraint holds on every path (%d)" file
           (List.length p.constraints))
        (p.constraints <> []
         && List.for_all
              (fun (c : constr) ->
                List.exists (List.exists (fun l -> l.constr.cname = c.cname && ok l)) certs)
              p.constraints);
      let hz =
        List.concat_map (fun r -> reaction_hazards p (Run_as [ r ])) (Rw_parse.roles p @ [ "nobody" ])
      in
      check (Printf.sprintf "%s: no reaction hazards in any role" file) (hz = []))
    [ ("jtag.rw", [ "probe" ]); ("onewire.rw", [ "master" ]); ("ps2.rw", [ "device" ]);
      ("ps2_host.rw", [ "host"; "device" ]); ("modbus.rw", [ "master" ]);
      ("usb_token.rw", [ "host" ]); ("swd.rw", [ "host" ]); ("swd_reset.rw", [ "host" ]);
      ("mdio.rw", [ "sta" ]) ];

  print_endline "16. branch lint and I2C read-or-write";
  let early =
    { (I2c.address_byte) with
      body = If_bit { field = "addr"; idx = Const 7; level = L1; then_ = []; else_ = [] }
             :: I2c.address_byte.body } in
  check "branching on a bit nobody has sampled yet is rejected"
    (match specialize early (Run_as [ "controller" ]) with
     | _ -> false
     | exception Failure _ -> true);
  check "can.rw = Can.frame" ({ (Rw_parse.program_of_file "../examples/can.rw") with constraints = [] } = Can.frame);
  let rw = Rw_parse.program_of_file "../examples/i2c_rw.rw" in
  let run_rw addr =
    let c = make_agent ~name:"C" rw (Run_as [ "controller" ])
        ~inputs:[ ("addr", bits addr); ("wdata", bits "11001010"); ("rack", bits "1") ] in
    let t = make_agent ~name:"T" rw (Run_as [ "target" ])
        ~inputs:[ ("ack", bits "0"); ("wack", bits "0"); ("rdata", bits "00110101") ] in
    let o = observer_of rw "O" in
    ignore (simulate ~wires:I2c.wires ~agents:[ c; t; o ] ~ticks:3000 ());
    (c, t, o)
  in
  let c, t, o = run_rw "10100110" in
  check "write: target receives wdata, read branch untouched"
    (field_value t "wdata" = "11001010" && field_value o "rdata" = "????????"
     && List.for_all (fun x -> clean x && outcomes x Mismatch = [] && done_ x) [ c; t; o ]);
  let c, t, o = run_rw "10100111" in
  check "read: controller receives rdata from the target, NACKs it"
    (field_value c "rdata" = "00110101" && field_value o "rack" = "1"
     && field_value o "wdata" = "????????"
     && List.for_all (fun x -> clean x && outcomes x Mismatch = [] && done_ x) [ c; t; o ]);

  print_endline "17. certificates over branching programs";
  let rwp = Rw_parse.program_of_file "../examples/i2c_rw.rw" in
  let crw = certify rwp (Run_as [ "controller" ]) in
  print_certificate "  i2c_rw.rw, role controller (both R/W arms)" crw;
  let lw = certify wt (Run_as [ "controller" ]) in
  let g n ls = (List.find (fun l -> l.constr.cname = n) ls).guaranteed in
  check "read-or-write passes on both arms" (List.for_all (fun l -> l.pass) crw);
  check "same tLOW/tHIGH guarantee as the write-only program"
    (g "tLOW" crw = g "tLOW" lw && g "tHIGH" crw = g "tHIGH" lw);
  check "the read arm's data comes from the target: tSU;DAT assumes peer"
    ((List.find (fun l -> l.constr.cname = "tSU;DAT") crw).assumes_peer);
  let canp = Rw_parse.program_of_file "../examples/can.rw" in
  let ccan = certify canp (Run_as [ "tx" ]) in
  print_certificate "  can.rw, role tx (stuffed and unstuffed paths)" ccan;
  check "CAN bit timing exact on every path: bit = 100, seg1 = 75, seg2 = 25"
    (g "bit" ccan = { lo = 100; hi = Some 100 } && g "tSEG1" ccan = { lo = 75; hi = Some 75 }
     && g "tSEG2" ccan = { lo = 25; hi = Some 25 });
  let bad = { canp with constraints = [ { cname = "bit"; from_ = At "boundary"; to_ = At "boundary"; min_ticks = 101; spec_ns = None } ] } in
  check "and a 101-tick bit requirement fails" (not (List.hd (certify bad (Run_as [ "tx" ]))).pass);

  print_endline "18. single issue (one instruction per tick): certificate vs simulation";
  let c1 = make_agent ~issue:1 ~name:"C1" wt (Run_as [ "controller" ])
      ~inputs:[ ("addr", bits "10100110"); ("data", bits "01011101") ] in
  let t1 = make_agent ~issue:1 ~name:"T1" wt (Run_as [ "target" ])
      ~inputs:[ ("ack", bits "0"); ("ack2", bits "0") ] in
  let o1 = make_agent ~issue:1 ~name:"O1" wt Observe_all ~inputs:[] in
  let tr1 = simulate ~wires:I2c.wires ~agents:[ c1; t1; o1 ] ~ticks:3000 () in
  check "single-issue transaction decodes cleanly"
    (field_value o1 "data" = "01011101" && field_value c1 "ack2" = "0"
     && List.for_all (fun x -> clean x && outcomes x Mismatch = [] && done_ x) [ c1; t1; o1 ]);
  let cs = certify ~issue:1 wt (Run_as [ "controller" ]) in
  print_certificate "  I2C Fast-mode, controller, single issue" cs;
  let lo1 n = (List.find (fun l -> l.constr.cname = n) cs).guaranteed.lo in
  let ed w lv =
    let rec go acc prev = function
      | [] -> List.rev acc
      | (t, vs) :: rest ->
          let v = List.assoc w vs in
          go (if prev <> Some v && v = lv then t :: acc else acc) (Some v) rest
    in
    go [] None tr1
  in
  let sf = ed "SCL" L0 and sr = ed "SCL" L1 and df = ed "SDA" L0 and dr = ed "SDA" L1 in
  let lv t w = List.assoc w (List.assoc t tr1) in
  let ch = List.filter (fun t -> lv t "SCL" = L0) (df @ dr) |> List.sort compare in
  List.iter
    (fun (n, m) -> check (Printf.sprintf "%s simulated %d = certified %d" n m (lo1 n)) (m = lo1 n))
    [ ("tLOW", minl (gaps sf sr)); ("tHIGH", minl (gaps sr sf));
      ("tHD;STA", List.hd sf - List.hd df);
      ("tSU;STO", minl (gaps sr [ List.nth dr (List.length dr - 1) ])) ];
  let su1 = minl (gaps ch sr) and hd1 = minl (gaps sf ch) in
  check (Printf.sprintf "tSU;DAT simulated %d >= certified %d" su1 (lo1 "tSU;DAT")) (su1 >= lo1 "tSU;DAT");
  check (Printf.sprintf "tHD;DAT simulated %d >= certified %d" hd1 (lo1 "tHD;DAT")) (hd1 >= lo1 "tHD;DAT");
  let progs =
    [ ("i2c", wt); ("i2c_rw", rwp); ("spi", Spi.exchange); ("uart", Uart.frame);
      ("manchester", Manchester.frame 32); ("can", canp) ] in
  let hazards =
    List.concat_map
      (fun (n, p) ->
        List.concat_map
          (fun r -> List.map (fun h -> (n, r, h)) (reaction_hazards p (Run_as [ r ])))
          (Rw_parse.roles p @ [ "nobody" ]))
      progs
  in
  check "no reaction hazards in any example, any role" (hazards = []);
  let fast = Rw_parse.program_of_string
      "wire CS push_pull pull_up\nwire SCLK push_pull pull_down\nwire MOSI push_pull floating\nwire MISO push_pull floating\nfield mosi[8] from controller\nfield miso[8] from target\ntime cs_fall, cs_rise, sclk_rise, sclk_fall from controller\nprotocol {\n  edge CS -> 0 @cs_fall in [10, inf]\n  repeat i 8 {\n    put MOSI mosi[i]\n    put MISO miso[i]\n    edge SCLK -> 1 @sclk_rise in [1, inf]\n    sample MOSI mosi[i]\n    sample MISO miso[i]\n    edge SCLK -> 0 @sclk_fall in [1, inf]\n  }\n}\n" in
  let hz = reaction_hazards fast (Run_as [ "target" ]) in
  check (Printf.sprintf "SPI at 1-tick half period: target cannot keep up (%d hazards)" (List.length hz))
    (List.exists (fun (t, k, lo) -> t = "sclk_fall" && k > lo) hz);

  print_endline "19. physical units: one source, any tick length";
  let n20 = Rw_parse.program_of_file ~tick_ns:20 "../examples/i2c_ns.rw" in
  let mt p n = (List.find (fun c -> c.cname = n) p.constraints).min_ticks in
  check "i2c_ns.rw at 20 ns: every spec rounds to the same ticks as i2c.rw"
    (List.for_all (fun c -> mt n20 c.cname = c.min_ticks) wt.constraints);
  check "i2c_ns.rw at 20 ns: same shape as i2c.rw (statement for statement)"
    (Array.length (specialize n20 (Run_as [ "controller" ]))
     = Array.length (specialize wt (Run_as [ "controller" ])));
  let n180 = Rw_parse.program_of_file ~tick_ns:220 "../examples/i2c_ns.rw" in
  let c180 = certify ~issue:1 n180 (Run_as [ "controller" ]) in
  print_certificate ~tick_ns:220 "  i2c_ns.rw on the chip: 220 ns tick (50 MHz), single issue" c180;
  check "Fast-mode spec, including fSCL <= 400 kHz, holds at the chip's tick, in real nanoseconds"
    (List.for_all (fun l -> l.pass && l.guaranteed.lo * 220 >= Option.get l.constr.spec_ns) c180);
  let tight = Rw_parse.program_of_string ~tick_ns:220
      (String.concat "
"
         (List.map (fun l -> if String.length l > 14 && String.sub l 0 14 = "const t_high_t" then "const t_high_tx = 600ns" else l)
            (String.split_on_char '
'
               (let ic = open_in_bin "../examples/i2c_ns.rw" in
                let s = really_input_string ic (in_channel_length ic) in close_in ic; s)))) in
  check "and driving only the 600 ns minimum high time would be too fast: the certificate catches it"
    (not (List.find (fun l -> l.constr.cname = "fSCL") (certify ~issue:1 tight (Run_as [ "controller" ]))).pass);
  check "and no reaction hazards on the chip" (reaction_hazards n180 (Run_as [ "controller" ]) = []
                                                && reaction_hazards n180 (Run_as [ "target" ]) = []);

  print_endline "20. ownership transfers at the granularity the wire contradicted";
  (* message: a lost data bit demotes the role for the rest of the run *)
  let la = ctrl "LA" "10110110" and lb = ctrl "LB" "10100110" in
  ignore (simulate ~wires:I2c.wires ~agents:[ la; lb; target () ] ~ticks:2000 ());
  let lost_at = (List.hd (outcomes la Arbitration_lost)).tick in
  check "message: after losing, the controller supplies nothing (no Match after the loss)"
    (List.for_all (fun e -> e.outcome <> Match || e.tick <= lost_at) la.events);
  (* event: a stretched edge transfers only that edge's time *)
  let sc = ctrl "SC" "10100110" and st3 = target () in
  let hold ~tick = if tick >= 820 && tick < 1000 then [ ("SCL", Strong0) ] else [] in
  ignore (simulate ~wires:I2c.wires ~agents:[ sc; st3 ] ~raw:[ hold ] ~ticks:2500 ());
  let peer_at = (List.hd (outcomes sc Peer_asserted)).tick in
  check "event: after a stretch, the controller still drives the next SCL fall itself"
    (List.exists (fun e -> e.outcome = Match && e.var = "scl_fall" && e.tick > peer_at) sc.events);
  check "event: and keeps its data role (no demotion, ACK still read)"
    (outcomes sc Arbitration_lost = [] && field_value sc "ack" = "0");
  (* symbol: a data edge that never happens is a collision for every transmitter *)
  let od = { (Manchester.frame 8) with
             wires = [ { name = "LINE"; resolution = DominantLow; bias = PullUp } ] } in
  let m1 = make_agent ~name:"M1" od (Run_as [ "tx" ]) ~inputs:[ ("data", bits "10110010") ]
  and m2 = make_agent ~name:"M2" od (Run_as [ "tx" ]) ~inputs:[ ("data", bits "10010010") ] in
  ignore (simulate ~wires:od.wires ~agents:[ m1; m2 ] ~ticks:1500 ());
  check "symbol: both Manchester transmitters report a Collision at the first differing bit"
    (List.for_all
       (fun m -> match outcomes m Collision with [ { var = "data"; bit = 2; _ } ] -> true | _ -> false)
       [ m1; m2 ]);
  check "symbol: neither claims an arbitration win or loss" 
    (outcomes m1 Arbitration_lost = [] && outcomes m2 Arbitration_lost = []);

  print_endline "21. audit regressions (independent of model/RTL agreement)";
  let ps = Rw_parse.program_of_string in
  let rejects f = match f () with exception (Failure _ | Rw_parse.Parse_error _) -> true | _ -> false in
  (* a sampled checksum bit is bound in every role, so a branch on it agrees *)
  let cb = ps "wire W push_pull pull_down crc c[1] poly 1 init 1 from tx lit one = 1 from tx protocol { put W c[0] after gap 5 sample W c[0] if c[0] == 1 { put W one[0] after mark 5 sample W one[0] } }" in
  let tx = make_agent ~issue:1 ~name:"tx" cb (Run_as [ "tx" ]) ~inputs:[]
  and ob = make_agent ~issue:1 ~name:"ob" cb Observe_all ~inputs:[] in
  ignore (simulate ~wires:cb.wires ~agents:[ tx; ob ] ~ticks:40 ());
  check "a checksum bit's sender and its observer both hold the wire's level"
    (field_value tx "c" = "1" && field_value ob "c" = "1");
  check "so a branch on it takes the same path in both: same pc, no mismatch"
    (tx.pc = ob.pc && done_ tx && outcomes ob Mismatch = [] && outcomes tx Mismatch = []);
  (* every role's run leaves the same bound bits: the invariant itself *)
  check "and every bound bit agrees across the two roles"
    (List.for_all (fun f -> field_value tx f = field_value ob f) [ "c"; "one" ]);
  check "a branch on a literal is refused (its owner and observers can disagree)"
    (rejects (fun () -> specialize (ps "wire W push_pull pull_down lit z = 0 from tx protocol { put W z[0] after g 3 sample W z[0] if z[0] == 0 { put W z[0] } }") Observe_all));
  (* values the table cannot hold are refused, not shortened *)
  check "a 70000-tick delay is refused by the compiler (was 65535)"
    (rejects (fun () -> Hw.compile (ps "wire W push_pull pull_down lit x = 1 from tx protocol { after delay 70000 put W x[0] }")));
  check "a 70000-tick deadline is refused (it would have read as unbounded)"
    (rejects (fun () -> Hw.compile (ps "wire W push_pull pull_down time t from tx protocol { edge W -> 1 @t in [1,70000] }")));
  check "inf still compiles to the unbounded sentinel"
    ((Hw.compile (ps "wire W push_pull pull_down time t from tx protocol { edge W -> 1 @t in [1,inf] }")).consts |> Array.mem 0xFFFF);
  check "65534 ticks, the largest finite value, still compiles"
    ((Hw.compile (ps "wire W push_pull pull_down lit x = 1 from tx protocol { after d 65534 put W x[0] }")).consts.(0) = 65534);
  (* inf is its own value: no finite number or expression can become it *)
  let edge_prog w = ps ("wire W push_pull pull_down time t from tx protocol { edge W -> 1 @t in [1," ^ w ^ "] }") in
  check "[1, 1000000] is finite in the model (not inf)"
    (match (specialize (edge_prog "1000000") Observe_all).(0) with
     | IEdge { max_after; _ } -> max_after = 1_000_000 && max_after <> inf | _ -> false);
  check "and refused by the compiler, rather than becoming the unbounded sentinel"
    (rejects (fun () -> Hw.compile (edge_prog "1000000")));
  check "[1, 500000+500000] likewise"
    (rejects (fun () -> Hw.compile (edge_prog "500000+500000")));
  check "a finite time literal of 2 ms at a 1 ns tick is finite, and refused by the compiler"
    (rejects (fun () -> Hw.compile (ps ~tick_ns:1 "const t = 2ms wire W push_pull pull_down lit x = 1 from tx protocol { after d t put W x[0] }")));
  check "arithmetic on inf is a parse error (inf+1, inf-1, 2*inf)"
    (List.for_all (fun w -> rejects (fun () -> edge_prog w)) [ "inf+1"; "inf-1"; "2*inf" ]);
  check "after inf is refused (a delay is finite)"
    (rejects (fun () -> specialize (ps "wire W push_pull pull_down lit x = 1 from tx protocol { after d inf put W x[0] }") Observe_all));
  (* only the outermost repeat is the hardware loop, however deep the nesting *)
  let nest = ps "wire W push_pull pull_down field x[2] from tx protocol { repeat i 2 { repeat i 2 { repeat j 2 { put W x[j] after m 5 sample W x[j] } } } }" in
  let loops = Array.fold_left (fun n w -> if (w lsr 20) land 15 = 9 then n + 1 else n) 0 (Hw.compile nest).words in
  check "repeat i { repeat i { repeat j } }: one LOOP, the inner two unrolled" (loops = 1);
  check "a tick of 0 ns is refused" (rejects (fun () -> ps ~tick_ns:0 "wire W push_pull pull_down lit x = 1 from tx protocol { put W x[0] }"));
  (* inputs that would alias hardware resources *)
  check "a fifth wire is refused (the chip has four)"
    (rejects (fun () -> Hw.compile (ps "wire A push_pull pull_down wire B push_pull pull_down wire C push_pull pull_down wire D push_pull pull_down wire E push_pull pull_down lit x = 1 from tx protocol { put E x[0] }")));
  check "x[1] of a 1-bit field is refused (it would address the next field)"
    (rejects (fun () -> Hw.compile (ps "wire W push_pull pull_down field x[1] from tx field y[1] from tx protocol { put W x[1] }")));
  check "a loop index past the field's width is refused"
    (rejects (fun () -> Hw.compile (ps "wire W push_pull pull_down field x[2] from tx protocol { repeat i 3 { put W x[i] } }")));
  check "a toggle of a checksum bit is refused"
    (rejects (fun () -> Hw.compile (ps "wire W push_pull pull_up field x[1] from tx crc c[4] poly 3 from tx protocol { put W x[0] after a 3 sample W x[0] into c toggle W c[0] @m at 5 in [2, 9] }")));
  check "a name declared twice is refused"
    (rejects (fun () -> Hw.compile (ps "wire W push_pull pull_down field x[2] from tx field x[1] from tx protocol { put W x[0] }")));
  check "an empty window [5, 2] is refused"
    (rejects (fun () -> specialize (ps "wire W push_pull pull_down time t from tx protocol { edge W -> 1 @t in [5,2] }") Observe_all));
  (* zero-count loops: no body in the model, no LOOP in the binary *)
  let z = ps "wire W push_pull pull_down lit x = 1 from tx protocol { repeat i 0 { put W x[0] after mark 5 sample W x[0] } }" in
  check "repeat i 0 compiles to nothing but HALT, and specializes to nothing"
    ((Hw.compile z).words = [| 0 |] && Array.length (specialize z Observe_all) = 0);
  (* an edge past its deadline is late, even if it arrives on that tick *)
  let le = ps "wire W push_pull pull_down time rise from tx protocol { edge W -> 1 @rise in [2,5] }" in
  let lo = make_agent ~issue:1 ~name:"late" le Observe_all ~inputs:[] in
  ignore (simulate ~wires:le.wires ~agents:[ lo ] ~raw:[ (fun ~tick -> [ ("W", if tick >= 6 then Strong1 else Strong0) ]) ] ~ticks:10 ());
  check "an edge at tick 6 for a window [2, 5] is a missed deadline"
    (List.length (outcomes lo Deadline_missed) = 1 && outcomes lo Early_edge = []);
  let ok = make_agent ~issue:1 ~name:"ontime" le Observe_all ~inputs:[] in
  ignore (simulate ~wires:le.wires ~agents:[ ok ] ~raw:[ (fun ~tick -> [ ("W", if tick >= 5 then Strong1 else Strong0) ]) ] ~ticks:10 ());
  check "and one at tick 5 is on time" (outcomes ok Deadline_missed = [] && done_ ok);
  (* the instructions before the first timed event count against it *)
  let hp = ps "wire W push_pull pull_down field x[1] from tx time rise from tx protocol { sample W x[0] sample W x[0] sample W x[0] edge W -> 1 @rise in [1,5] }" in
  check "three samples before an edge whose window opens at 1: a reaction hazard"
    (reaction_hazards hp Observe_all <> []);
  check "and none when the window opens at 3, when the core gets there"
    (reaction_hazards (ps "wire W push_pull pull_down field x[1] from tx time rise from tx protocol { sample W x[0] sample W x[0] sample W x[0] edge W -> 1 @rise in [3,5] }") Observe_all = []);

  print_endline "22. third review regressions";
  (* the instructions before the first put are part of its time *)
  let cp = ps "wire W push_pull pull_down wire Z push_pull pull_down field x[1] from tx lit one = 1 from tx protocol { sample W x[0] sample W x[0] sample W x[0] put W one[0] after t 10 put Z one[0] } constraint \"gap\": change W -> change Z >= 10" in
  let cl = List.hd (certify ~issue:1 cp (Run_as [ "tx" ])) in
  let a = make_agent ~issue:1 ~name:"tx" cp (Run_as [ "tx" ]) ~inputs:[ ("x", bits "0") ] in
  let tr = simulate ~wires:cp.wires ~agents:[ a ] ~ticks:30 () in
  let first w = fst (List.find (fun (_, vs) -> List.assoc_opt w vs = Some L1) tr) in
  let actual = first "Z" - first "W" in
  Printf.printf "  W->Z: simulated %d ticks, certificate guarantees %d\n" actual cl.guaranteed.lo;
  check "the certificate's bound is the simulated separation (8), not 11"
    (cl.guaranteed.lo = actual && actual = 8);
  check "so the 10-tick requirement FAILS, as it does in the model and the RTL" (not cl.pass);
  check "three samples and a put before an edge whose window opens at 1: a reaction hazard"
    (reaction_hazards (ps "wire W push_pull pull_down wire Z push_pull pull_down field x[1] from tx lit one = 1 from tx time rise from rx protocol { sample W x[0] sample W x[0] sample W x[0] put Z one[0] edge W -> 1 @rise in [1,5] }") (Run_as [ "tx" ]) <> []);
  (* numbers *)
  check "4294967296 * 4294967296 is refused (it would wrap to 0)"
    (rejects (fun () -> edge_prog "4294967296 * 4294967296"));
  check "the number max_int is refused (it would read as inf)"
    (rejects (fun () -> edge_prog (string_of_int max_int)));
  check "a literal too large for an integer is a parse error, not a crash"
    (rejects (fun () -> edge_prog "99999999999999999999999"));
  check "if_run W 0 is refused (no samples is no test)"
    (rejects (fun () -> specialize (ps "wire W push_pull pull_down field x[1] from tx protocol { sample W x[0] if_run W 0 { put W x[0] } }") Observe_all));
  (* a maximum written in time units never becomes later than written *)
  let rp = Rw_parse.program_of_string ~tick_ns:220 "const d = 500ns wire W push_pull pull_down time t from tx protocol { edge W -> 1 @t in [d, d + 1us] }" in
  check "at 220 ns a 500 ns minimum rounds up to 3 ticks, a 1500 ns maximum down to 6 (2 + 4)"
    (match (specialize rp Observe_all).(0) with
     | IEdge { min_after; max_after; _ } -> min_after = 3 && max_after = 6 | _ -> false);
  let rp2 = Rw_parse.program_of_string ~tick_ns:220 "wire W push_pull pull_down time t from tx protocol { edge W -> 1 @t in [1, 500ns] }" in
  check "and a written 500 ns deadline is 2 ticks (440 ns), so an edge at 660 ns is late"
    (match (specialize rp2 Observe_all).(0) with IEdge { max_after; _ } -> max_after = 2 | _ -> false);

  if !failures > 0 then (Printf.printf "%d FAILED\n" !failures; exit 1)
  else print_endline "ALL PASS"
