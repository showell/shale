(* ocaml-ast prints an OCaml file's syntax tree, as OCaml's own parser
   (compiler-libs' Parse, the compiler's) sees it, one fact a line for a
   program: Shale's `ocaml_tree` reads it. The paths come on stdin, one a
   line; the one argument is --flat. A path ending in .mli is read as an
   interface, any other as an implementation.

   The format is roc-ast's --flat (FORMAT.md in github.com/showell/roc-ast),
   so one reader in Shale's host takes roc-ast's, go-ast's and this. The first
   line says the format and whose parser: `ocaml-ast flat 1 <ocaml version>`;
   a change a reader must know of is a new number. Then, for each path,
   `== <path>` and its nodes:

     n<TAB>parent<TAB>kind<TAB>line<TAB>col<TAB>end_line<TAB>end_col
     a<TAB>node<TAB>name<TAB>value

   Nodes are numbered from 1 in each file, a node before its children, the
   children in the order compiler-libs' Ast_iterator visits them, which is
   source order. Node 1 is the file's, `structure` or `signature`, with
   parent 0 and no span (0s). A kind is the parsetree's constructor name
   (`Pstr_value`, `Pexp_apply`, `Ppat_var`), or the record's type name for
   a node that is a record (`value_binding`, `type_declaration`,
   `module_binding`, `attribute`). Lines and columns count from 1, columns
   in bytes, and the end is exclusive. A value escapes `\\`, tab, newline
   and carriage return as `\\\\`, `\\t`, `\\n`, `\\r`.

   The attributes are the node's own scalars:
   - `name`: an identifier as written, a path's parts joined by `.`
     (`Pexp_ident`, `Pexp_construct`, `Ptyp_constr`, `Pmod_ident`, a
     field, a variable or alias pattern, a type variable), or a declaration's
     own name (a type, a constructor, a label, a module, a value
     description, an attribute);
   - `value` and `lit`: a constant's text as written and its kind,
     `integer`, `char`, `string` or `float` (an integer's or float's
     suffix stays in its text);
   - `rec`: `true` on a `Pstr_value` or `Pexp_let` that is `let rec`;
   - `fields`: a `Pexp_record`'s or `Ppat_record`'s labels as written, in
     order, joined by `,` (their expressions and patterns are its children,
     in the same order).

   Left out for now, since no reader needs them yet: an argument's label in
   `Pexp_apply` and `Pexp_fun`, and the classes' nodes' own kinds (their
   expressions and types are in the tree, under the nearest node above).

   A file that does not parse is no tree: ocaml-ast prints every tree
   before it, then `<path>: parse problem at L:C: <why>` on stderr, the
   parser's message on one line, and exits 1. A file it cannot read is the same. *)

open Parsetree

let flat_format = 1

let escaped s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '\\' -> Buffer.add_string b "\\\\"
      | '\t' -> Buffer.add_string b "\\t"
      | '\n' -> Buffer.add_string b "\\n"
      | '\r' -> Buffer.add_string b "\\r"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let rec ident = function
  | Longident.Lident s -> s
  | Longident.Ldot (p, s) -> ident p ^ "." ^ s
  | Longident.Lapply (f, x) -> ident f ^ "(" ^ ident x ^ ")"

let constant = function
  | Pconst_integer (s, suffix) -> ("integer", s ^ Option.fold ~none:"" ~some:(String.make 1) suffix)
  | Pconst_char c -> ("char", String.make 1 c)
  | Pconst_string (s, _, _) -> ("string", s)
  | Pconst_float (s, suffix) -> ("float", s ^ Option.fold ~none:"" ~some:(String.make 1) suffix)

let expression_kind = function
  | Pexp_ident _ -> "Pexp_ident" | Pexp_constant _ -> "Pexp_constant" | Pexp_let _ -> "Pexp_let"
  | Pexp_function _ -> "Pexp_function" | Pexp_fun _ -> "Pexp_fun" | Pexp_apply _ -> "Pexp_apply"
  | Pexp_match _ -> "Pexp_match" | Pexp_try _ -> "Pexp_try" | Pexp_tuple _ -> "Pexp_tuple"
  | Pexp_construct _ -> "Pexp_construct" | Pexp_variant _ -> "Pexp_variant" | Pexp_record _ -> "Pexp_record"
  | Pexp_field _ -> "Pexp_field" | Pexp_setfield _ -> "Pexp_setfield" | Pexp_array _ -> "Pexp_array"
  | Pexp_ifthenelse _ -> "Pexp_ifthenelse" | Pexp_sequence _ -> "Pexp_sequence" | Pexp_while _ -> "Pexp_while"
  | Pexp_for _ -> "Pexp_for" | Pexp_constraint _ -> "Pexp_constraint" | Pexp_coerce _ -> "Pexp_coerce"
  | Pexp_send _ -> "Pexp_send" | Pexp_new _ -> "Pexp_new" | Pexp_setinstvar _ -> "Pexp_setinstvar"
  | Pexp_override _ -> "Pexp_override" | Pexp_letmodule _ -> "Pexp_letmodule" | Pexp_letexception _ -> "Pexp_letexception"
  | Pexp_assert _ -> "Pexp_assert" | Pexp_lazy _ -> "Pexp_lazy" | Pexp_poly _ -> "Pexp_poly"
  | Pexp_object _ -> "Pexp_object" | Pexp_newtype _ -> "Pexp_newtype" | Pexp_pack _ -> "Pexp_pack"
  | Pexp_open _ -> "Pexp_open" | Pexp_letop _ -> "Pexp_letop" | Pexp_extension _ -> "Pexp_extension"
  | Pexp_unreachable -> "Pexp_unreachable"

let pattern_kind = function
  | Ppat_any -> "Ppat_any" | Ppat_var _ -> "Ppat_var" | Ppat_alias _ -> "Ppat_alias" | Ppat_constant _ -> "Ppat_constant"
  | Ppat_interval _ -> "Ppat_interval" | Ppat_tuple _ -> "Ppat_tuple" | Ppat_construct _ -> "Ppat_construct"
  | Ppat_variant _ -> "Ppat_variant" | Ppat_record _ -> "Ppat_record" | Ppat_array _ -> "Ppat_array"
  | Ppat_or _ -> "Ppat_or" | Ppat_constraint _ -> "Ppat_constraint" | Ppat_type _ -> "Ppat_type"
  | Ppat_lazy _ -> "Ppat_lazy" | Ppat_unpack _ -> "Ppat_unpack" | Ppat_exception _ -> "Ppat_exception"
  | Ppat_extension _ -> "Ppat_extension" | Ppat_open _ -> "Ppat_open"

let core_type_kind = function
  | Ptyp_any -> "Ptyp_any" | Ptyp_var _ -> "Ptyp_var" | Ptyp_arrow _ -> "Ptyp_arrow" | Ptyp_tuple _ -> "Ptyp_tuple"
  | Ptyp_constr _ -> "Ptyp_constr" | Ptyp_object _ -> "Ptyp_object" | Ptyp_class _ -> "Ptyp_class"
  | Ptyp_alias _ -> "Ptyp_alias" | Ptyp_variant _ -> "Ptyp_variant" | Ptyp_poly _ -> "Ptyp_poly"
  | Ptyp_package _ -> "Ptyp_package" | Ptyp_extension _ -> "Ptyp_extension"

let structure_item_kind = function
  | Pstr_eval _ -> "Pstr_eval" | Pstr_value _ -> "Pstr_value" | Pstr_primitive _ -> "Pstr_primitive"
  | Pstr_type _ -> "Pstr_type" | Pstr_typext _ -> "Pstr_typext" | Pstr_exception _ -> "Pstr_exception"
  | Pstr_module _ -> "Pstr_module" | Pstr_recmodule _ -> "Pstr_recmodule" | Pstr_modtype _ -> "Pstr_modtype"
  | Pstr_open _ -> "Pstr_open" | Pstr_class _ -> "Pstr_class" | Pstr_class_type _ -> "Pstr_class_type"
  | Pstr_include _ -> "Pstr_include" | Pstr_attribute _ -> "Pstr_attribute" | Pstr_extension _ -> "Pstr_extension"

let signature_item_kind = function
  | Psig_value _ -> "Psig_value" | Psig_type _ -> "Psig_type" | Psig_typesubst _ -> "Psig_typesubst"
  | Psig_typext _ -> "Psig_typext" | Psig_exception _ -> "Psig_exception" | Psig_module _ -> "Psig_module"
  | Psig_modsubst _ -> "Psig_modsubst" | Psig_recmodule _ -> "Psig_recmodule" | Psig_modtype _ -> "Psig_modtype"
  | Psig_modtypesubst _ -> "Psig_modtypesubst" | Psig_open _ -> "Psig_open" | Psig_include _ -> "Psig_include"
  | Psig_class _ -> "Psig_class" | Psig_class_type _ -> "Psig_class_type" | Psig_attribute _ -> "Psig_attribute"
  | Psig_extension _ -> "Psig_extension"

let module_expr_kind = function
  | Pmod_ident _ -> "Pmod_ident" | Pmod_structure _ -> "Pmod_structure" | Pmod_functor _ -> "Pmod_functor"
  | Pmod_apply _ -> "Pmod_apply" | Pmod_constraint _ -> "Pmod_constraint" | Pmod_unpack _ -> "Pmod_unpack"
  | Pmod_extension _ -> "Pmod_extension"

let module_type_kind = function
  | Pmty_ident _ -> "Pmty_ident" | Pmty_signature _ -> "Pmty_signature" | Pmty_functor _ -> "Pmty_functor"
  | Pmty_with _ -> "Pmty_with" | Pmty_typeof _ -> "Pmty_typeof" | Pmty_extension _ -> "Pmty_extension"
  | Pmty_alias _ -> "Pmty_alias"

type writer = { out : Buffer.t; mutable count : int; mutable parents : int list }

let attr w at name value = Printf.bprintf w.out "a\t%d\t%s\t%s\n" at name (escaped value)

let node w kind (loc : Location.t) =
  w.count <- w.count + 1;
  let me = w.count in
  let parent = match w.parents with p :: _ -> p | [] -> 0 in
  let s = loc.loc_start and e = loc.loc_end in
  if loc = Location.none then Printf.bprintf w.out "n\t%d\t%s\t0\t0\t0\t0\n" parent kind
  else
    Printf.bprintf w.out "n\t%d\t%s\t%d\t%d\t%d\t%d\n" parent kind s.pos_lnum (s.pos_cnum - s.pos_bol + 1) e.pos_lnum
      (e.pos_cnum - e.pos_bol + 1);
  me

let within w me visit =
  w.parents <- me :: w.parents;
  visit ();
  w.parents <- List.tl w.parents

let iterator w =
  let d = Ast_iterator.default_iterator in
  let named kind loc name visit =
    let me = node w kind loc in
    Option.iter (attr w me "name") name;
    within w me visit
  in
  let constant_attrs me c =
    let lit, value = constant c in
    attr w me "value" value;
    attr w me "lit" lit
  in
  {
    d with
    structure_item =
      (fun it item ->
        let me = node w (structure_item_kind item.pstr_desc) item.pstr_loc in
        (match item.pstr_desc with Pstr_value (Asttypes.Recursive, _) -> attr w me "rec" "true" | _ -> ());
        within w me (fun () -> d.structure_item it item));
    signature_item =
      (fun it item -> named (signature_item_kind item.psig_desc) item.psig_loc None (fun () -> d.signature_item it item));
    expr =
      (fun it e ->
        let me = node w (expression_kind e.pexp_desc) e.pexp_loc in
        (match e.pexp_desc with
        | Pexp_ident l | Pexp_construct (l, _) | Pexp_field (_, l) | Pexp_setfield (_, l, _) | Pexp_new l ->
            attr w me "name" (ident l.txt)
        | Pexp_constant c -> constant_attrs me c
        | Pexp_let (Asttypes.Recursive, _, _) -> attr w me "rec" "true"
        | Pexp_send (_, m) -> attr w me "name" m.txt
        | Pexp_record (fields, _) -> attr w me "fields" (String.concat "," (List.map (fun (l, _) -> ident l.Location.txt) fields))
        | _ -> ());
        within w me (fun () -> d.expr it e));
    pat =
      (fun it p ->
        let me = node w (pattern_kind p.ppat_desc) p.ppat_loc in
        (match p.ppat_desc with
        | Ppat_var s | Ppat_alias (_, s) -> attr w me "name" s.txt
        | Ppat_construct (l, _) | Ppat_type l -> attr w me "name" (ident l.txt)
        | Ppat_constant c -> constant_attrs me c
        | Ppat_record (fields, _) -> attr w me "fields" (String.concat "," (List.map (fun (l, _) -> ident l.Location.txt) fields))
        | _ -> ());
        within w me (fun () -> d.pat it p));
    typ =
      (fun it t ->
        let me = node w (core_type_kind t.ptyp_desc) t.ptyp_loc in
        (match t.ptyp_desc with
        | Ptyp_var s -> attr w me "name" s
        | Ptyp_constr (l, _) | Ptyp_class (l, _) -> attr w me "name" (ident l.txt)
        | _ -> ());
        within w me (fun () -> d.typ it t));
    module_expr =
      (fun it m ->
        let me = node w (module_expr_kind m.pmod_desc) m.pmod_loc in
        (match m.pmod_desc with Pmod_ident l -> attr w me "name" (ident l.txt) | _ -> ());
        within w me (fun () -> d.module_expr it m));
    module_type =
      (fun it m ->
        let me = node w (module_type_kind m.pmty_desc) m.pmty_loc in
        (match m.pmty_desc with Pmty_ident l | Pmty_alias l -> attr w me "name" (ident l.txt) | _ -> ());
        within w me (fun () -> d.module_type it m));
    value_binding = (fun it b -> named "value_binding" b.pvb_loc None (fun () -> d.value_binding it b));
    value_description =
      (fun it v -> named "value_description" v.pval_loc (Some v.pval_name.txt) (fun () -> d.value_description it v));
    type_declaration =
      (fun it t -> named "type_declaration" t.ptype_loc (Some t.ptype_name.txt) (fun () -> d.type_declaration it t));
    constructor_declaration =
      (fun it c -> named "constructor_declaration" c.pcd_loc (Some c.pcd_name.txt) (fun () -> d.constructor_declaration it c));
    label_declaration =
      (fun it l -> named "label_declaration" l.pld_loc (Some l.pld_name.txt) (fun () -> d.label_declaration it l));
    extension_constructor =
      (fun it x -> named "extension_constructor" x.pext_loc (Some x.pext_name.txt) (fun () -> d.extension_constructor it x));
    module_binding =
      (fun it m -> named "module_binding" m.pmb_loc m.pmb_name.txt (fun () -> d.module_binding it m));
    module_declaration =
      (fun it m -> named "module_declaration" m.pmd_loc m.pmd_name.txt (fun () -> d.module_declaration it m));
    module_type_declaration =
      (fun it m -> named "module_type_declaration" m.pmtd_loc (Some m.pmtd_name.txt) (fun () -> d.module_type_declaration it m));
    attribute = (fun it a -> named "attribute" a.attr_loc (Some a.attr_name.txt) (fun () -> d.attribute it a));
  }

let one_line s = String.concat " " (List.filter (fun p -> p <> "") (String.split_on_char '\n' s))

let why exn =
  match Location.error_of_exn exn with
  | Some (`Ok { Location.main = { loc; txt }; _ }) ->
      let s = loc.loc_start in
      Printf.sprintf "parse problem at %d:%d: %s" s.pos_lnum (s.pos_cnum - s.pos_bol + 1) (one_line (Format.asprintf "%t" txt))
  | Some `Already_displayed | None -> one_line (Printexc.to_string exn)

let tree path =
  let w = { out = Buffer.create 65536; count = 0; parents = [] } in
  let source = In_channel.with_open_bin path In_channel.input_all in
  let lexbuf = Lexing.from_string source in
  Location.input_name := path;
  Lexing.set_filename lexbuf path;
  let it = iterator w in
  if Filename.check_suffix path ".mli" then (
    let items = Parse.interface lexbuf in
    let root = node w "signature" Location.none in
    within w root (fun () -> it.signature it items))
  else (
    let items = Parse.implementation lexbuf in
    let root = node w "structure" Location.none in
    within w root (fun () -> it.structure it items));
  w.out

let () =
  match Sys.argv with
  | [| _; "--flat" |] ->
      Printf.printf "ocaml-ast flat %d %s\n" flat_format Sys.ocaml_version;
      let rec each () =
        match In_channel.input_line stdin with
        | None -> ()
        | Some "" -> each ()
        | Some path -> (
            match tree path with
            | out ->
                Printf.printf "== %s\n" path;
                print_string (Buffer.contents out);
                each ()
            | exception exn ->
                flush stdout;
                Printf.eprintf "%s: %s\n" path (why exn);
                exit 1)
      in
      each ();
      flush stdout
  | _ ->
      prerr_string "usage: ocaml-ast --flat < paths\n";
      exit 2
