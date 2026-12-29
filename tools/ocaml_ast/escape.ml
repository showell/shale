(* How ocaml-ast's two formats, --flat's and --types', escape a value:
   `\\`, tab, newline and carriage return as `\\\\`, `\\t`, `\\n`, `\\r`. *)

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
