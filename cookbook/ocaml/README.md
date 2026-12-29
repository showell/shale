# The OCaml cookbook

These Shale scripts read a tree of OCaml code for what a reader would
otherwise check by hand. They are recipes to read, copy and change. Each
script's header comment is its full documentation.

Each reads OCaml's own syntax tree through `ocaml_tree(paths)`, Shale's
builtin over ocaml-ast (`tools/ocaml_ast`, compiler-libs' parser), so only
code counts: comments and strings are skipped. The tree has no types, so a
name is read as written, except where a recipe reads the types too: then
it looks a node's type up in the typed tree that dune's .cmt files hold
(`ocaml-ast --types`, through [typed.shale](typed.shale)), and runs from
the root of a built dune project (`dune build` first; a .cmt built from
other text than its source holds now stops the run). Install ocaml-ast once, from the shale checkout:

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

- [survey_symptoms.shale](survey_symptoms.shale): a census for a type audit, the signs
  that a type admits states its code refuses: runtime guards (guard helpers
  found to a fixpoint), arms whose body is a guard, fragile catch-all arms,
  partial stdlib calls (known by where the typer says they are declared),
  fields typed `int`, `bool`, `string` or `option`, and each id turned back
  into an int (a function from a type a written-out signature leaves
  abstract to `int`, by its type), each guard arm with the type it is over. It reads the types, and fails only on a file
  ocaml-ast refuses or a build it can't read.

- [map_constructor_flow.shale](map_constructor_flow.shale): for one variant type,
  how the program makes and takes its constructors: each constructor's
  builds and comparisons, each consumer's work, passes (kava's lumped
  `-> None` arms) and guards, the narrower types consumers carve out by
  refusing the rest, a split into types that refuse each other, and the
  constructors never built or never matched. `type=all` ranks every
  variant type by its guard arms, the audit's worklist, and counts by type
  the guard arms no type's flow counts, reading the types.

- [map_table_flow.shale](map_table_flow.shale): each Map, Hashtbl and
  assoc-list table the files write or read by key, known by where the typer
  says each operation is declared: its type, its key type and what its keys
  are made from (`local_slot _`, `Value.index _`), each write, read and
  partial read, reads through reader functions, and the guard arms over the
  reads; and the tables each functor's module serves (one `Map.Make (Int)`
  keyed by several kinds of id).

## Renames

- [rename_identifier.shale](rename_identifier.shale): renames one
  constructor, value, type or record field by its exact name, with its uses
  across the files, at the parser's positions. With no types in the tree,
  each use is read by OCaml's scoping over the files' declarations, and a
  use it can't resolve is refused, never guessed. A dry run prints each
  change as `path:line:column old -> new`; `write=1` makes them.

## Plants

Each recipe's plants are in `plants/<recipe>/`: small `.ml` files that
ocaml-ast parses. A recipe that reads the types builds its plants with dune
(typed.shale's `build_plants`, as one library) in a folder of its run's,
so they must type-check; the others' plants nothing builds. A line
that must give a finding ends with a mark:

    | Print _ -> 1 (* want: arm bare *)

and one that must give two, `(* want: arm a, unpaired *)`. The self-test
holds every marked line to exactly its marks, every unmarked line to none,
a `quiet_*.ml` plant to no mark, and each check to firing on some plant,
as the Go recipes' plants are held (`cookbook/go/README.md`, "Plants"). A
rename's tags are its self-test cases' names. No gate runs a self-test:
whoever changes a recipe runs its `self_test=1`.

## Libraries

- [parsed.shale](parsed.shale): the files a `paths=` names, their trees and
  the files ocaml-ast refused, a node's source, the top-level value a node
  is in, the self-test's reading of the want marks, and the guards: what
  always fails at run time, the program's guard helpers, a match's arms
  and what a match is over.
- [typed.shale](typed.shale): the types, joined to the tree's nodes by
  span and kind: an expression's and a pattern's type, a pattern's type's
  canonical path, and the declaration of the value a name resolves to,
  each a .cmt's, never a guess; and a plant folder built by dune. Its own plants
  (`typed_self_test`) run in survey_symptoms.shale's `self_test=1`.
- The recipes print with [findings.shale](../findings.shale)'s
  `print_findings`, which the whole cookbook shares.
