(* Parser for .rw source files. Hand-written: no parser generator needed.

   Names must be declared before use. Macros are token-level: [use m(a, b)]
   splices m's body with each parameter replaced by one argument token. *)
open Relwire

type tok = Id of string | Int of int | Str of string | Sym of string | Eof
type ptok = { t : tok; line : int }

exception Parse_error of int * string

let is_alpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_'
let is_digit c = c >= '0' && c <= '9'

let lex src =
  let n = String.length src in
  let toks = ref [] and line = ref 1 and i = ref 0 in
  let push t = toks := { t; line = !line } :: !toks in
  while !i < n do
    let c = src.[!i] in
    if c = '\n' then (incr line; incr i)
    else if c = ' ' || c = '\t' || c = '\r' then incr i
    else if c = '#' then (while !i < n && src.[!i] <> '\n' do incr i done)
    else if is_alpha c then begin
      let j = ref !i in
      while !j < n && (is_alpha src.[!j] || is_digit src.[!j]) do incr j done;
      push (Id (String.sub src !i (!j - !i)));
      i := !j
    end
    else if c = '0' && !i + 1 < n && src.[!i + 1] = 'x' then begin
      let is_hex c = is_digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') in
      let j = ref (!i + 2) in
      while !j < n && is_hex src.[!j] do incr j done;
      if !j = !i + 2 then raise (Parse_error (!line, "empty hex literal"));
      push (Int (match int_of_string_opt (String.sub src !i (!j - !i)) with
                 | Some v -> v
                 | None -> raise (Parse_error (!line, "number too large"))));
      i := !j
    end
    else if is_digit c then begin
      let j = ref !i in
      while !j < n && (is_digit src.[!j] || src.[!j] = '_') do incr j done;
      push (Int (match int_of_string_opt (String.sub src !i (!j - !i)) with
                 | Some v -> v
                 | None -> raise (Parse_error (!line, "number too large"))));
      i := !j
    end
    else if c = '"' then begin
      let j = ref (!i + 1) in
      while !j < n && src.[!j] <> '"' do incr j done;
      if !j >= n then raise (Parse_error (!line, "unterminated string"));
      push (Str (String.sub src (!i + 1) (!j - !i - 1)));
      i := !j + 1
    end
    else if !i + 1 < n && List.mem (String.sub src !i 2) [ "->"; ">="; "==" ] then begin
      push (Sym (String.sub src !i 2));
      i := !i + 2
    end
    else if String.contains "[](){},@=+-*/:" c then (push (Sym (String.make 1 c)); incr i)
    else if c = '<' then
      raise (Parse_error (!line, "unexpected '<': a constraint is a minimum (>=); --certify prints the guaranteed range"))
    else raise (Parse_error (!line, Printf.sprintf "unexpected character %C" c))
  done;
  push Eof;
  List.rev !toks

type st = {
  mutable toks : ptok list;
  consts : (string, int * int * bool) Hashtbl.t;
  consts_ns : (string, int) Hashtbl.t;  (* constants written with a time unit *)
  tick_ns : int;
  macros : (string, string list * ptok list) Hashtbl.t;
  mutable wires : wire_spec list;
  mutable decls : decl list;
  mutable body : stmt list option;
  mutable constraints : constr list;
  (* round time literals down, not up: while parsing a window's maximum, so a
     deadline is never later than written *)
  mutable down : bool;

}

let cur st = match st.toks with x :: _ -> x | [] -> { t = Eof; line = 0 }
let peek st = (cur st).t
let err st msg = raise (Parse_error ((cur st).line, msg))
let next st = match st.toks with x :: r -> st.toks <- r; x.t | [] -> Eof

let show = function
  | Id s -> s | Int n -> string_of_int n | Str s -> "\"" ^ s ^ "\""
  | Sym s -> s | Eof -> "end of file"

let expect st s =
  match peek st with
  | Sym x when x = s -> ignore (next st)
  | t -> err st (Printf.sprintf "expected '%s', found '%s'" s (show t))

let ident st =
  match peek st with
  | Id x -> ignore (next st); x
  | t -> err st (Printf.sprintf "expected a name, found '%s'" (show t))

let kw st k =
  match peek st with
  | Id x when x = k -> ignore (next st)
  | t -> err st (Printf.sprintf "expected '%s', found '%s'" k (show t))

(* inf is not a number: arithmetic on it is refused, and finite results stay
   far below it, so a finite expression can never become unbounded *)
let arith st op a b =
  if a = Relwire.inf || b = Relwire.inf then err st "inf cannot be used in arithmetic";
  let big = Relwire.max_finite in
  if abs a >= big || abs b >= big then err st "number too large";
  (* operands below 2^40 cannot overflow a sum, and a product is checked
     before it is formed *)
  let r =
    match op with
    | `Add -> a + b
    | `Sub -> a - b
    | `Mul -> if a <> 0 && abs b >= big / abs a then err st "number too large" else a * b
    | `Div -> if b = 0 then err st "division by zero" else a / b
  in
  if abs r >= big then err st "number too large";
  r

(* Evaluate both endpoints together. A subtraction reverses the polarity
   of its right operand. Unitless arithmetic retains integer division. *)
let combine st op (l,h,u) (a,b,v) =
  let f = arith st op in
  match op with
  | `Add -> f l a, f h b, u || v
  | `Sub -> f l b, f h a, u || v
  | `Mul ->
      let corners = [f l a; f l b; f h a; f h b] in
      List.fold_left min max_int corners, List.fold_left max min_int corners, u || v
  | `Div ->
      if v then err st "time-valued divisor is ambiguous";
      if not u then let n = f l a in n,n,false
      else begin
        if a <= 0 then err st "time divisor must be positive";
        let low = f l a and high = f h a in
        low - (if l mod a < 0 then 1 else 0),
        high + (if h mod a > 0 then 1 else 0), true
      end

let rec bounds st =
  let v = ref (term st) in
  let rec loop () =
    match peek st with
    | Sym "+" -> ignore (next st); v := combine st `Add !v (term st); loop ()
    | Sym "-" -> ignore (next st); v := combine st `Sub !v (term st); loop ()
    | _ -> ()
  in
  loop (); !v

and term st =
  let v = ref (atom st) in
  let rec loop () =
    match peek st with
    | Sym "*" -> ignore (next st); v := combine st `Mul !v (atom st); loop ()
    | Sym "/" -> ignore (next st); v := combine st `Div !v (atom st); loop ()
    | _ -> ()
  in
  loop (); !v

(* A literal may carry a time unit; it becomes whole ticks at [st.tick_ns],
   rounded up (a minimum must never shrink). *)
and atom st =
  match peek st with
  | Int n -> (
      ignore (next st);
      match unit_ns st n with
      | Some v -> v / st.tick_ns, v / st.tick_ns + (if v mod st.tick_ns = 0 then 0 else 1), true
      | None -> if n >= Relwire.max_finite then err st "number too large" else (n,n,false))
  | Id "inf" -> ignore (next st); (Relwire.inf,Relwire.inf,false)
  | Id x -> (
      match Hashtbl.find_opt st.consts x with
      | Some v -> ignore (next st); v
      | None -> err st ("unknown constant " ^ x))
  | Sym "(" -> ignore (next st); let v = bounds st in expect st ")"; v
  | t -> err st (Printf.sprintf "expected a number, found '%s'" (show t))

and unit_ns st n =
  match peek st with
  | Id ("ns" | "us" | "ms") when n >= Relwire.max_finite -> err st "number too large"
  | Id "ns" -> ignore (next st); Some n
  | Id "us" -> ignore (next st); Some (n * 1000)
  | Id "ms" -> ignore (next st); Some (n * 1_000_000)
  | _ -> None

let expr st =
  let lo,hi,_ = bounds st in if st.down then lo else hi

(* The requirement in ns, when the expression is one literal or constant
   written with a time unit. *)
let spec_of st =
  match st.toks with
  | { t = Int _; _ } :: { t = Id _; _ } :: {t=Sym ("+"|"-"|"*"|"/");_} :: _ -> None
  | { t = Int n; _ } :: { t = Id "ms"; _ } :: _ -> Some (n * 1_000_000)
  | { t = Int n; _ } :: { t = Id "ns"; _ } :: _ -> Some n
  | { t = Int n; _ } :: { t = Id "us"; _ } :: _ -> Some (n * 1000)
  | { t = Id x; _ } :: rest when Hashtbl.mem st.consts_ns x -> (
      match rest with
      | { t = Sym ("+" | "-" | "*" | "/"); _ } :: _ -> None
      | _ -> Some (Hashtbl.find st.consts_ns x))
  | _ -> None

let level st =
  match peek st with
  | Int 0 -> ignore (next st); L0
  | Int 1 -> ignore (next st); L1
  | t -> err st (Printf.sprintf "expected 0 or 1, found '%s'" (show t))

let declared_field st name =
  List.exists
    (function
      | Field { name = n; _ } | Lit { name = n; _ } | Derived { name = n; _ } | Crc { name = n; _ } ->
          n = name
      | _ -> false)
    st.decls

let declared_time st name =
  List.exists (function Time { name = n; _ } -> n = name | _ -> false) st.decls

let wire_ref st =
  let w = ident st in
  if not (List.exists (fun s -> s.name = w) st.wires) then err st ("undeclared wire " ^ w);
  w

let bit_ref st scope =
  let f = ident st in
  if not (declared_field st f) then err st ("undeclared field " ^ f);
  expect st "[";
  let idx =
    match peek st with
    | Id x when List.mem x scope -> ignore (next st); Loop x
    | _ -> Const (expr st)
  in
  expect st "]";
  (f, idx)

(* A time variable bound by an edge must be declared; After marks are not
   variables, so their names are free. *)
let time_ref st =
  expect st "@";
  let t = ident st in
  if not (declared_time st t) then err st ("undeclared time " ^ t);
  t

let window st =
  kw st "in"; expect st "[";
  let a = expr st in
  expect st ",";
  st.down <- true;
  let b = Fun.protect ~finally:(fun () -> st.down <- false) (fun () -> expr st) in
  expect st "]"; (a, b)

let rec block st scope =
  expect st "{";
  let rec go acc =
    match peek st with
    | Sym "}" -> ignore (next st); List.rev acc
    | _ -> go (List.rev_append (stmt st scope) acc)
  in
  go []

and stmt st scope =
  match peek st with
  | Id "edge" ->
      ignore (next st);
      let wire = wire_ref st in
      expect st "->";
      let level = level st in
      let time = time_ref st in
      let min_after, max_after = window st in
      [ Edge { wire; level; time; min_after; max_after } ]
  | Id ("put" | "put_not" | "sample" as k) ->
      ignore (next st);
      let wire = wire_ref st in
      let field, idx = bit_ref st scope in
      [ (match k with
         | "put" -> Put { wire; field; idx }
         | "put_not" -> Put_not { wire; field; idx }
         | _ when peek st = Id "into" ->
             ignore (next st);
             Sample_into { wire; field; idx; crc = ident st }
         | _ -> Sample { wire; field; idx }) ]
  | Id "after" ->
      ignore (next st);
      let time = ident st in
      (match peek st with
       | Id x when x <> "inf" && not (Hashtbl.mem st.consts x) ->
           err st (Printf.sprintf "expected a time, found '%s' (write: after LABEL TIME)" x)
       | _ -> ());
      [ After { time; ticks = expr st } ]
  | Id "toggle" ->
      ignore (next st);
      let wire = wire_ref st in
      let field, idx = bit_ref st scope in
      expect st "@";
      let time = ident st in
      kw st "at";
      let nominal = expr st in
      let min_after, max_after = window st in
      [ Toggle { wire; field; idx; time; nominal; min_after; max_after } ]
  | Id "if_run" ->
      ignore (next st);
      let wire = wire_ref st in
      let n = expr st in
      let set =
        match peek st with
        | Id "set" ->
            ignore (next st);
            let f = ident st in
            if not (declared_field st f) then err st ("undeclared field " ^ f);
            Some f
        | _ -> None
      in
      [ If_run { wire; n; set; body = block st scope } ]
  | Id "if" ->
      ignore (next st);
      let field, idx = bit_ref st scope in
      expect st "==";
      let level = level st in
      let then_ = block st scope in
      let else_ =
        match peek st with
        | Id "else" -> ignore (next st); block st scope
        | _ -> []
      in
      [ If_bit { field; idx; level; then_; else_ } ]
  | Id "repeat" ->
      ignore (next st);
      let var = ident st in
      let count = expr st in
      [ Repeat { var; count; body = block st (var :: scope) } ]
  | Id "use" ->
      ignore (next st);
      let m = ident st in
      let params, body =
        match Hashtbl.find_opt st.macros m with
        | Some x -> x
        | None -> err st ("unknown macro " ^ m)
      in
      expect st "(";
      let rec args acc =
        let a = cur st in
        ignore (next st);
        match peek st with
        | Sym "," -> ignore (next st); args (a :: acc)
        | Sym ")" -> ignore (next st); List.rev (a :: acc)
        | t -> err st (Printf.sprintf "expected ',' or ')', found '%s'" (show t))
      in
      let args = if peek st = Sym ")" then (ignore (next st); []) else args [] in
      if List.length args <> List.length params then
        err st (Printf.sprintf "macro %s takes %d arguments" m (List.length params));
      let subst = List.combine params args in
      let line = (cur st).line in
      let expanded =
        List.map
          (fun p ->
            match p.t with
            | Id x when List.mem_assoc x subst -> { (List.assoc x subst) with line }
            | _ -> { p with line })
          body
      in
      (* Re-parse the spliced tokens as a block in the current scope. *)
      st.toks <- { t = Sym "{"; line } :: expanded @ ({ t = Sym "}"; line } :: st.toks);
      block st scope
  | t -> err st (Printf.sprintf "expected a statement, found '%s'" (show t))

let endpoint st =
  match peek st with
  | Id "change" -> ignore (next st); Change (wire_ref st)
  | Id x ->
      ignore (next st);
      let rec marks = function
        | After { time; _ } | Toggle { time; _ } -> time = x
        | Repeat { body; _ } | If_run { body; _ } -> List.exists marks body
        | If_bit { then_; else_; _ } -> List.exists marks (then_ @ else_)
        | _ -> false
      in
      let is_mark = match st.body with Some b -> List.exists marks b | None -> false in
      if not (declared_time st x || is_mark) then err st ("undeclared time " ^ x);
      At x
  | t -> err st (Printf.sprintf "expected an event, found '%s'" (show t))

let top st =
  match peek st with
  | Id "const" ->
      ignore (next st);
      let x = ident st in
      expect st "=";
      let spec = spec_of st in
      let value = bounds st in
      Hashtbl.remove st.consts_ns x;
      Option.iter (Hashtbl.replace st.consts_ns x) spec;
      Hashtbl.replace st.consts x value
  | Id "wire" ->
      ignore (next st);
      let name = ident st in
      let resolution =
        match ident st with
        | "push_pull" -> PushPull
        | "dominant_low" -> DominantLow
        | "dominant_high" -> DominantHigh
        | r -> err st ("unknown resolution " ^ r)
      in
      let bias =
        match ident st with
        | "pull_up" -> PullUp
        | "pull_down" -> PullDown
        | "floating" -> Floating
        | b -> err st ("unknown bias " ^ b)
      in
      st.wires <- st.wires @ [ { name; resolution; bias } ]
  | Id "field" ->
      ignore (next st);
      let name = ident st in
      expect st "[";
      let width = expr st in
      expect st "]";
      kw st "from";
      st.decls <- st.decls @ [ Field { name; width; owner = ident st } ]
  | Id "lit" ->
      ignore (next st);
      let name = ident st in
      expect st "=";
      let value = level st in
      kw st "from";
      st.decls <- st.decls @ [ Lit { name; value; owner = ident st } ]
  | Id "derived" ->
      ignore (next st);
      let name = ident st in
      kw st "from";
      st.decls <- st.decls @ [ Derived { name; owner = ident st } ]
  | Id "crc" ->
      (* crc NAME[width] poly P [init V] [invert] from ROLE: P without its
         x^width term, V the register's start value, invert to send it
         complemented *)
      ignore (next st);
      let name = ident st in
      expect st "[";
      let width = expr st in
      expect st "]";
      kw st "poly";
      let poly = expr st in
      let init = if peek st = Id "init" then (ignore (next st); expr st) else 0 in
      let inv = if peek st = Id "invert" then (ignore (next st); true) else false in
      kw st "from";
      st.decls <- st.decls @ [ Crc { name; width; poly; init; inv; owner = ident st } ]
  | Id "time" ->
      ignore (next st);
      let rec names acc =
        let n = ident st in
        if peek st = Sym "," then (ignore (next st); names (n :: acc)) else List.rev (n :: acc)
      in
      let ns = names [] in
      kw st "from";
      let owner = ident st in
      st.decls <- st.decls @ List.map (fun name -> Time { name; owner }) ns
  | Id "macro" ->
      ignore (next st);
      let m = ident st in
      expect st "(";
      let rec params acc =
        match peek st with
        | Sym ")" -> ignore (next st); List.rev acc
        | Sym "," -> ignore (next st); params acc
        | _ -> params (ident st :: acc)
      in
      let ps = params [] in
      expect st "{";
      let rec grab depth acc =
        match st.toks with
        | { t = Sym "}"; _ } :: r when depth = 0 -> st.toks <- r; List.rev acc
        | ({ t = Sym "}"; _ } as x) :: r -> st.toks <- r; grab (depth - 1) (x :: acc)
        | ({ t = Sym "{"; _ } as x) :: r -> st.toks <- r; grab (depth + 1) (x :: acc)
        | { t = Eof; _ } :: _ | [] -> err st "unterminated macro"
        | x :: r -> st.toks <- r; grab depth (x :: acc)
      in
      Hashtbl.replace st.macros m (ps, grab 0 [])
  | Id "protocol" ->
      ignore (next st);
      if st.body <> None then err st "second protocol block";
      st.body <- Some (block st [])
  | Id "constraint" ->
      ignore (next st);
      let cname = match next st with Str s -> s | _ -> err st "expected a quoted name" in
      expect st ":";
      let from_ = endpoint st in
      expect st "->";
      let to_ = endpoint st in
      expect st ">=";
      let spec_ns = spec_of st in
      st.constraints <- st.constraints @ [ { cname; from_; to_; min_ticks = expr st; spec_ns } ]
  | t -> err st (Printf.sprintf "expected a declaration, found '%s'" (show t))

let program_of_string ?(tick_ns = 20) src =
  if tick_ns <= 0 then raise (Parse_error (0, Printf.sprintf "tick of %d ns: it must be positive" tick_ns));
  let st = { toks = lex src; consts = Hashtbl.create 8; consts_ns = Hashtbl.create 8; tick_ns;
             down = false;
             macros = Hashtbl.create 8;
             wires = []; decls = []; body = None; constraints = [] } in
  while peek st <> Eof do top st done;
  match st.body with
  | None -> raise (Parse_error (0, "no protocol block"))
  | Some body -> { wires = st.wires; decls = st.decls; body; constraints = st.constraints }

let program_of_file ?tick_ns path =
  let ic = open_in_bin path in
  let src = really_input_string ic (in_channel_length ic) in
  close_in ic;
  program_of_string ?tick_ns src

let roles (prog : Relwire.program) =
  List.sort_uniq compare
    (List.map
       (function
         | Field { owner; _ } | Time { owner; _ } | Lit { owner; _ } | Derived { owner; _ }
         | Crc { owner; _ } -> owner)
       prog.decls)
