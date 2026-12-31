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
summary of counts. A file ocaml-ast refuses is listed after the findings and
fails the run; rename_identifier and `map_constructor_flow type=all` refuse
it before any findings.

## Checks

- [find_match_arms.shale](find_match_arms.shale): every match arm whose
  pattern names a constructor, with its top-level value and its pattern;
  with `also=`, a lint failing on each match that names the constructor
  and not the other.

- [survey_symptoms.shale](survey_symptoms.shale): a census for a type audit,
  the signs that a type admits states its code refuses, of eight kinds:
  `guard`, a call that fails at run time (guard helpers found to a
  fixpoint); `guard_arm`, an arm whose body is one, with the type its match
  is over; `boundary`, a guard in a smart constructor; `bool_match`, a match
  that classifies; `partial`, a stdlib call that raises on part of its input
  (known by where the typer says it is declared); `bare_field`, a field typed
  `int`, `bool`, `string` or `option`; `id_index`, an id turned back into
  an int, by its type; and `int_key`, a table keyed by `int`. `save=` and
  `baseline=` print only the signs gone and new since a saved run, the
  question after a fix, and `group=1` one line per group, the worklist of
  roots.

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
  partial read (`Option.get` over a read too), reads through reader
  functions and writes through writer functions, and the guard arms over
  the reads (a `match`'s, or an `if`'s); and the tables each functor's
  module serves (one `Map.Make (Int)` keyed by several kinds of id).
  `table=` prints one table's lines.

## Seams

- [find_seams.shale](find_seams.shale): where a file divides, one report a
  file (not findings), [seams.shale](../seams.shale)'s, which
  zig/find_seams.shale prints too; its header says how a use is read.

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
  the files ocaml-ast refused, a node's source (and `cut` and `padded` for
  printing), the top-level value a node is in, a pattern under its `as` and
  constraints (`bare_pattern`), the self-test's reading of the want marks,
  and the guards: what always fails at run time, the program's guard
  helpers, a match's arms and what a match is over.
- [typed.shale](typed.shale): the types, joined to the tree's nodes by
  span and kind: an expression's and a pattern's type, a pattern's type's
  canonical path, and the declaration of the value a name resolves to,
  each a .cmt's, never a guess; a type split at its arrows or its tuples'
  stars (`arrow_parts`, `split_outside`); the stdlib's partial functions
  and their Labels twins (`stdlib_partial`); and a plant folder built by
  dune. Its own plants
  (`typed_self_test`) run in survey_symptoms.shale's `self_test=1`.
- The recipes print with [findings.shale](../findings.shale)'s
  `print_findings`, which the whole cookbook shares.
