# Design: raw text by the line, Zig's `\\` strings (proposed)

**Status:** proposed, 2026-12-16; nothing is built. It answers the quoting
work of the shale-quoting branch: a `.` path part dropped, the `\$` stop,
and `run` stopping at a mount path. What is left is the cost of writing
text that holds backslashes and brackets.

## The problem

Shale has two ways to write text:

- `"..."`, with escapes. A regex pays twice: `"^(\\d+)\\t(.*)$"` is the
  pattern `^(\d+)\t(.*)$`. A count of the `.shale` lines holding a
  doubled backslash, on 2026-12-16: shale 236, kava-compiler 128, roc-apps
  71, essay-surface 35.
- A long string, `[=[ ... ]=]`, which is raw. It needs a closer that the
  text doesn't hold, and its first and last newlines follow their own rules
  (one after the opener is dropped; one before the closer is kept). Code
  being edited is full of `]]` and `]=]`, so a writer picks a level by
  looking. `.shale` lines holding `[=[`: shale 125, roc-apps 28,
  essay-surface 6.

## The proposal

A line whose first non-blank characters are `\\` is one line of a raw
string: the bytes after the `\\`, to the end of the line, exactly as
written. Lines in a row, each starting `\\`, make one string, joined by
`\n`, with no newline at the end. This is Zig's multiline string literal.

```
local pattern =
  \\^(\d+)\t(.*)$
local old =
  \\if (x[i]] == "a\n") {
  \\    return;
  \\}
print(re_find(line, pattern))
```

- **Nothing to close, nothing to escape.** No closer can clash with the
  text, and a backslash is a backslash.
- **The indentation is the code's, not the text's.** Blanks before `\\` are
  not part of the string, so a raw string sits at the code's indentation.
- **The end is the line's end.** The expression goes on on the next line
  that does not start `\\`:
  ```
  local r = re_find(line,
    \\^(\d+)\t(.*)$
  , {nocase = true})
  ```
  That is awkward for a short pattern in the middle of a call, which is the
  common case. Zig lives with it; the lean below keeps it.
- **A trailing newline** is written as an empty last line (`\\` alone),
  so a file's content ends the way the file does.
- **`\\` cannot start a line today:** a `\` outside a string is a syntax
  error, so no script changes meaning.
- **A CR before a line's end** is refused, as Zig does: the text a line
  holds is not the line's ending.

## What it does not change

- `"..."` and its escapes stay. `[=[ ... ]=]` stays: it still suits a long
  block pasted whole, and there are well over a hundred of them to keep.
- No interpolation, no escape inside `\\` lines.
- The heredoc that carries a script to `shale` is untouched: `\\` lines
  are plain text to the shell inside a quoted heredoc, as `$` is.

## Where it lands

- c/script/lex.h: one token, `TOK_STRING` like the others, read line by line
  while the next line's first non-blank characters are `\\`. Positions
  for errors point into the line.
- docs/SHALE.md's table of values, SHALE-QUICK.md's "String escapes"
  bullet, and the `\$` stop's text, which can say "or a `\\` line".
- Tests, each side: a one-line and a three-line string; blanks before `\\`
  dropped, blanks after kept; `\\` alone as an empty line; a comment
  line between two `\\` lines ends the string; a CR refused; a `\` not
  doubled still a syntax error.

## Questions, each with a lean

1. **Build it?** Lean: yes. It is small (the lexer and its tests), and
   every regex in a recipe gets shorter and plainer.
2. **Also a one-line raw form inside an expression,** such as Zig's lack
   of one or Python's `r"..."`? Lean: not now. Wait until the `\\` form
   has been used for a week, then count the awkward calls.
3. **Rewrite the existing doubled backslashes?** Lean: no sweep. Rewrite a
   recipe's patterns when it is next edited for some other reason.
