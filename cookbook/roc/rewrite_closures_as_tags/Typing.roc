## Every expression's and pattern's type in the files of a run, from
## roc-types (Roc's own checker, https://github.com/showell/roc-types) run on
## an app that imports them, or read from a file it wrote, and read by the
## cookbook's RocTypes.
import pf.Shale
import lib.RocTypes
import lib.Text
import lib.Tree

Typing := [].{

	## The types: each by `<kind>|<real path>|<region>` (kind `expr` or
	## `pat`, the outermost where several share a region), and each file's
	## real path by the path the run names it by.
	Types : { by_key : Dict(Str, Str), real : Dict(Str, Str) }

	## The types of the files `paths`, from roc-types run on `root`, or read
	## from `types_from` when it names a file.
	of! : { root : Str, types_from : Str, paths : List(Str) } => Typing.Types
	of! = |{ root, types_from, paths }| {
		var $real = Dict.empty()
		for path in paths {
			$real = $real.insert(path, Shale.real!(path))
		}
		wanted = Set.from_list($real.values())
		said = if types_from != "" {
			match Shale.read!(types_from) {
				Found(text) => text
				Missing => {
					Shale.fail!("rewrite_closures_as_tags: no ${types_from}, the types to read")
					""
				}
			}
		} else if root == "" {
			Shale.fail!("rewrite_closures_as_tags: root= (an app importing the files) or types_from= is needed for the types")
			""
		} else {
			ran!(root)
		}
		var $kept = []
		var $keeping = Bool.True
		for line in Text.lines(said) {
			if line.starts_with("== ") {
				$keeping = wanted.contains(line.drop_prefix("== "))
				$kept = $kept.append(line)
			} else if $keeping {
				$kept = $kept.append(line)
			}
		}
		modules = match RocTypes.modules_of($kept) {
			Ok(read) => read
			Err(why) => {
				Shale.fail!(why)
				{ paths: [], records: Dict.empty(), warnings: [] }
			}
		}
		var $by_key = Dict.empty()
		for path in modules.paths {
			for record in modules.records.get(path) ?? [] {
				key = "${record.kind}|${path}|${record.span}"
				if !($by_key.contains(key)) {
					$by_key = $by_key.insert(key, record.written)
				}
			}
		}
		{ by_key: $by_key, real: $real }
	}

	## The type the checker gave the node, as an expression or a pattern.
	type_of : Typing.Types, Str, Tree.Node, [Expression, Pattern] -> Try(Str, [NoType])
	type_of = |types, path, node, kind| {
		span = RocTypes.span_of({ line: node.line, column: node.column, end_line: node.end_line, end_column: node.end_column })
		kind_text = match kind {
			Expression => "expr"
			Pattern => "pat"
		}
		real = types.real.get(path) ?? ""
		match types.by_key.get("${kind_text}|${real}|${span}") {
			Ok(written) => Ok(written)
			Err(_) => Err(NoType)
		}
	}
}

## roc-types' output on the app `root`: the one installed for the pin in the
## run's `roc-version`, or else the default one; a stop when it fails.
ran! : Str => Str
ran! = |root| {
	pin = match Shale.read!("roc-version") {
		Found(text) => Text.trim(text)
		Missing => ""
	}
	pinned = "tools:roc-types-${pin}/bin/roc-types"
	exe = if pin != "" and Shale.exists!(pinned) {
		pinned
	} else {
		RocTypes.default_checker
	}
	if !(Shale.exists!(exe)) {
		Shale.fail!("rewrite_closures_as_tags: no ${exe}: ${RocTypes.install_hint}")
	}
	got = Shale.run!({ argv: [Shale.real!(exe), Shale.real!(root)], keep: Whole(64000000), timeout_ms: 300000, want: "" })
	if got.code != 0 {
		Shale.fail!("rewrite_closures_as_tags: roc-types ${root} exited ${got.code.to_str()}:\n${RocTypes.said_on_failure(Text.lines(got.out))}")
	}
	got.out
}
