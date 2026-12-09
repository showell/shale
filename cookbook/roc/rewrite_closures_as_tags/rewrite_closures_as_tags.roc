## rewrite_closures_as_tags, in Roc on Shale's platform (roc_platform/README.md):
## every closure passed to a named function, inventoried and classed by how
## hard it is to turn into a tag (defunctionalization). Its launcher,
## cookbook/roc/rewrite_closures_as_tags.shale, is how it is run, and its
## header says the rule and the arguments.
##
##   cd <repo> && shale cookbook:roc/rewrite_closures_as_tags.shale glob=x86/roc/*Lowering*.roc function=site_items root=x86/roc/JsToX86.roc out=build:scratch/decide-emit
##   shale cookbook:roc/rewrite_closures_as_tags.shale self_test=1
##
## Scope resolves names in a tree; Sites finds the calls and their closures;
## Typing reads roc-types; Aliases knows the types a file can see and
## writes the checker's spelling as the file can; Inventory makes each site's row; Report writes the
## table and the summary; SelfTest judges the plants.
## budget: steps=2000000000 output_bytes=4000000 arena_bytes=3000000000 kept_bytes=256000000 changes=100 change_bytes=50000000 programs=10 roc_cpu_ms=900000
app [main!] { lib: "../lib/main.roc", pf: platform "../../../roc_platform/platform/main.roc" }

import pf.Shale
import Aliases
import Inventory
import Report
import Rewrite
import Scope
import SelfTest
import Sites
import Typing
import lib.Text
import lib.Tree

main! : {} => {}
main! = |{}| {
	if Shale.arg!("self_test", "") == "1" {
		SelfTest.run!(inventory!, rewrite!)
	} else {
		function = Shale.arg!("function", "site_items")
		rows = inventory!({
			paths: paths_of_globs!(Shale.arg!("glob", "**/*.roc")),
			function,
			root: Shale.arg!("root", ""),
			types_from: Shale.arg!("types_from", ""),
		})
		written = write!(rows, { function, out: Shale.arg!("out", "") })
		Shale.print!(written)
		if Shale.arg!("write", "") == "1" {
			for file in rewrite!(rows) {
				Shale.write!(file.path, file.text)
				for line in file.left {
					Shale.print!(line)
				}
				Shale.print!("rewritten: ${file.path}")
			}
		}
	}
}

## Each site's row, in the order of the files and their lines.
inventory! : { paths : List(Str), function : Str, root : Str, types_from : Str } => List(Inventory.Row)
inventory! = |{ paths, function, root, types_from }| {
	types = Typing.of!({ root, types_from, paths })
	trees = Shale.roc_tree!(paths)
	for file in trees {
		if file.err != "" {
			Shale.fail!("rewrite_closures_as_tags: ${file.path}: ${file.err}")
		}
	}
	declared_code = trees.fold(
		"",
		|found, file|
			if found != "" {
				found
			} else {
				match Sites.declared_code(file.nodes, function) {
					Ok(code) if code.contains(".") => code
					Ok(code) => "${Tree.module_name(file.path)}.${code}"
					Err(_) => ""
				}
			},
	)
	defs = aliases_of!(paths)
	var $rows = []
	for file in trees {
		text = match Shale.read!(file.path) {
			Found(found) => found
			Missing => ""
		}
		aliases = { defs, home: Tree.module_name(file.path), imported: Aliases.imports_of(text) }
		for site in Sites.sites_in(file.nodes, function) {
			$rows = $rows.append(Inventory.row_of({ path: file.path, nodes: file.nodes, types }, aliases, site, declared_code))
		}
	}
	# A site inside a helper that another site moves (or deletes, as a named
	# closure) is hard: the helper's text moves whole, its site a closure.
	$rows.map(
		|row| {
			nodes = match trees.find_first(|tree| tree.path == row.path) {
				Ok(tree) => tree.nodes
				Err(_) => []
			}
			movers = $rows.keep_if(|other| other.path == row.path and other.class != "hard" and other.lambda != row.lambda)
			holder = movers.find_first(|other| other.moved_decls.concat(other.named_decls).any(|decl| row.lambda != 0 and Scope.is_within(nodes, row.lambda, decl)))
			match holder {
				Ok(other) if row.class != "hard" => {
					..row,
					class: "hard",
					reasons: row.reasons.append("it sits inside a helper (`${Str.join_with(row.helpers, "`, `")}`) that the site at line ${other.line.to_str()} moves"),
				}
				_ => row
			}
		},
	)
}

## The types declared in the folders of the files `paths` (Aliases), by
## `Module.Name`; a file Roc's parser refuses is passed over.
aliases_of! : List(Str) => Dict(Str, Aliases.Alias)
aliases_of! = |paths| {
	folders = paths.fold([], |seen, path| if seen.contains(Text.dirname(path)) { seen } else { seen.append(Text.dirname(path)) })
	var $files = []
	for folder in folders {
		pattern = if folder == "" {
			"*.roc"
		} else {
			"${folder}/*.roc"
		}
		for path in Shale.glob!(pattern) {
			if !($files.contains(path)) {
				$files = $files.append(path)
			}
		}
	}
	var $defs = Dict.empty()
	for tree in Shale.roc_tree!($files) {
		if tree.err == "" {
			text = match Shale.read!(tree.path) {
				Found(found) => found
				Missing => ""
			}
			$defs = Aliases.declared_in({ path: tree.path, text, nodes: tree.nodes }).fold($defs, |kept, (key, alias)| kept.insert(key, alias))
		}
	}
	$defs
}

## Each file with a site, rewritten (Rewrite), and the sites it left.
rewrite! : List(Inventory.Row) => List({ path : Str, text : Str, left : List(Str) })
rewrite! = |rows| {
	tags = Report.tags(rows)
	tagged = rows.map_with_index(|row, index| { row, tag: tags.get(index) ?? "" })
	paths = rows.fold([], |seen, row| if seen.contains(row.path) { seen } else { seen.append(row.path) })
	var $files = []
	for tree in Shale.roc_tree!(paths) {
		text = match Shale.read!(tree.path) {
			Found(found) => found
			Missing => ""
		}
		done = Rewrite.rewritten({ path: tree.path, text, nodes: tree.nodes }, tagged.keep_if(|site| site.row.path == tree.path))
		$files = $files.append({ path: tree.path, text: done.text, left: done.left })
	}
	$files
}

## The table and the summary written to the folder `out`, when one is
## given; the summary, as printed.
write! : List(Inventory.Row), { function : Str, out : Str } => Str
write! = |rows, { function, out }| {
	summary = Report.summary(rows, { function: function })
	if out != "" {
		Shale.mkdir!(out)
		Shale.write!("${out}/inventory.tsv", Report.table(rows, Report.tags(rows)))
		Shale.write!("${out}/summary.md", summary)
	}
	summary
}

## The files of the globs, comma-separated, each once, in the globs' order.
paths_of_globs! : Str => List(Str)
paths_of_globs! = |globs| {
	var $paths = []
	for pattern in globs.split_on(",").map(Text.trim).keep_if(|given| given != "") {
		for path in Shale.glob!(pattern) {
			if !($paths.contains(path)) {
				$paths = $paths.append(path)
			}
		}
	}
	$paths
}
