## turn_closures_into_tags, in Roc on Shale's platform (roc_platform/README.md):
## every closure passed to a named function, inventoried and classed by how
## hard it is to turn into a tag (defunctionalization). Its launcher,
## cookbook/roc/turn_closures_into_tags.shale, is how it is run, and its
## header says the rule and the arguments.
##
##   cd <repo> && shale cookbook:roc/turn_closures_into_tags.shale glob=x86/roc/*Lowering*.roc function=site_items root=x86/roc/JsToX86.roc out=build:scratch/decide-emit
##   shale cookbook:roc/turn_closures_into_tags.shale self_test=1
##
## Scope resolves names in a tree; Sites finds the calls and their closures;
## Typing reads roc-types; Inventory makes each site's row; Report writes the
## table and the summary; SelfTest judges the plants.
## budget: steps=2000000000 output_bytes=4000000 arena_bytes=3000000000 kept_bytes=256000000 changes=100 change_bytes=50000000 programs=10 roc_cpu_ms=900000
app [main!] { lib: "../lib/main.roc", pf: platform "../../../roc_platform/platform/main.roc" }

import pf.Shale
import Inventory
import Report
import SelfTest
import Sites
import Typing
import lib.Text

main! : {} => {}
main! = |{}| {
	if Shale.arg!("self_test", "") == "1" {
		SelfTest.run!(inventory!)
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
	}
}

## Each site's row, in the order of the files and their lines.
inventory! : { paths : List(Str), function : Str, root : Str, types_from : Str } => List(Inventory.Row)
inventory! = |{ paths, function, root, types_from }| {
	types = Typing.of!({ root, types_from, paths })
	trees = Shale.roc_tree!(paths)
	for file in trees {
		if file.err != "" {
			Shale.fail!("turn_closures_into_tags: ${file.path}: ${file.err}")
		}
	}
	declared_code = trees.fold(
		"",
		|found, file|
			if found != "" {
				found
			} else {
				Sites.declared_code(file.nodes, function) ?? ""
			},
	)
	var $rows = []
	for file in trees {
		for site in Sites.sites_in(file.nodes, function) {
			$rows = $rows.append(Inventory.row_of({ path: file.path, nodes: file.nodes, types }, site, declared_code))
		}
	}
	$rows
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
