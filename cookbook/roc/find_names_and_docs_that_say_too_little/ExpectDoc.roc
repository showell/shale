## The `expect_doc` check: a top-level `expect` with no `##` doc comment on
## the line directly before it, in a file the run was told is new or touched
## (the launcher's header says the rule and how `since=` names those files).
## `roc test` prints that doc with a failure, so it is the test's name.
import pf.Shale
import lib.Finding
import lib.Text
import lib.Tree

ExpectDoc := [].{

	## The files new or touched since the branch left `since`, as the root's
	## paths: the tracked files changed from the merge base to the work tree,
	## and the untracked files git doesn't ignore. `since` of `""` names
	## none, so the check reads no file.
	touched! : Str => Set(Str)
	touched! = |since| {
		if since == "" {
			return Set.empty()
		}
		base = Str.trim(git!(["merge-base", since, "HEAD"]))
		changed = Text.lines(git!(["diff", "--name-only", "--relative", base]))
		untracked = Text.lines(git!(["ls-files", "--others", "--exclude-standard"]))
		var $paths = Set.empty()
		for path in changed.concat(untracked) {
			if path != "" {
				$paths = $paths.insert(path)
			}
		}
		$paths
	}

	## The findings of the file at `path`: each top-level `expect`, in a
	## module's block or below it, whose line before isn't a `##` comment.
	judge : Str, List(Tree.Node), List(Str) -> List(Finding)
	judge = |path, nodes, src| {
		var $report = []
		for node in nodes {
			if node.kind == "s-expect" and is_top_level(nodes, node) and !(has_doc(src, node.line)) {
				$report = $report.append({ path, line: node.line, check: "expect_doc", what: "this `expect` has no `##` doc before it, which `roc test` prints as its name" })
			}
		}
		$report
	}
}

## What git prints for `arguments`, run at the root; a git that fails stops
## the run, naming the command.
git! : List(Str) => Str
git! = |arguments| {
	r = Shale.run!({ argv: ["git"].concat(arguments), keep: Whole(4000000), timeout_ms: 30000, want: "" })
	if r.code != 0 {
		Shale.fail!("find_names_and_docs_that_say_too_little: `git ${Str.join_with(arguments, " ")}` exited ${r.code.to_str()}: ${Str.trim(r.out)}")
	}
	r.out
}

## Whether an `expect` stands at the top level: in the file's statements, or
## in a module type's block, never inside a function's body.
is_top_level : List(Tree.Node), Tree.Node -> Bool
is_top_level = |nodes, node| {
	parent = Tree.node_at(nodes, node.parent)
	if parent.kind == "associated" {
		Bool.True
	} else if parent.kind != "statements" or parent.parent == 0 {
		Bool.False
	} else {
		Tree.node_at(nodes, parent.parent).kind == "file"
	}
}

## Whether the line before line `at` is a `##` doc comment.
has_doc : List(Str), U64 -> Bool
has_doc = |src, at| at > 1 and Text.line_at(src, at - 1).trim().starts_with("##")
