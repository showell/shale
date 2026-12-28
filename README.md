# Shale

Shale is a small scripting language that AI coding agents write and run in
place of bash and Python scripts. An agent that needs to search a repo, edit
a few files or run a test suite writes a short Shale script, and Shale runs
it with limits: every program it starts has a timeout, every run has
budgets, and a script reads and writes only the folders it is given.

Nothing in it is exotic to a human reader. Scripts look like Lua, with
loops, functions, strings, lists and maps, and a set of builtins for the
usual shell work: files, folders, programs, git, text and JSON. If you can
read a shell script or a Python script, you can read what your agent wrote.

It is for people who already work with a coding agent and want to hand it
more of the shell. Steve, who builds it, uses Claude Code, so the setup below
is Claude Code's, but most of its principles apply to any agentic workflow
where an agent runs commands for you. It runs on Linux x86-64, as the only shell on the box where it
is developed: every command the agents there issue goes through it. The code
here was written by Claude, with human supervision.

## What it looks like

A program, run with a timeout, keeping only the last three lines of its
output:

```
shale <<'EOF'
print(must(run({"git", "log", "--oneline"}, {timeout_ms = 10000, tail = 3})).out)
EOF
```

It prints a line saying how many lines were left out, then the three
oldest commits. `must` stops the script if the program exits non-zero.

Every line under `c/host` that mentions `job_alive`, with its file and line
number:

```lua
for p in glob("c/host/*.c") do
  for g in grep(p, "job_alive") do
    print(p .. ":" .. g.line .. ": " .. trim(g.text))
  end
end
```

A rename across a TypeScript tree, whole words only, passing by
`node_modules`:

```lua
for e in walk_all(".", {kind = "file", like = "*.ts", skip = "node_modules"}) do
  if #grep(e.path, "fetchUser") > 0 then
    edit(e.path, "fetchUser", "loadUser", {all = true, word = true})
  end
end
```

Each `edit` prints what it changed (`edit src/app.ts: 2 hunks, -2 +2
lines`), and `git diff` shows the rest.

A ready recipe from the cookbook, with its arguments as `name=value`:

    shale cookbook:look.shale find=job_alive in=c/host ext=c

When a script asks for something Shale won't do, it stops with one line
that says why and what to do instead:

    ── stopped at stdin:1:7: argument: `read`: "../secret.txt" climbs out of the root with `..`: a folder beside it is reached through a mount, such as `repos:<name>/...` (`shale --help` lists this box's mounts)

## Why use it with agents

A bash one-liner or a Python script can do anything your account can,
including read your tokens. Shale keeps the scripting, adds limits, and
manages your secrets so the agent never sees them:

| | what Shale does |
|---|---|
| **Secrets** | Tokens live in a `secrets` mount that no script can read, list or print. A token reaches a program only through `run`'s `secrets` and `secret_args` (or `http_get`'s `bearer`), and the program's output comes back with it scrubbed to `<secret NAME>`, so it never enters the agent's context. You store one with `shale --secrets` in your own terminal, which the gate refuses to an agent ([docs/SHALE-AGENTS.md](docs/SHALE-AGENTS.md), "Setting up your own secrets folder"). |
| **Bounded runs** | `run` needs a timeout and a keep (`head`, `tail` or `whole`), so a hung test is stopped and a megabyte of build log comes back as its last 40 lines. |
| **Budgets** | Every run has budgets for steps, reads, bytes read and bytes printed (64 KiB unless raised). A run that hits one stops and says which; `--budget NAME=N` raises it. |
| **Stops that say why** | An error is one line with the place and a class (`type`, `index`, `refused`, `budget reads`), usually with the fix. |
| **Confinement** | A script reaches only the folder it runs in and the mounts you name (`name:path`): no `..`, no absolute paths. A program it runs is held to the same folders by the kernel (Landlock), and so is everything that program starts. |
| **Refusals by name** | `run` refuses a shell or an interpreter (`bash`, `python3`, `node`), a text tool Shale already has (`grep`, `sed`), and a program at a path git does not track. `{want = "tag: why"}` runs one anyway, and the reason is logged. A misspelled `name=value` argument stops the run before it starts. |
| **Undo** | Work in a git checkout and `git diff` shows what a run did. `--undo-on-stop` puts back every file a stopped run changed. A `git_merge` that hits a conflict aborts and names the paths. |
| **The gate** | A hook (Claude Code's, set up below) lets through only a `shale` launch (or a logged escape), so an agent stays on Shale instead of drifting back to bash. |

The escapes are logged on purpose: the log is the list of what Shale should
learn next ([docs/SHALE-WANTS.md](docs/SHALE-WANTS.md)). Where Shale is
weaker than the tools it replaces is in
[docs/SHALE-AGENTS.md](docs/SHALE-AGENTS.md), "Where Shale is worse, said
plainly".

## Make it yours

Fork it. Shale is small on purpose, and it was built for one development
box's workflow, so yours will want different builtins, different refusals
and different recipes. That is the point. Point your agents at your fork,
tell them what you want, and let them change it: the language, the gate,
the cookbook. The code here was written by Claude, with human supervision,
and the golden tests and the build's tiers are there to catch a change that
breaks something.
The escape log tells you what your agents keep reaching for; teach Shale
that next.

## Install

**The source is C, in [c/](c/)**: the runtime (`c/shale.c`, `c/script`,
`c/host`, `c/foundation`), the gate (`c/shale_gate.c`, `c/gate`) and the
preludes (`c/preludes`). It needs Linux on x86-64, GCC and TCC. The whole
runtime builds as one C file, links only the C library, and weighs under a
megabyte.

`shale c/install.shale` from a clean checkout builds the release binary,
runs the fast tier and a smoke test, copies it to `~/tools/shale/bin/shale`
and points `~/.local/bin/shale` at it (given a `localbin = ~/.local/bin`
mount line). The hook runs the gate it installs beside it. The build
scripts are themselves Shale, so the first install on a new machine builds
one by hand with TCC and GCC: [c/docs/building.md](c/docs/building.md),
"First install on a new machine". The tests are under "Checks", below.

Zig's own parser stands behind the builtins `zig_decls`, `zig_move` and
`zig_rename`: [zig-ast](https://github.com/showell/zig-ast), a program in a
repo of its own that the host asks. `shale install.shale` in its checkout
installs it where the host looks, `~/tools/zig-ast/bin/zig-ast` under the
`tools` mount. You need it only for Zig work.

## Run a script

A script's root is the folder `shale` runs in. Three ways to start one:

    shale <<'EOF'                         # a heredoc: the usual way
    print("hello from " .. #glob("c/**/*.c") .. " C files")
    EOF

    shale cookbook:look.shale at=README.md:1-3   # a file, with name=value arguments

    shale -e 'print(1 + 1)'               # a one-liner (refused by the gate: outside it only)

A script reads an argument as `arg("pattern", "TODO")`, the second value
its default. A value with a space, `*` or `|` goes on stdin, one
`name=value` a line, after `--args-stdin`.

**Mounts:** a folder outside the root is a mount, listed as `name =
/abs/path` in `~/.config/shale/mounts` and reached as `name:file`. Add `
ro` after the path for a read-only mount. With

    cookbook = /ABSOLUTE/PATH/TO/shale/cookbook

the recipes launch from any checkout, as `shale cookbook:look.shale ...`.

## Using Shale with Claude Code on your project

Build it and set up the cookbook mount as above. The gate below covers the
shell alone: **Claude's own Read, Edit, Write and Grep tools stay
outside it.**
Mount lines also take ` tools`, for a toolchain whose programs a script may
run by path (a newer compiler, a project's `.venv`), a decision you make once,
by hand; and ` secrets`, for a folder of tokens, whose files reach a program
only through `run`'s `secrets` and `secret_args` (and `http_get`'s
`bearer`), never a script.

### Hook it into Claude Code

A PreToolUse hook sends every Bash call Claude makes through `shale-gate`,
which lets through a `shale` launch or a logged escape and refuses anything
else. In `~/.claude/settings.json` (every project) or
`<project>/.claude/settings.json` (one project), merged into any `"hooks"`
already there:

```json
{"hooks": {"PreToolUse": [{"matcher": "Bash|Monitor",
  "hooks": [{"type": "command", "command": "/ABSOLUTE/PATH/TO/shale/tools/shale-gate.sh"}]}]}}
```

- The path must be absolute, and `shale c/install.shale` must have run
  first: **the gate fails closed**, so without
  `~/tools/shale/bin/shale-gate` (or the binary `SHALE_GATE` names) every
  Bash call is refused.
- **To turn it off,** remove that block (Claude Code's `/hooks` menu shows
  it).
- A subagent Claude starts is gated like the session that started it.

### Tell Claude how

Claude learns a gate from its refusals, which is slow. Put this in
`<project>/CLAUDE.md` (or `~/.claude/CLAUDE.md` for every project):

```markdown
## Shale
Top-level Bash calls go through Shale's gate: run a `shale` launch
(`shale <<'EOF'` ... `EOF`, or `shale FILE name=value ...`), plain words only.
Read /ABSOLUTE/PATH/TO/shale/docs/SHALE-QUICK.md before the first one; it
points into docs/SHALE-AGENTS.md for the rest.
When Shale truly can't do it, escape with a first line
`# want: <tag>: <what Shale lacked>`; the call runs and is logged.
```

### What the gate refuses, and what to do instead

| you'd type | what happens | instead |
|---|---|---|
| `npm test`, `git status`, `pytest` at the top level | refused: only a `shale` launch passes | from a script: `print(must(run({"npm", "test"}, {timeout_ms = 600000, tail = 40})).out)` (below); or the escape `# want: tests: run npm test` as the call's first line |
| `node <script>.js`, `python3 -m ...`, `bash -c ...` | refused inside `run` too: Shale is the script | `{want = "tag: why"}` in `run`'s options runs it, recorded in the run's effects (`--verbose`); or the escape |
| `grep`, `sed`, `cat`, `head` | refused: Shale has builtins for these | `grep(p, text)`, `read`, `lines`, `look.shale` (below) |
| `<project>/node_modules/.bin/tsc`, `<project>/.venv/bin/pytest` | refused: a program by a path git does not track | `npx tsc`; for a venv, a ` tools` mount (`venv = <project>/.venv ro tools`, the path absolute) and `run({real("venv:bin/pytest")}, ...)` |
| `npm`, `npx`, `git`, `pytest`, `cargo`, a compiler by name | allowed inside `run` | `run` needs `timeout_ms` and a keep: `head = N`, `tail = N` or `whole = BYTES` |

**`run` returns its result:** `out` (what the program printed, as much as
the keep keeps) and `code`. A failing test run stops the script when you
ask: `must(r)` gives `r` when the program exited 0, and otherwise prints its
output and stops the run, naming the command and its exit. So `print(must(run(...)).out)` shows the tests'
last lines and fails when they fail.

Every gate escape (`# want:`) lands in `~/.local/state/shale/wants.tsv`: the
list of what Shale should learn next
([docs/SHALE-WANTS.md](docs/SHALE-WANTS.md) is ours). `cookbook/read_wants.shale`
reads it back, given a `state = ~/.local/state/shale ro` mount.

### Recipes for any project

The cookbook's general recipes work on any language's files:

    shale cookbook:look.shale find=TODO in=src,tests ext=ts,py   # every TODO, with its line
    shale cookbook:look.shale at=src/app.ts:40-80,README.md:1-20
    shale cookbook:rename_words.shale from=fetchUser to=loadUser ext=ts,tsx

(The gate takes plain words, so `ext=` names extensions; a full glob, with
its `*`, goes on stdin as `like=`, with `--args-stdin`.) The rename, written out
as a heredoc to change:

```lua
for e in walk_all(".", {kind = "file", like = "*.ts", skip = "node_modules"}) do
  if #grep(e.path, "fetchUser") > 0 then edit(e.path, "fetchUser", "loadUser", {all = true, word = true}) end
end
```

`word` matches whole words only (`fetchUserName` is left), but in strings
and comments too: read the summary, then `git diff`. `glob("**/*.ts")`
enters `node_modules`; `walk_all` with `skip` passes it by. The `zig/`, `zig17/`,
`roc/`, `go/` and `ocaml/` cookbooks are for those languages only.

## Where to go next

- **[docs/SHALE-QUICK.md](docs/SHALE-QUICK.md)**, for an agent, first: the
  launch, `run`, the common builtins and the refusals, in one short page.
  Point your agent here.
- **[docs/SHALE-AGENTS.md](docs/SHALE-AGENTS.md)**, for an agent: its
  "Before you reach for the shell" table gives the Shale form of each shell
  habit (`grep -rn`, `sed -n`, `git`, `curl`, a build's errors), then the
  Linux prelude (`run`, jobs, git, http) and the traps.
- **[cookbook/](cookbook/README.md)**, recipes to run or copy, one line
  each in its README, `look.shale` first. Hunts over a Zig, Roc or Go tree
  are in its `zig/`, `roc/`, `go/` and `ocaml/` folders, and Zig's
  0.16-to-0.17 upgrade in `zig17/`.
- **[The tutorial](https://lynrummy.com/shale/tutorial.html)**: lessons
  that run in the browser, the language from the start (Zig Shale's
  browser build, `legacy_zig/web/`).
- **[docs/SHALE.md](docs/SHALE.md)**, the reference: the language, every
  builtin with its cost and errors, the budgets, the runner's flags.

---

The rest of this README is for working on Shale itself.

## Checks

    shale c/build.shale           # the fast tier: every C test, the discipline, the gate: seconds
    shale c/build.shale full=1    # adds the GCC release build, ASan, the goldens, the cookbook's --check and the docs' citations
    shale c/build.shale full=1 plants=due   # also the planted faults whose proof is stale
    shale tests/golden.shale      # a build held to every golden case, from the outside

[c/docs/building.md](c/docs/building.md) says what each tier runs and
costs. The full tier also runs on GitHub, on demand:
`shale cookbook:build_on_github.shale workflow=c-full.yml ref=my-branch`
dispatches [.github/workflows/c-full.yml](.github/workflows/c-full.yml) and
returns, and `run=<id>` reads its verdict later. The golden tests are the one judge of behaviour
([tests/harness/README.md](tests/harness/README.md)). `shale
bench/baseline.shale` is the whole program's baseline, the runtime on an
agent's workloads and the build's time, one TSV a run
([bench/README.md](bench/README.md)).

**Zig Shale**, the first implementation, is frozen in
[legacy_zig/](legacy_zig/README.md), with its `zig build` steps and tools.

## Docs

- [docs/SHALE.md](docs/SHALE.md): the reference (above).
- [docs/SHALE-AGENTS.md](docs/SHALE-AGENTS.md): Shale as an agent's tool on
  Linux.
- [docs/SHALE-WANTS.md](docs/SHALE-WANTS.md): the ledger of what Claude
  reached past Shale for.
- [docs/PORTING.md](docs/PORTING.md): which of Zig Shale's host modules
  were bound to Linux, and what a port to another kernel would replace
  (c/host ports them seam for seam).
- [docs/C-SEAMS.md](docs/C-SEAMS.md): the C's shared design, its values,
  the arena's fidelity, the VM and the host's seams.
- [c/docs/building.md](c/docs/building.md): how the C is compiled, with TCC,
  GCC and its sanitizers.
- [zig-ast](https://github.com/showell/zig-ast): the program behind the
  Zig builtins, and the wire C Shale speaks to it (its wire.zig).
- [legacy_zig/README.md](legacy_zig/README.md): Zig Shale, the first
  implementation, deprecated and frozen.
- [cookbook/zig/README.md](cookbook/zig/README.md): recipes for finding a
  Zig file's seams, moving code along them and judging the move, each
  tested to parse. Copy one and change it.
- [cookbook/roc/README.md](cookbook/roc/README.md): recipes for a Roc
  tree: long lines laid out by `roc fmt`, and two archives judged the same
  machine code.
- [cookbook/go/README.md](cookbook/go/README.md): hunts over a Go tree,
  from Go's own parser: awkward names, nested calls, long and deep
  functions.
- [cookbook/ocaml/README.md](cookbook/ocaml/README.md): queries over an
  OCaml tree, from the compiler's own parser: the match arms naming a
  constructor, and a rename of one name and its uses.
- [cookbook/zig17/README.md](cookbook/zig17/README.md): recipes for
  moving Zig code from 0.16 to 0.17, kept as the shape of the next
  upgrade.

## Lineage

Shale began inside [zig-webbox](https://github.com/showell/zig-webbox), the
Zig web stack behind lynrummy.com, as a confined, budgeted language for a
live site's data, on Linux and on a bare-metal unikernel alike. As the only
shell on our box, it grew from what agents reached for
([docs/SHALE-WANTS.md](docs/SHALE-WANTS.md) is that ledger). The C runtime
was written against the Zig as its oracle, and the golden tests
([tests/harness/README.md](tests/harness/README.md)), each input frozen with
its output, judge its behaviour.
