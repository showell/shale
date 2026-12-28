# What Claude reached past Shale for

The ledger of the gate's escapes and of friction found in real work. The
gate (`c/shale_gate.c`, SHALE-AGENTS.md's "The gate") passes only a
`shale` launch or a logged escape. Each escape is a line in
`~/.local/state/shale/wants.tsv` (`cookbook/read_wants.shale` reads it),
and this file gathers the ones still open: a line is the date, a tag, what
was done, and the Shale that would do it; a tag that recurs three times
goes to the queue. A row is deleted when its want is met.

## Wants

| date | tag | what Claude did | the Shale that would do it |
|---|---|---|---|
| 2026-10-17 | doc-check | five cold agents audited every doc by hand, listing checks a script could run every time; `tools/doc_check.shale` does the first, every cited path and name resolves, and `c/check_builtins.shale` holds the builtins' tables | the rest: every tracked doc is linked from the README; a README names no release tag or short hash; no "Steve, DATE" later than its line's commit; each other table of names (knobs, env vars, budgets, build steps, scripts) equals the code's list |
| 2026-10-17 | walk-more-trap | `walk("chat", {like = "*.md"})` ended with a `more` entry whose path was a `.png`; my script took it for a transcript (SHALE.md's checklist says to read `kind` first; I didn't) | a filtered walk's `more` entry still trips a careful author: name it so it can't be taken for a match (a `resume` field on the walk's result, not an entry), or make `like` apply to it |
| 2026-10-19 | roc-tree-diff | rebuilding dog-park's goat.patch after a reformat: `git archive \| tar` and `patch` by bash (cookbook/write_tree_patch.shale now writes the patch, and `copy` copies a tree) | `apply_patch(dir, patch)` |
| 2026-11-18 | lane-cookbook | `cookbook:` is the box's master checkout even inside a lane, so a lane's own library edits are invisible to its scripts without a hand-made mounts file | a lane's scripts reach its own checkout's cookbook |
| 2026-11-18 | gate-redirect | the gate refuses a bare `2>&1` after a `shale` launch | the gate passes it |
| 2026-11-18 | heredoc-tail | after a heredoc's closing tag, a second command is refused with "the heredoc has no last line", which doesn't say what went wrong | a refusal that names the line after the tag |
| 2026-11-18 | scratch-root | `scratch:` is the shared temp root, not the session's scratchpad, so stray files land at its top; testing a lane with `SHALE_MOUNTS` also needs an outer heredoc, since the gate allows no env prefix | a mount for the session's own scratchpad |
| 2026-11-18 | unique-ints | `unique()` stops on a list of integers, because `has_key` takes strings only | `unique` over integers |
| 2026-11-18 | mkdir-slash | `mkdir("a/b/")` is refused for its trailing slash | a trailing slash taken as the folder |
| 2026-11-18 | range | no `range()`, so a counted loop is a hand-written `while` | `range(a, b)` |
| 2026-11-18 | arena-in-use | a script can't read the arena's bytes in use: `budget().arena_bytes` counts whole chunks | the bytes in use |
| 2026-11-18 | type-test | a prelude function can't tell a string from a list (no type test, and `==` on a list stops), so an argument that may be either is checked in the host | a type test (`type_of(v)`) |
| 2026-11-18 | regex-alternation | a `grep_tree` regex alternation of 8 literals costs 59M steps over c/, against 10M as 8 regexes and 0.3M as 8 literals: each start spawns a thread per branch, and the first-byte skip barely skips (needle lists are the workaround) | a literal prefilter in c/script/regex.c |
| 2026-11-18 | plant-budgets | the full tier's per-block step budgets assume few plants re-run; a change to a core file re-runs all of a block's plants and goes over (the store block went to 100M) | a block's budget that scales with the plants it runs |
| 2026-11-18 | bench-filter | bench/baseline.shale has no workload filter (only `part=`), and a not-clean run writes TSVs into the tracked tree | `only=` a workload; a not-clean run's TSV kept out of the tree |
| 2026-11-18 | roc-recipes | find_awkward_names' `phrase_name` misses an unqualified type declared inside the module's own type, though its header cites that case as passing; its `singular_list` flags a changed copy whose object is the list's element (`set_run(runs, ...) -> runs`); its `world_verb`, and find_functions_and_parameters_that_dont_earn_their_keep's `constant`, can't be answered in the code, so each gate builds its own exception table; find_names_that_disagree_with_their_types' `no_value` doesn't see through an alias of a function type | each case fixed in its recipe, with a plant; an answer in the code (a `##` doc) for `world_verb` and `constant`, as `single` has |
| 2026-11-18 | roc-recipe-scope | most Roc recipes take one glob and can't be limited to git-tracked files, so a gate must hold file counts itself | a `tracked=1` option, or a list of paths |
| 2026-11-18 | roc-method-calls | rewrite_module_calls_as_method_calls stops the whole run on one file no root reaches, instead of listing it; holds every root's types at once (8 roots ran out of the 2 GB arena, and the stop doesn't say which root); and changed behaviour with `roc check` clean: `I64.to_str(x)` became `x.to_str()` where `x` was a loop variable over a literal list or a `var` starting from a literal, so it defaulted to Dec and printed `10.0` | an unreachable file listed and passed by; one root's types at a time; a literal's type guarded through loops and `var`s |

## Out of scope

| date | tag | what Claude did | why it is not Shale's |
|---|---|---|---|
| 2026-10-17 | transcript-mine | parsed the session's 310 MB JSONL transcript in python to extract every Bash command and count programs | a one-off analysis of a format Shale has no reason to read (JSON at that size); if it recurs, a tool in `tools/` |
| 2026-10-17 | signal-experiment | a bash script that traps and logs signals, with children in their own group and session, to learn how Claude Code ends a timed-out call | an experiment on processes and signals themselves, which Shale deliberately does not expose |
