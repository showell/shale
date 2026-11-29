# A plant for boundaries' `single`: a `##` doc no longer keeps a one-line
# wrapper with one caller (Luke Boswell's roc-style.md: "If documenting a
# helper would take more text than its body, inline it").

## The text with its spaces trimmed.
tidied : Str -> Str
tidied = |s| Str.trim(s)

called : Str -> Str
called = |s| {
	t = tidied(s)
	Str.concat(t, "!")
}
