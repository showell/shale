# The OCaml cookbook

These Shale scripts read a tree of OCaml code for what a reader would
otherwise check by hand. They are recipes to read, copy and change. Each
script's header comment is its full documentation.

Each reads OCaml's own syntax tree through `ocaml_tree(paths)`, Shale's
builtin over ocaml-ast (`tools/ocaml_ast`, compiler-libs' parser), so only
code counts: comments and strings are skipped. The tree has no types, so a
name is read as written. Install ocaml-ast once, from the shale checkout:

    shale tools/ocaml_ast/install.shale

Run a recipe from the root of the repository it reads. `paths=` names the
files, comma-separated paths and globs (a glob with `*` in it goes on stdin
with `--args-stdin`), and `self_test=1`, from the shale checkout, runs the
recipe over its plants:

    cd <repo> && shale cookbook:ocaml/find_match_arms.shale paths=src/check.ml constructor=Print
    cd <shale> && shale cookbook:ocaml/find_match_arms.shale self_test=1

Each finding is one line that starts `path:line:`, between two copies of a
summary of counts. A run fails on a file ocaml-ast refuses, listed after the
findings.

## Checks

- [find_match_arms.shale](find_match_arms.shale): every match arm whose
  pattern names a constructor, with its top-level value and its pattern;
  with `also=`, a lint failing on each match that names the constructor
  and not the other.

## Plants

Each recipe's plants are in `plants/<recipe>/`: small `.ml` files that
ocaml-ast parses and nothing builds. A line that must give a finding ends
with a mark:

    | Print _ -> 1 (* want: arm bare *)

and one that must give two, `(* want: arm a, unpaired *)`. The self-test
holds every marked line to exactly its marks, every unmarked line to none,
a `quiet_*.ml` plant to no mark, and each check to firing on some plant,
as the Go recipes' plants are held (`cookbook/go/README.md`, "Plants"). No
gate runs a self-test: whoever changes a recipe runs its `self_test=1`.
