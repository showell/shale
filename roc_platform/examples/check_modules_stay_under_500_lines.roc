## cookbook/roc/check_modules_stay_under_500_lines.shale, ported to Roc on Shale's platform:
## each Roc module held to a size, 500 lines at most, its top-level expects
## left out. Its header says the rules; this port keeps its arguments, its
## output and its stops, and leaves out `self_test` (the original's plants
## stay its own).
##
##   shale roc_platform/run.shale script=roc_platform/examples/check_modules_stay_under_500_lines.roc glob=app/**/*.roc
##
## The arguments: `glob` (commas between several, `**/*.roc` by default),
## `tests` (`*Spec.roc,test/`), `exempt` (an exemptions file, `path --
## reason` a line), `limit` (500) and `all` (`all=1` lists every module,
## with the whole file's count when it has expects).
## budget: steps=50000000 reads=100000
app [main!] { lib: "../../cookbook/roc/lib/main.roc", pf: platform "../platform/main.roc" }

import pf.Shale
import lib.Text

main! : {} => {}
main! = |{}| {
	limit_text = Shale.arg!("limit", "500")
	limit = match U64.from_str(limit_text) {
		Ok(n) => n
		Err(_) => {
			Shale.fail!("check_modules_stay_under_500_lines: limit=${limit_text} is no number")
			0
		}
	}
	opts = {
		glob: Shale.arg!("glob", "**/*.roc"),
		tests: Shale.arg!("tests", "*Spec.roc,test/"),
		exempt: Shale.arg!("exempt", ""),
		limit,
	}
	all = Shale.arg!("all", "") == "1"
	r = module_sizes!(opts)
	if all {
		for l in r.listing {
			Shale.print!(l)
		}
	}
	print_findings!(r.summary, r.found)
	if !(List.is_empty(r.found)) {
		Shale.fail!(r.summary)
	}
}

## The summary, each finding, then the summary again (cookbook/findings.shale).
print_findings! : Str, List(Str) => {}
print_findings! = |summary, found| {
	Shale.print!(summary)
	if !(List.is_empty(found)) {
		for l in found {
			Shale.print!(l)
		}
		Shale.print!(summary)
	}
}

comma_items : Str -> List(Str)
comma_items = |s|
	Str.split_on(s, ",")
		.map(Str.trim)
		.keep_if(|x| !(Str.is_empty(x)))

## Whether `path` is in one of the test roots: a folder anywhere in it (`x/`),
## a file name's ending (`*X`), or a whole file name.
in_test_root : Str, List(Str) -> Bool
in_test_root = |path, roots| {
	base = basename(path)
	List.any(
		roots,
		|r|
			if Str.ends_with(r, "/") {
				Str.starts_with(path, r) or Str.contains(path, "/${r}") or Str.contains(path, ":${r}")
			} else if Str.starts_with(r, "*") {
				Str.ends_with(base, Str.drop_prefix(r, "*"))
			} else {
				base == r
			},
	)
}

basename : Str -> Str
basename = |path|
	match List.last(Str.split_on(path, "/")) {
		Ok(b) => b
		Err(_) => path
	}

Exemption : { path : Str, reason : Str }

## The exemptions, each `path -- reason`; a malformed line, a missing path or
## one given twice stops the run.
exemptions_of! : Str => List(Exemption)
exemptions_of! = |file| {
	if file == "" {
		return []
	}
	text = match Shale.read!(file) {
		Found(t) => t
		Missing => {
			Shale.fail!("check_modules_stay_under_500_lines: no exemptions file ${file}")
			""
		}
	}
	var $out = []
	var $number = 0
	for raw in lines(text) {
		$number = $number + 1
		l = Str.trim(raw)
		if l != "" and !(Str.starts_with(l, "#")) {
			place = "${file}:${U64.to_str($number)}: "
			match Str.split_first(l, " -- ") {
				Ok({ before, after }) => {
					reason = Str.trim(after)
					path = Str.trim(before)
					if reason == "" {
						Shale.fail!("check_modules_stay_under_500_lines: ${place}expected `path -- reason`, got `${l}`")
					}
					if !(Shale.exists!(path)) {
						Shale.fail!("check_modules_stay_under_500_lines: ${place}`${path}` is no file")
					}
					if List.any($out, |e| e.path == path) {
						Shale.fail!("check_modules_stay_under_500_lines: ${place}`${path}` is exempted twice")
					}
					$out = $out.append({ path, reason })
				}
				Err(_) => Shale.fail!("check_modules_stay_under_500_lines: ${place}expected `path -- reason`, got `${l}`")
			}
		}
	}
	$out
}

## A text's lines, as Shale's `lines` splits it: a last newline ends a line,
## it does not begin one.
lines : Str -> List(Str)
lines = |text| {
	parts = Str.split_on(text, "\n")
	if Str.ends_with(text, "\n") {
		List.sublist(parts, { start: 0, len: List.len(parts) - 1 })
	} else {
		parts
	}
}

## A file's lines as Shale's `count_lines` counts them: the newlines, and a
## last line that has none.
count_lines : Str -> U64
count_lines = |text| {
	bytes = Str.to_utf8(text)
	newlines = List.count_if(bytes, |b| b == 10)
	match List.last(bytes) {
		Ok(10) => newlines
		Ok(_) => newlines + 1
		Err(_) => 0
	}
}

## A line's shape, all the expect count needs: its first byte (0 for an
## empty line), whether it is all spaces and tabs, and whether it starts a
## top-level expect (`expect` alone, or `expect` and a space).
LineShape : { first : U8, blank : Bool, starts_expect : Bool }

## The count so far: lines counted, expects seen, and whether the last line
## was inside an expect.
Tally : { counted : U64, expects : U64, inside : Bool }

## A line taken into the tally. An expect runs from `expect` at a line's
## start over the lines after it that are blank, indented, or a closing
## `}`, `)` or `]` at the start of a line; the next other line ends it.
tally_line : Tally, LineShape -> Tally
tally_line = |tally, line| {
	goes_on = line.blank or line.first == 32 or line.first == 9 or line.first == 125 or line.first == 41 or line.first == 93
	if line.starts_expect {
		{ ..tally, expects: tally.expects + 1, inside: Bool.True }
	} else if tally.inside and goes_on {
		tally
	} else {
		{ ..tally, counted: tally.counted + 1, inside: Bool.False }
	}
}

## A module's lines as `{ whole, counted, expects }`: the whole file's count,
## the count without its top-level expects, and how many expects it has. It
## walks the bytes once, so a big tree reads without a list of lines a file.
module_count : Str -> { whole : U64, counted : U64, expects : U64 }
module_count = |text| {
	bytes = Str.to_utf8(text)
	word = Str.to_utf8("expect")
	var $tally = { counted: 0, expects: 0, inside: Bool.False }
	var $column = 0
	var $first = 0
	var $blank = Bool.True
	var $matched = 0
	for byte in bytes {
		if byte == 10 {
			starts = $matched == 7 or ($matched == 6 and $column == 6)
			$tally = tally_line($tally, { first: $first, blank: $blank, starts_expect: starts })
			$column = 0
			$first = 0
			$blank = Bool.True
			$matched = 0
		} else {
			if $column == 0 {
				$first = byte
			}
			if $column < 6 and $matched == $column and List.get(word, $column) == Ok(byte) {
				$matched = $matched + 1
			} else if $column == 6 and $matched == 6 and byte == 32 {
				$matched = 7
			}
			if byte != 32 and byte != 9 and byte != 13 {
				$blank = Bool.False
			}
			$column = $column + 1
		}
	}
	if $column > 0 {
		starts = $matched == 7 or ($matched == 6 and $column == 6)
		$tally = tally_line($tally, { first: $first, blank: $blank, starts_expect: starts })
	}
	{ whole: count_lines(text), counted: $tally.counted, expects: $tally.expects }
}

## The paths the globs name, each once, sorted, build output left out.
module_paths! : Str => List(Str)
module_paths! = |globs| {
	var $seen = []
	for g in comma_items(globs) {
		for p in Shale.glob!(g) {
			if !(Str.contains(p, "zig-out/")) and !(Str.contains(p, "node_modules/")) and !(List.contains($seen, p)) {
				$seen = $seen.append(p)
			}
		}
	}
	Text.sort_bytewise($seen)
}

module_sizes! : { glob : Str, tests : Str, exempt : Str, limit : U64 } => { summary : Str, found : List(Str), listing : List(Str) }
module_sizes! = |opts| {
	exemptions = exemptions_of!(opts.exempt)
	roots = comma_items(opts.tests)
	limit = opts.limit
	limit_s = U64.to_str(limit)
	var $found = []
	var $listing = []
	var $modules = 0
	var $tests = 0
	var $over = 0
	var $exempt = 0
	var $unneeded = 0
	for path in module_paths!(opts.glob) {
		text = match Shale.read!(path) {
			Found(t) => t
			Missing => ""
		}
		if in_test_root(path, roots) {
			$tests = $tests + 1
			$listing = $listing.append("${path}: ${U64.to_str(count_lines(text))} lines, a test root's, no limit")
		} else {
			$modules = $modules + 1
			c = module_count(text)
			n = c.counted
			n_s = U64.to_str(n)
			expects_note = if c.expects == 0 {
				""
			} else if c.expects == 1 {
				" (${U64.to_str(c.whole)} with 1 expect)"
			} else {
				" (${U64.to_str(c.whole)} with ${U64.to_str(c.expects)} expects)"
			}
			var $note = ""
			match List.find_first(exemptions, |e| e.path == path) {
				Ok(e) => {
					$exempt = $exempt + 1
					$note = " (exempt: ${e.reason})"
					if n <= limit {
						$unneeded = $unneeded + 1
						$found = $found.append("${path}: unneeded_exemption: ${n_s} lines without expects (limit ${limit_s}) needs no exemption")
					}
				}
				Err(_) =>
					if n > limit {
						$over = $over + 1
						$found = $found.append("${path}: module_size: ${n_s} lines without expects (limit ${limit_s})")
					}
			}
			$listing = $listing.append("${path}: ${n_s} lines${expects_note}${$note}")
		}
	}
	summary = "check_modules_stay_under_500_lines (Roc): ${U64.to_str($modules)} modules, ${U64.to_str($tests)} test files left out; module_size ${U64.to_str($over)} over ${limit_s} lines, ${U64.to_str($exempt)} exempt, unneeded_exemption ${U64.to_str($unneeded)}"
	{ summary, found: $found, listing: $listing }
}
