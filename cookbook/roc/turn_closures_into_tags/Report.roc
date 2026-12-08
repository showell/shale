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

	## The table, a header line and a line a row. A capture's type is marked
	## `(declared)` when a signature gives it.
	table : List(Inventory.Row), List(Str) -> Str
	table = |rows, tag_names| {
		header = "site\tmodule\tfunction\tclosure\tnote\tcaptures\tclass\treasons\tmoved\ttag"
		lines = rows.map_with_index(
			|row, index| {
				captures = row.captures.map(
					|capture|
						if capture.declared {
							"${capture.name} : ${capture.type} (declared)"
						} else {
							"${capture.name} : ${capture.type}"
						},
				)
				fields = [
					"${row.path}:${row.line.to_str()}",
					Tree.module_name(row.path),
					row.function,
					row.closure,
					Str.join_with(row.helpers.map(|helper| "inside closure `${helper}`"), "; "),
					Str.join_with(captures, "; "),
					row.class,
					Str.join_with(row.reasons, "; "),
					Str.join_with(row.moved, "; "),
					tag_names.get(index) ?? "",
				]
				Str.join_with(fields.map(|field| field.replace_each("\t", " ")), "\t")
			},
		)
		Str.join_with([header].concat(lines), "\n").concat("\n")
	}

	## The summary: the counts by module and class, the closures in place and
	## named, the hard sites in groups by why, and the rules of the classes
	## and the tags.
	summary : List(Inventory.Row), { function : Str } -> Str
	summary = |rows, { function }| {
		modules = rows.fold([], |seen, row| if seen.contains(Tree.module_name(row.path)) { seen } else { seen.append(Tree.module_name(row.path)) })
		count = |keep| rows.count_if(keep).to_str()
		of_class = |row, class| row.class == class
		line_of = |name, keep|
			"| ${name} | ${count(|row| keep(row) and of_class(row, "easy"))} | ${count(|row| keep(row) and of_class(row, "medium"))} | ${count(|row| keep(row) and of_class(row, "helper"))} | ${count(|row| keep(row) and of_class(row, "hard"))} | ${count(keep)} |"
		module_lines = modules.map(|named| line_of(named, |row| Tree.module_name(row.path) == named))
		nested = count(|row| !(row.helpers.is_empty()))
		code_types = rows.fold([], |seen, row| if row.code_type == "" or seen.contains(row.code_type) { seen } else { seen.append(row.code_type) })
		all_captures = rows.join_map(|row| row.captures)
		declared = all_captures.count_if(|capture| capture.declared).to_str()
		Str.join_with(
			[
				"# The closures passed to `${function}`",
				"",
				"${rows.len().to_str()} sites: ${count(|row| row.in_place)} closures written in place, ${count(|row| !(row.in_place))} named.",
				"",
				"| module | easy | medium | helper | hard | sites |",
				"|---|---|---|---|---|---|",
			]
				.concat(module_lines)
				.concat(
					[
						line_of("all", |_| Bool.True),
						"",
						"${nested} sites sit inside a helper closure (the `note` column); that is said, not classed. Of ${all_captures.len().to_str()} captures, ${declared} take their type from a signature, the rest from the checker.",
						"",
						"## The hard sites, by why",
						"",
					]
						.concat(if rows.any(|row| row.class == "hard") { hard_groups(rows) } else { ["None."] })
						.concat(
							[
								"",
								"## The classes",
								"",
								"The code type is the element of the list the function returns, as its signature declares it, or else as the checker writes the call's type: ${Str.join_with(code_types, ", ")}. A type holds it when it names it by its last part, or holds the checker's spelling of it.",
								"",
								"- easy: every capture is plain data: no arrow in its type, and not the code type.",
								"- medium: a capture's type holds the code type, and it is a local definition, which moves into the emitter's arm with it.",
								"- helper: a capture is a local helper function (an arrow in its type), a definition, which moves the same way. A site with both is a helper site.",
								"- hard: a capture has no type, or holds code or is a function and is a parameter, a pattern's or a `var`, so it can't move; or a definition that would move captures one of those, followed down; or the closure was not found. The `reasons` column says which.",
								"",
								"A definition that moves is followed down: its own captures must each be plain data or another local definition that moves. The `moved` column gives each, `name = {its captures}`.",
								"",
								"A capture is a name the closure uses that a scope of its top-level function binds (a parameter, a definition, a `var`, a branch's or a loop's pattern) outside the closure. Names of the module and of imports are not captures. Its type is the declared one where a signature gives it (the definition's own annotation, or the function's annotation at the parameter, a destructured record's field by name), or else the checker's at its first use, or at its binder.",
								"",
								"## The tag names",
								"",
								"A site's binding is the name its closure is bound to, or for a closure written in place, the innermost helper closure around it (`arithmetic`), or none. A binding that one site alone has gives the tag (`arithmetic` gives `Arithmetic`). Otherwise the top-level function goes first (`binary_items` with `statements` gives `BinaryItemsStatements`), and a site with no binding takes the function's name alone. A tag two sites still share gets `2`, `3`, ... from its second site on, in the order of the files and their lines. Names are made Pascal case by capitalizing each part between underscores.",
							],
						),
				),
			"\n",
		).concat("\n")
	}
}

## The hard sites in groups, one a reason with its names cut to `x` (so
## "`top_place` is a function ..." and "`called` is ..." group together),
## largest first, each with its count and its sites.
hard_groups : List(Inventory.Row) -> List(Str)
hard_groups = |rows| {
	hard = rows.keep_if(|row| row.class == "hard")
	shape = |reason| {
		pieces = reason.split_on("`")
		Str.join_with(pieces.map_with_index(|piece, index| if index % 2 == 1 { "x" } else { piece }), "`")
	}
	var $groups = []
	for row in hard {
		key = shape(row.reasons.first() ?? "")
		if !($groups.contains(key)) {
			$groups = $groups.append(key)
		}
	}
	sized = $groups.map(|key| (key, hard.keep_if(|row| shape(row.reasons.first() ?? "") == key)))
	sorted = sized.sort_with(|(_, a), (_, b)| if a.len() > b.len() { Before } else if a.len() < b.len() { After } else { Same })
	sorted.join_map(
		|(key, members)| {
			sites = members.map(|row| "${Tree.module_name(row.path)}:${row.line.to_str()} (${row.function}: ${Str.join_with(row.reasons, "; ")})")
			["- **${key}**: ${members.len().to_str()} sites: ${Str.join_with(sites, ", ")}"]
		},
	)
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
