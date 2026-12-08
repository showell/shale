## The inventory written: the proposed tag of each row, the table (one row
## a site, tab-separated) and the summary (counts by module and class, and
## the rules).
import Inventory
import lib.Tree

Report := [].{

	## The proposed tag of each row, in the rows' order. The rule, which the
	## summary states: a row's binding is the name the closure is bound to,
	## or for one written in place, the helper closure around it (`arithmetic`),
	## or none. A binding that one site alone has gives its tag
	## (`arithmetic` gives `Arithmetic`); otherwise the top-level function
	## goes first (`binary_items` and `statements` give
	## `BinaryItemsStatements`), and a row with no binding takes the
	## function's alone. A tag two rows still share gets `2`, `3`, ... from
	## its second row on, in the order of the text.
	tags : List(Inventory.Row) -> List(Str)
	tags = |rows| {
		bindings = rows.map(|row| row.binding)
		wanted = rows.map(
			|row|
				if row.binding != "" and bindings.count_if(|other| other == row.binding) == 1 {
					pascal(row.binding)
				} else {
					"${pascal(row.function)}${pascal(row.binding)}"
				},
		)
		var $given = []
		var $out = []
		for tag in wanted {
			$given = $given.append(tag)
			count = $given.count_if(|other| other == tag)
			$out = $out.append(
				if count == 1 {
					tag
				} else {
					"${tag}${count.to_str()}"
				},
			)
		}
		$out
	}

	## The table, a header line and a line a row.
	table : List(Inventory.Row), List(Str) -> Str
	table = |rows, tag_names| {
		header = "site\tmodule\tfunction\tclosure\thelpers\tcaptures\tclass\tclass_by_captures\treasons\tmoved\tmoved_all_easy\ttag"
		lines = rows.map_with_index(
			|row, index| {
				captures = row.captures.map(|capture| "${capture.name} : ${capture.type}")
				fields = [
					"${row.path}:${row.line.to_str()}",
					Tree.module_name(row.path),
					row.function,
					row.closure,
					Str.join_with(row.helpers, " / "),
					Str.join_with(captures, "; "),
					row.class,
					row.class_by_captures,
					Str.join_with(row.reasons, "; "),
					Str.join_with(row.moved, "; "),
					if row.moved.is_empty() {
						""
					} else if row.moved_all_easy {
						"yes"
					} else {
						"no"
					},
					tag_names.get(index) ?? "",
				]
				Str.join_with(fields.map(|field| field.replace_each("\t", " ")), "\t")
			},
		)
		Str.join_with([header].concat(lines), "\n").concat("\n")
	}

	## The summary: the counts by module and class, the closures in place and
	## named, and the rules of the classes and the tags.
	summary : List(Inventory.Row), { function : Str } -> Str
	summary = |rows, { function }| {
		modules = rows.fold([], |seen, row| if seen.contains(Tree.module_name(row.path)) { seen } else { seen.append(Tree.module_name(row.path)) })
		count = |keep| rows.count_if(keep).to_str()
		of_class = |row, class| row.class == class
		line_of = |name, keep|
			"| ${name} | ${count(|row| keep(row) and of_class(row, "easy"))} | ${count(|row| keep(row) and of_class(row, "medium"))} | ${count(|row| keep(row) and of_class(row, "hard"))} | ${count(keep)} |"
		module_lines = modules.map(|named| line_of(named, |row| Tree.module_name(row.path) == named))
		by_captures = |class| count(|row| row.class_by_captures == class)
		nested = count(|row| !(row.helpers.is_empty()))
		code_types = rows.fold([], |seen, row| if row.code_type == "" or seen.contains(row.code_type) { seen } else { seen.append(row.code_type) })
		medium_all_easy = count(|row| of_class(row, "medium") and row.moved_all_easy)
		Str.join_with(
			[
				"# The closures passed to `${function}`",
				"",
				"${rows.len().to_str()} sites: ${count(|row| row.in_place)} closures written in place, ${count(|row| !(row.in_place))} named.",
				"",
				"| module | easy | medium | hard | sites |",
				"|---|---|---|---|---|",
			]
				.concat(module_lines)
				.concat(
					[
						line_of("all", |_| Bool.True),
						"",
						"By the captures alone, the helper-closure rule aside: easy ${by_captures("easy")}, medium ${by_captures("medium")}, hard ${by_captures("hard")}; ${nested} sites sit inside a helper closure.",
						"Of the medium sites, ${medium_all_easy} have definitions whose own captures are all plain data, followed down.",
						"",
						"## The classes",
						"",
						"The code type is the element of the list the call returns, as the checker writes the call's type: ${Str.join_with(code_types, ", ")}.",
						"",
						"- easy: every capture is plain data: no arrow in its type, and not the code type.",
						"- medium: a capture's type holds the code type, and the capture is a local definition, which would move into the emitter's arm. The `moved` column gives that definition's own captures, followed down; `moved_all_easy` says whether all of them are plain data.",
						"- hard: a capture's type is a function's, or it has no type, or it holds the code type and is a parameter or a pattern's (it can't move); or the closure is inside a helper closure of the top-level function (`arithmetic = |operation| ...`); or the closure was not found. The `reasons` column says which.",
						"",
						"A capture is a name the closure uses that a scope of its top-level function binds (a parameter, a definition, a `var`, a branch's or a loop's pattern) outside the closure. Names of the module and of imports are not captures. Its type is the checker's at its first use, or else at its binder.",
						"",
						"## The tag names",
						"",
						"A site's binding is the name its closure is bound to, or for a closure written in place, the innermost helper closure around it (`arithmetic`), or none. A binding that one site alone has gives the tag (`arithmetic` gives `Arithmetic`). Otherwise the top-level function goes first (`binary_items` with `statements` gives `BinaryItemsStatements`), and a site with no binding takes the function's name alone. A tag two sites still share gets `2`, `3`, ... from its second site on, in the order of the files and their lines. Names are made Pascal case by capitalizing each part between underscores.",
					],
				),
			"\n",
		).concat("\n")
	}
}

## A snake-case name in Pascal case: `binary_items` gives `BinaryItems`.
pascal : Str -> Str
pascal = |name|
	name
		.split_on("_")
		.map(
			|part| {
				bytes = part.to_utf8()
				first = bytes.first() ?? 0
				upper = if first >= 'a' and first <= 'z' {
					first - 32
				} else {
					first
				}
				if bytes.is_empty() {
					""
				} else {
					Str.from_utf8_lossy([upper].concat(bytes.drop_first(1)))
				}
			},
		)
		.fold("", |joined, part| joined.concat(part))
