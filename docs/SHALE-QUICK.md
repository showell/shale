# Shale, quickly: what an agent needs first

The short version of [SHALE-AGENTS.md](SHALE-AGENTS.md), enough to work
in Shale without reading it; "Where to look next" says where to go from here.

## The launch: the only shell call the gate passes

Every Bash call is one `shale` launch (the gate is `c/gate/gate.c`):

    shale [FILE] [--args-stdin] [NAME=VALUE]... <<'TAG'
    ...the script...
    TAG

- **One heredoc per call.** `<<'TAG'` is quoted, the TAG is `[A-Z_]+`, its
  last line is `TAG`, and no earlier line is `TAG`.
- **Plain words only** on the first line: no quotes, `$`, backticks, `\`,
  tabs, or `;|&<>()*?`. So no pipes and no `&&` chains, except one leading
  `cd DIR && `, where DIR is `~/showell_repos`, a folder below it, or a
  mount's folder (never the home folder, `~/.ssh`, `~/.config` or `~/.claude`).
- **The options it passes:** `--verbose`, `--undo-on-stop`, `--args-stdin`,
  `--check` (parses and compiles, runs nothing), `--budget NAME=N`, `--help`
  (the mounts in force) and `--version`. It
  refuses `-e` and `--root`.
- **With a FILE**, the launch runs that script (`shale cookbook:look.shale
  at=README.md:1-3`); with no FILE, the heredoc is the script.
  `NAME=VALUE` goes with either and is read as `arg("NAME", default)`. An
  argument the script never reads stops the run before it starts. A value
  with a space, `*` or `|` goes on stdin, one `NAME=VALUE` a line, after
  `FILE --args-stdin`.
- **The escape**, when Shale truly can't do the job: a first line
  `# want: <tag>: <what Shale lacked>` (or `# out-of-scope: <tag>: <why>`),
  the tag `[a-z0-9-]+`. The rest of the call runs as plain shell and is
  logged to `~/.local/state/shale/wants.tsv`.

```
cd ~/showell_repos/shale && shale who=steve <<'EOF'
print("hello, " .. arg("who", "nobody") .. ": " .. #glob("c/preludes/*.shale") .. " preludes")
EOF
```

The run stops on its first error, in one line that gives the place and a
class (`type`, `index`, `argument`, `refused`, `budget steps`, ...).

## `run`: a program, bounded

```lua
local r = run({"git", "log", "--oneline", "-3"}, {timeout_ms = 10000, tail = 3})
print(r.code, r.ended)   -- 0  exit
print(must(r).out)       -- must(r) stops the run unless the program exited 0
```

- **Required:** `timeout_ms` and one keep: `head = N` or `tail = N` (lines,
  any amount of output), or `whole = N`, **a byte limit**: output past N
  bytes stops the run (`whole = 100 is a byte limit, and the output was
  3910 bytes`). Use `tail` for builds and tests.
- **Other options:** `cwd` (a Shale path, `repos:roc-chat`), `env = {K =
  "v"}`, `stdin` (a string), `nice = 19`, `cpus = {0}`, `want = "tag: why"`,
  `cpu_budget_ms`, and the line filters `re`, `not_re` and `nocase`. The full
  list is in SHALE-AGENTS.md, "On Linux, the Linux prelude".
- **The answer:** `out` (what the keep kept, stdout and stderr together),
  `code` (the exit code), `ended` (`"exit"`, `"timeout"` or `"signal"`),
  `ms`, `cpu_ms` and `argv`. A program that fails doesn't stop the run;
  `must(r)` does that, printing `out` and naming the program.
- **Refused inside `run`** (`c/host/host_refusals.c`): shells and
  interpreters (`bash`, `sh`, `python3`, `node`, ...), text tools (`head`,
  `tail`, `wc`, `cat`, `sort`, `uniq`, `cut`, `awk`, `tr`, ...) and wrappers
  (`env`, `xargs`, `timeout`, `nice`, `taskset`, ...) run only with `want =
  "tag: why"`, which is logged. `sed` and `grep` (and `rg`) are refused even
  with a want. A program at a path git doesn't track is refused too, unless
  a `tools` mount holds it.
- **What to use instead:** `count_lines(p)` for `wc -l`; `lines(read(p))`,
  `take` and `last` for `head` and `tail`; `grep`, `grep_tree` and
  `re_lines` for `grep`; `edit` for `sed -i`; `sort` and `unique` for `sort |
  uniq`; and `run`'s own `tail` and `re` for `cmd | tail` and `cmd | grep`.
- **Mount paths in an argv are not resolved:** pass `real("cookbook:x")`; `run` stops at one. A nested `shale` is exempt, since it resolves mount paths itself, and so is an argument holding whitespace (prose, such as a title `cookbook: fix x`).
  An argument (not the program) that starts with one of the script's
  mounts and a `:` (`build:x/y.wasm`) stops the run, naming `real(...)`;
  `HEAD:path`, `user@host:path` and `a:b` pass untouched.
  Keep `timeout_ms` under the Bash call's own timeout (120 s unless raised).

## The builtins used most

Signatures as in `docs/SHALE.md` and `c/preludes/*.shale`; `opts?` may be
left out. Positions in strings are 1-based.

| call | what it does |
|---|---|
| `read(p[, offset[, n]])`, `read_or(p, default)` | a file whole (or `n` bytes from a 0-based offset); `read_or` gives `default` for a missing file |
| `lines(s)`, `words(s)`, `split(s, sep)`, `join(l, sep)` | text to lists and back |
| `grep(p, literal)` | a file's lines holding the literal, as `{line, text}` |
| `re_lines(s, pattern, opts?)` | the lines matching a regex, `{line, text}` (`invert`, `nocase`) |
| `grep_tree(place, needle, opts?)` | `grep -rn`: `{hits, files, passed, cut}`, each hit `{path, line, text}`; `ext = {"c"}`, `regex`, `nocase`, `context = N`, `skip`, `most` |
| `glob(pattern[, {hidden}])`, `walk_all(p, opts?)` | paths (`**` any folders); `walk_all` takes `skip` and `like` |
| `edit(p, old, new[, {all, word}])` | replaces a literal; it stops if `old` is missing, or found twice without `all` |
| `edit(p, {{old = a, new = b}, ...})` | several edits, one write, none made if any fails |
| `replace(p, s)`, `append(p, s)`, `create(p, s)` | writes a whole file, adds to one, or makes a new one (`create` refuses an existing file) |
| `count_lines(p)`, `exists(p)`, `mkdir(p)`, `remove(p)`, `copy(from, to)` | as named; `mkdir` makes the parents |
| `starts_with(s, t)`, `ends_with(s, t)`, `contains(s, t)`, `find(s, t[, from])` | literal tests; `find` gives a position or nil |
| `sub(s, i[, j])`, `trim(s)`, `upper(s)`, `lower(s)` | Lua's `sub` (negatives count from the end); ASCII case |
| `re_find(s, pattern, opts?)`, `re_replace(s, pattern, new)` | a match `{at, text, groups, group}` or nil; replace every match (`\1` a group) |
| `keys(m)`, `get(m, k[, default])`, `has_key(m, k)` | maps; a missing key read as `m[k]` stops the run |
| `push(l, x)`, `pop(l)`, `sort(l[, order])`, `take(l, n)`, `last(l, n)`, `unique(l)` | lists |
| `tostring(v)`, `parse_int(s)`, `tonumber(s)` | `parse_int` gives nil for anything but an integer |
| `print(...)`, `fail(msg)`, `attempt(f, ...)` | print; stop the run; call your function `f` and catch its stop as `{ok, error, class}` |
| `arg(name[, default])` | a launch's `NAME=VALUE` (an integer or boolean default reads it as one) |
| `run(argv, opts)`, `must(r)`, `real(p)` | above |
| `json_read(s)`, `json_write(v)`, `http_get(url, opts?)` | JSON (lists count from 1); a GET by curl |
| `use("mount:lib.shale")` | a top-level statement: a library's functions and `const`s, from that line on |
| `git_status(repo)`, `git_log(repo, {n, range})`, `git_diff(repo, {range, stat})`, `git_show(repo, "rev:path")` | read git; `repo` is a Shale path, `""` for the root |
| `git_commit(repo, msg, {add = "tracked" \| "all" \| {paths}})` | commits and gives the new head; no `must` needed (git calls stop by themselves) |
| `git_push(repo, opts?)` | the branch to its upstream; `{branch = b}` sets one; `{to = "main"}`, `{tag = "v6"}`, `{delete = b}`, `{lease = true}` |
| `git_fetch(repo, opts?)`, `git_pull_ff(repo)`, `git_merge(repo, ref)` | over ssh too, which a plain `run` of git can't do |

## The language's refusals that agents hit

Shale reads like Lua, but it refuses these, each with a one-line stop that
says what to write:

- **Loops:** `for x in list do`, `for i = a, b[, step] do`, and `while c do`,
  with `break` and `continue`. `for k, v in pairs(m)` is refused (`several
  loop names`), and so are `pairs` and `ipairs`. Walk a map as `for k in
  keys(m) do ... m[k] ... end`.
- **No `:` method calls** (`s:upper()`): call the builtin, `upper(s)`.
  There's no standard library either (`string.`, `table.`, `os.`, `io.`).
- **Functions** are top-level `function name(a, opts?)`, declared above
  their first call. There's no `local function`, no closures, and functions
  aren't values. A function sees only its parameters, its locals and the
  `const`s above it, never the script's `local`s.
- **One value at a time:** no `local a, b = ...`, no multiple assignment, no
  multiple returns (return a list or a map).
- **Integers only:** `/` and float literals are refused; `//` divides.
- **String escapes** are only `\n`, `\t`, `\r`, `\0`, `\xHH`, `\\`, `\"` and
  `\'`; any other (`\$`, `\(`) stops the run. A `$` needs no backslash, not even
  inside a heredoc: a shell command's `$` is written bare (the stop for `\$`
  says so).
- **Long strings are `[=[ ... ]=]`**; Lua's `[[ ... ]]` is refused, because
  code being edited is full of `]]`.
- **Patterns are regular expressions**, not Lua's `%d` (`"\\d+"`). `grep` is
  a literal, so `grep(p, "%(")` finds nothing and doesn't complain.
- **No `error`, `pcall`, `type`, `require` or metatables:** use `fail`,
  `attempt` and `use`. A builtin's name can't be reused for your own
  function (`abs`, `count`, `path`, `table`).

## Paths and mounts

A script reads and writes under its root (the folder it was launched in)
and its mounts, written `name:path`. `shale --help` lists the box's mounts.
The ones agents use:

- `repos:` the folder of repos (`repos:roc-chat/README.md`)
- `build:` lanes and build output (`build:lanes/<lane>`)
- `scratch:` the session's temporary files (`fresh_dir("scratch:", "x")`)
- `cookbook:` Shale's recipes and libraries
- `memory:` the memory folder

A `.` part is dropped, so `./x` is `x`, `a/./b` is `a/b` and `.` is the
root; every other part is a name, so `..`, `a//b` and `x/` stop the run.

Refused: an absolute path (`/etc/x`; when a mount holds it, the stop
names the `name:path` to write), `..`, any symbolic link, a secrets mount's files, and a write
through a read-only mount (`state:`, `tools:`). A program `run` starts can
reach only the root, the mounts and the system's folders (Landlock).

## Where to look next

- **A shell habit's Shale form** (`grep -rn`, `sed -n`, `git`, `curl`, a
  build's errors): SHALE-AGENTS.md, "Before you reach for the shell".
- **Ready recipes:** [cookbook/README.md](../cookbook/README.md). Its
  "Playbooks" cover recurring asks, `look.shale` reads lines and finds
  literals, and `run.shale` reports a command's verdict.
- **`run`'s every option, jobs (`job_start`), processes, the git prelude,
  JSON, secrets and confinement:** SHALE-AGENTS.md, "On Linux, the Linux
  prelude" and "Git, in the git prelude".
- **More Lua traps:** SHALE-AGENTS.md, "If you write Lua". **Budgets**
  (`--budget NAME=N`, a script's `-- budget:` line): its opening section.
- **Every builtin, with its cost and errors:** [SHALE.md](SHALE.md).
