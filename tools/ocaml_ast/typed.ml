(* ocaml-ast --types prints the types dune's .cmt files hold (the typed
   tree, compiler-libs' Typedtree, read by Cmt_format), one fact a line, so
   a reader of ocaml-ast --flat's syntax tree can look a node's type up by
   its span instead of guessing it from names.

   Each line on stdin is a .cmt, its source and the build folder it was
   built in, `<cmt><TAB><source><TAB><build>` (dune's `_build/default`:
   dune writes it into the .cmt as `/workspace_root`, so the reader
   says where it is, to find the .cmi files the types name). The
   first line out says the format and the OCaml whose typed tree it is:
   `ocaml-ast types 1 <ocaml version>`. Then, for each line, `== <source>`,
   `u<TAB><unit>` (the compilation unit's name, `Lower`), and its facts,
   in the order Tast_iterator visits them (a node before its children):

     e<TAB>kind<TAB>line<TAB>col<TAB>end_line<TAB>end_col<TAB>type
     p<TAB>kind<TAB>line<TAB>col<TAB>end_line<TAB>end_col<TAB>type<TAB>head
     v<TAB>line<TAB>col<TAB>end_line<TAB>end_col<TAB>path<TAB>file<TAB>decl_line

   `e` is an expression and `p` a pattern, its kind the typed tree's
   constructor past `Texp_` or `Tpat_` (`ident`, `apply`, `construct`,
   `or`), since several typed nodes may share one span (the typer's
   wrappers around a node as written: an argument eta-expanded to drop its
   optional parameters is a `function` holding an `apply` of the
   `ident`, all at the ident's span), with its type as the compiler
   prints it, on one line, its abbreviations expanded (`Int64.t list` is
   `int64 list`) and its paths canonical: a unit's own top-level types and
   modules prefixed with its name (`Lower.local` in lower.ml as anywhere),
   and so are the types and modules of its modules, inside them as
   outside (`X86.Allocation.t` inside `module Allocation`'s struct), so
   one type prints one way; a locally abstract type may print with the
   compiler's stamp (`k/69`), which an unrelated edit can change. A type
   inside a functor's body or a local module (`let module`) keeps the name
   the typer gives it there, and one whose .cmi isn't on a file's load path (a
   dependency's dependency) can't be expanded from that file, so it may
   print another way there. A pattern's head is its type's head
   constructor's canonical path (`option`, `Lower.local`), or `-` for a
   tuple, an arrow or a variable. `v` is an identifier naming a value: its path
   as the typer resolved it, and the file and line of the value's
   declaration, so `Slots.find` of a `Map.Make (Int)` is declared in
   map.mli wherever it is named and however it is spelled. Spans are the
   parse tree's, as ocaml-ast --flat prints them: lines and columns count
   from 1, columns in bytes, the end exclusive; several facts may share one
   span. A value escapes as --flat's do.

   A .cmt that is not this source's typed tree now is refused: one that
   can't be read or holds no implementation, one whose source has another
   name (a preprocessed source's `x.pp.ml` too), one built from other text
   than the source holds now (its digest differs), or beside an interface
   (.mli) whose .cmti was, and one typed against a .cmi on its load path
   that has changed since, so a type is never read off a stale build. ocaml-ast prints the
   pairs before it, then `<source>: <why>` on stderr, and exits 1. *)

open Typedtree

let types_format = 1

exception Refused_env of string

let one_line s = String.concat " " (List.filter (fun p -> p <> "") (String.split_on_char '\n' s))

let span (loc : Location.t) =
  let s = loc.loc_start and e = loc.loc_end in
  Printf.sprintf "%d\t%d\t%d\t%d" s.pos_lnum (s.pos_cnum - s.pos_bol + 1) e.pos_lnum (e.pos_cnum - e.pos_bol + 1)

let declared (loc : Location.t) =
  if loc = Location.none then "-\t0"
  else Printf.sprintf "%s\t%d" (Escape.escaped loc.loc_start.pos_fname) loc.loc_start.pos_lnum

(* A unit's own top-level types and modules, which its paths name bare
   (`local` in lower.ml): prefixed with the unit's name, a path reads as
   any other file reads it (`Lower.local`), so one type prints one way. *)
type unit_names = { modname : string; tops : Ident.t list; nested : (Ident.t * Path.t) list }

let rec canonical u (p : Path.t) : Path.t =
  match p with
  | Pident id when List.exists (Ident.same id) u.tops -> Pdot (Pident (Ident.create_persistent u.modname), Ident.name id)
  | Pdot (q, s) -> Pdot (canonical u q, s)
  | Papply (f, x) -> Papply (canonical u f, canonical u x)
  | Pident id -> ( match List.find_opt (fun (i, _) -> Ident.same i id) u.nested with Some (_, full) -> full | None -> p)

(* The types and modules declared in a unit's modules, at any depth of
   structures (through a signature sealing one), each with its full path
   from the unit (`X86.Allocation.t` for the `t` inside `module
   Allocation : sig ... end = struct type t = ... end`), so a type reads
   one way inside its module as outside it. A functor's body and a local
   module (`let module`) are not walked. *)
let rec nested_names prefix (str : structure) =
  List.concat_map
    (fun item ->
      match item.str_desc with
      | Tstr_type (_, decls) -> List.map (fun (d : type_declaration) -> (d.typ_id, Path.Pdot (prefix, Ident.name d.typ_id))) decls
      | Tstr_module mb -> module_names prefix mb
      | Tstr_recmodule mbs -> List.concat_map (module_names prefix) mbs
      | _ -> [])
    str.str_items

and module_names prefix (mb : module_binding) =
  match mb.mb_id with
  | None -> []
  | Some id -> (
      let here = Path.Pdot (prefix, Ident.name id) in
      (id, here) :: (match structure_of mb.mb_expr with Some s -> nested_names here s | None -> []))

and structure_of (me : module_expr) =
  match me.mod_desc with Tmod_structure s -> Some s | Tmod_constraint (me, _, _, _) -> structure_of me | _ -> None

let type_path u env p = canonical u (Env.normalize_type_path None env p)

(* A type with its abbreviations expanded in the environment it was typed
   in, through its arguments, tuples and arrows (`Int64.t list` is `int64
   list`), and its paths canonical; at most 400 nodes rebuilt, so a large
   or cyclic type ends. Objects, polymorphic variants and packages print as
   the typer left them. *)
let expanded u env ty =
  let budget = ref 400 in
  let rec go ty =
    let ty = Ctype.full_expand ~may_forget_scope:true env ty in
    if !budget <= 0 then ty
    else (
      decr budget;
      match Types.get_desc ty with
      | Tconstr (p, args, _) -> Btype.newgenty (Tconstr (type_path u env p, List.map go args, ref Types.Mnil))
      | Ttuple parts -> Btype.newgenty (Ttuple (List.map go parts))
      | Tarrow (l, a, b, c) -> Btype.newgenty (Tarrow (l, go a, go b, c))
      | _ -> ty)
  in
  go ty

let rebuilt env =
  try Envaux.env_of_only_summary env with Envaux.Error e -> raise (Refused_env (one_line (Format.asprintf "%a" Envaux.report_error e)))

let type_text u env ty = Format.asprintf "%a" Printtyp.type_expr (expanded u env ty) |> one_line

(* The canonical path of the type's head constructor, its abbreviations
   expanded (`Lower.local option`'s is `option`, `leaves`'s
   `Vm.leaves`), or `-` for a tuple, an arrow or a variable. *)
let head_path u env ty =
  match Types.get_desc (Ctype.full_expand ~may_forget_scope:true env ty) with
  | Tconstr (p, _, _) -> Path.name (type_path u env p)
  | _ -> "-"

let expression_kind = function
  | Texp_ident _ -> "ident" | Texp_constant _ -> "constant" | Texp_let _ -> "let" | Texp_function _ -> "function"
  | Texp_apply _ -> "apply" | Texp_match _ -> "match" | Texp_try _ -> "try" | Texp_tuple _ -> "tuple"
  | Texp_construct _ -> "construct" | Texp_variant _ -> "variant" | Texp_record _ -> "record" | Texp_field _ -> "field"
  | Texp_setfield _ -> "setfield" | Texp_array _ -> "array" | Texp_ifthenelse _ -> "ifthenelse" | Texp_sequence _ -> "sequence"
  | Texp_while _ -> "while" | Texp_for _ -> "for" | Texp_send _ -> "send" | Texp_new _ -> "new" | Texp_instvar _ -> "instvar"
  | Texp_setinstvar _ -> "setinstvar" | Texp_override _ -> "override" | Texp_letmodule _ -> "letmodule"
  | Texp_letexception _ -> "letexception" | Texp_assert _ -> "assert" | Texp_lazy _ -> "lazy" | Texp_object _ -> "object"
  | Texp_pack _ -> "pack" | Texp_letop _ -> "letop" | Texp_unreachable -> "unreachable"
  | Texp_extension_constructor _ -> "extension_constructor" | Texp_open _ -> "open"

let pattern_kind : type k. k general_pattern -> string =
 fun p ->
  match p.pat_desc with
  | Tpat_any -> "any" | Tpat_var _ -> "var" | Tpat_alias _ -> "alias" | Tpat_constant _ -> "constant"
  | Tpat_tuple _ -> "tuple" | Tpat_construct _ -> "construct" | Tpat_variant _ -> "variant" | Tpat_record _ -> "record"
  | Tpat_array _ -> "array" | Tpat_lazy _ -> "lazy" | Tpat_or _ -> "or" | Tpat_value _ -> "value"
  | Tpat_exception _ -> "exception"

let iterator u out =
  let d = Tast_iterator.default_iterator in
  {
    d with
    expr =
      (fun it e ->
        Printf.bprintf out "e\t%s\t%s\t%s\n" (expression_kind e.exp_desc) (span e.exp_loc) (Escape.escaped (type_text u (rebuilt e.exp_env) e.exp_type));
        (match e.exp_desc with
        | Texp_ident (path, _, vd) ->
            Printf.bprintf out "v\t%s\t%s\t%s\n" (span e.exp_loc) (Escape.escaped (Path.name path)) (declared vd.Types.val_loc)
        | _ -> ());
        d.expr it e);
    pat =
      (fun it p ->
        let env = rebuilt p.pat_env in
        Printf.bprintf out "p\t%s\t%s\t%s\t%s\n" (pattern_kind p) (span p.pat_loc) (Escape.escaped (type_text u env p.pat_type)) (Escape.escaped (head_path u env p.pat_type));
        d.pat it p);
  }

exception Refused of string

let facts cmt source build =
  let infos =
    try Cmt_format.read_cmt cmt with
    | Cmt_format.Error (Cmt_format.Not_a_typedtree why) -> raise (Refused (cmt ^ " is not a typed tree: " ^ why))
    | Cmi_format.Error _ | Sys_error _ | End_of_file | Failure _ as exn -> raise (Refused (cmt ^ " can't be read: " ^ one_line (Printexc.to_string exn)))
  in
  (match infos.cmt_sourcefile with
  | Some f when Filename.basename f = Filename.basename source -> ()
  | Some f -> raise (Refused (cmt ^ " is the typed tree of " ^ f ^ ", not of this source"))
  | None -> raise (Refused (cmt ^ " names no source")));
  let now = try Digest.file source with Sys_error why -> raise (Refused ("can't be read: " ^ why)) in
  (match infos.cmt_source_digest with
  | Some was when was = now -> ()
  | Some _ -> raise (Refused (cmt ^ " was built from other text than the source holds now: build it again"))
  | None -> raise (Refused (cmt ^ " records no digest of its source")));
  (* The interface beside it, when there is one, as its .cmti read it. *)
  let mli = Filename.remove_extension source ^ ".mli" and cmti = Filename.remove_extension cmt ^ ".cmti" in
  (match (Sys.file_exists mli, Sys.file_exists cmti) with
  | false, false -> ()
  | true, false -> raise (Refused (mli ^ " has no .cmti beside " ^ cmt ^ ": build it again"))
  | false, true -> raise (Refused (cmti ^ " is of an interface " ^ mli ^ " no longer there: build it again"))
  | true, true -> (
      match (Cmt_format.read_cmt cmti).cmt_source_digest with
      | Some was when was = Digest.file mli -> ()
      | _ -> raise (Refused (cmti ^ " was built from other text than " ^ mli ^ " holds now: build it again"))));
  let at_build d =
    let root = infos.cmt_builddir in
    if Filename.is_relative d then Filename.concat build d
    else if String.starts_with ~prefix:(root ^ "/") d || d = root then build ^ String.sub d (String.length root) (String.length d - String.length root)
    else d
  in
  Load_path.init (List.map at_build infos.cmt_loadpath @ [ Config.standard_library ]);
  Envaux.reset_cache ();
  (* Each .cmi it was typed against must be the one on its load path now,
     or its types may have changed under a source that hasn't. One on no
     load path (a dependency's dependency, under dune's
     implicit_transitive_deps false) the typer never read. *)
  List.iter
    (fun (name, crc) ->
      match crc with
      | Some crc when name <> infos.cmt_modname -> (
          match Load_path.find_uncap (name ^ ".cmi") with
          | exception Not_found -> ()
          | path -> (
              match List.assoc_opt name (Cmi_format.read_cmi path).Cmi_format.cmi_crcs with
              | Some (Some now) when now = crc -> ()
              | _ -> raise (Refused (cmt ^ " was typed against another " ^ path ^ " than the one there now: build it again"))))
      | _ -> ())
    infos.cmt_imports;
  match infos.cmt_annots with
  | Cmt_format.Implementation str ->
      let out = Buffer.create 65536 in
      let tops =
        List.filter_map
          (function Types.Sig_type (id, _, _, _) | Types.Sig_module (id, _, _, _, _) -> Some id | _ -> None)
          str.str_type
      in
      let u = { modname = infos.cmt_modname; tops; nested = nested_names (Pident (Ident.create_persistent infos.cmt_modname)) str } in
      Printf.bprintf out "u\t%s\n" (Escape.escaped u.modname);
      let it = iterator u out in
      (try it.structure it str with Refused_env why -> raise (Refused (cmt ^ ": an environment it was typed in can't be rebuilt from its load path (" ^ why ^ "): build it again")));
      out
  | _ -> raise (Refused (cmt ^ " holds no implementation's typed tree"))

let run () =
  Printf.printf "ocaml-ast types %d %s\n" types_format Sys.ocaml_version;
  let rec each () =
    match In_channel.input_line stdin with
    | None -> ()
    | Some "" -> each ()
    | Some line -> (
        let cmt, source, build =
          match String.split_on_char '\t' line with
          | [ cmt; source; build ] -> (cmt, source, build)
          | _ -> (line, line, "")
        in
        match if build = "" then raise (Refused "no <cmt><TAB><source><TAB><build> line") else facts cmt source build with
        | out ->
            Printf.printf "== %s\n" (Escape.escaped source);
            print_string (Buffer.contents out);
            each ()
        | exception Refused why ->
            flush stdout;
            Printf.eprintf "%s: %s\n" source why;
            exit 1
        | exception exn ->
            flush stdout;
            Printf.eprintf "%s: %s can't be read: %s\n" source cmt (one_line (Printexc.to_string exn));
            exit 1)
  in
  each ();
  flush stdout
