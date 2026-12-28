# Zig Shale: deprecated and frozen

**This folder is deprecated and frozen.** It is Shale's first
implementation, in Zig. The C in [`../c`](../c) replaced it and is the
source of truth: every `shale` in use is C. Fixes and features go to the
C.

## What is inside

- `src/`: the language (`src/script/`: the lexer, parser, compiler, VM,
  builtins and budgets), the Linux host, the CLI, the signed script route,
  the installed suite, the browser build's module, and their unit tests.
- `build.zig`, `build.zig.zon`, `zig-version`: the build, its dependencies
  and the patched Zig it pins.
- `tools/`: the Zig gate (`shale_gate.zig`, which `../c/gate` ports), the
  hunt's and the timing's test runners, and the scripts that read the
  coverage and benchmark steps' output.
- `coverage/lines.txt`: the coverage floor the unit tests were held to.
- `web/`: the WebAssembly playground and the tutorial's lessons.

The preludes (`src/script/prelude.shale`, `src/shale_prelude_linux.shale`,
`src/shale_prelude_git.shale`) and the zig-ast wire
(`src/shale_zig_wire.zig`) are frozen copies, kept so the Zig builds as it
was. The live ones are `../c/preludes/` and
[zig-ast](https://github.com/showell/zig-ast)'s `wire.zig`.

## Why it is kept

- **The reference.** The C port was matched against it byte for byte:
  every stop text, budget and report line. The golden tests in
  `../tests/golden` were frozen from it, and the harness reads the Zig
  tests' scripts and `web/lessons.js` here when it collects their inputs.
- **The tutorial.** The browser build in `web/` runs the online lessons.

## Building it

It builds with the patched Zig that `zig-version` names (from
[patched-zig-compiler](https://github.com/showell/patched-zig-compiler)),
with [zig-webbox](https://github.com/showell/zig-webbox) and
[zig-ast](https://github.com/showell/zig-ast) checked out beside Shale's
checkout (`build.zig.zon` names them by path), and
[zig-coverage-sdk](https://github.com/showell/zig-coverage-sdk) too for
the coverage and fuzz steps:

    cd legacy_zig && zig build        # zig-out/bin: shale, shale-gate, zig-ast
    cd legacy_zig && zig build test   # the unit tests

The build is best-effort: some tests read the checkout's files by their
paths from before the move into this folder (the docs, the cookbook,
`tools/`), and may fail there. The GitHub workflows
`.github/workflows/test.yml` and `coverage.yml` run it in this folder, on
demand.

## Zig-only docs

What docs/SHALE.md said of Zig Shale alone, which the C does not have: the
site's budgets and examples, the signed script route, the installed suite,
background runs, the Zig API and the tree-walker.

**Plan for the site's budgets.** A whole-chat line scan can't fit: the
chat is about 190 MB. Use what the site keeps instead (the `.count`
sidecars, `walk`'s sizes and times), read parts of files, and use
`budget()` to stop at a point of your own. The site examples do all three.
At a step for 16 bytes, the site's 16 MiB of read bytes cost 1M of its 2M
steps when read, more when scanned for something that is often there (a
step a match).

### The site examples

The scripts in `legacy_zig/src/script/examples/` run as tests (`examples_test.zig`)
against a store shaped like angry-gopher's own data. Its formats come from
angry-gopher's sources:
- **Transcripts:** `chat/<a>_<b>/sessions/<sid>.md` and
  `chat/channels/<name>/sessions/<sid>.md`. Each message is a block,
  `MSG_<sid>_<n>\nfrom: <name>\ndate: <RFC 3339>\n\n<body>`, and blocks are
  joined by `\n\n-------------\n` (`chat_store.zig`, `chat_codec.zig`).
- **Count sidecars:** `<sid>.count`, "<count> <size>\n<offset> <uid>\n".
  `<offset>` is where the last message's block begins, the separator
  before it, or 0 for a first message; `<uid>` is `-` when unknown
  (`chat_count.zig`).
- **Next to each topic:** `<sid>.reactions.jsonl` and the `<sid>.uploads/`
  folder; and, from an older server, `<sid>.lastauthor`, which nothing
  writes or reads now but which angry-gopher's `chat_retire.zig` removes
  with its topic, as `delete_topic.shale` does.
- **Each channel's members:** `chat/channels/<name>.channel`, beside the
  channel's folder (`chat_paths.zig`), not inside it.

Every read-only script among them is also run under the site's own
budgets, and changes nothing.

| script | what it does | how it keeps to the budgets |
|---|---|---|
| `where_the_bytes_are.shale` | each top-level folder's files, bytes and empty files, then the largest files | the prelude's `walk_upto`: a read a folder and an entry, as far as the reads go, then `resume after` |
| `chat_topics.shale` | the chat topic by topic: messages from the count caches, the quiet topics, and the caches stale or missing | reads no transcript: the sizes come from `walk`, the messages from the sidecars; the walk takes at most half the reads, each cache `room_for` one, then `resume after` |
| `stale_caches.shale` | every count cache checked against its transcript's own separators | `count_all`, a transcript of any size, until the read budget has no room for the next; the rest are listed by size; past the reads, `resume after` |
| `find_message.shale` | a phrase found in each topic, with its message's id, sender and date | `find_next`, a megabyte at a time (the call-bytes cap), then 2 KiB read before the match; stops at the read budget, says how far it got and where to resume |
| `topics.shale` | every topic with its message count | `count_in` of `MSG_` a transcript, `count_all` past the cap: none held |
| `big_files.shale` | files over a size | `walk_upto`, files only, then `resume after` |
| `bad_utf8.shale` | every text file (by extension) that is not valid UTF-8, with where its first bad byte is | a read a text file, and the walk; past the budgets, `resume after` |
| `dup_topics.shale` | the topic names in more than one conversation (a DM or a channel), with where each is; no message text | reads no transcript: the walk alone, as far as the reads go, then `resume after` |
| `dup_refs.shale` | the message references (`MSG_<topic>_<n>` in a message) to the topic names in `DUPS`, filled from `dup_topics`' output, each with how it resolves; no message text | each transcript read a chunk (the call-bytes cap) at a time, the chunks overlapping; stops, named, when the reads have no room for the next |
| `delete_topic.shale` | one topic deleted, as `chat_retire.zig` does: its transcript, sidecars and uploads | a change each |
| `first_change.shale` | one small change, a folder and a file, easy to check and to undo | |
| `stale_topics.shale` | every topic untouched for 30 days (its transcript's modified time), with its message count and that time | as `topics.shale` |
| `delete_stale_topics.shale` | the topics given (`topics=`), each deleted as `delete_topic.shale` does, after every one is checked there and still 30 days untouched: one that is not removes nothing | a check of the changes left first, then five changes a topic at most |

#### How large a site each script fits

Zig Shale's `zig build shale-scale` (`legacy_zig/src/shale_scale.zig`) generates a store shaped
like angry-gopher's at a growing number of topics (10, 100 and 1,000
messages a topic) and runs each read-only script on it, atomic and
background, under the site's budgets, until it no longer fits; it prints
a table of the largest site each fits and what stopped it.

**Atomically, the reads bind first.** Every `walk` stat is a read (a store
call, a disk command on metal), so at the site's 500 reads a script that
walks the chat answers for at most a couple of hundred topics, and
`chat_topics`, which keeps half its reads for the count caches, for a few
dozen. **In the background** (10,000 reads) the arena or the steps bind
instead, and the scripts fit several times more. At angry-gopher's scale
(its chat is about 190 MB) nothing that reads transcripts finishes in one
run: each stops on its budget, says what it found, and where to resume.

Zig Shale's `zig build script-bench` timed the interpreter's hot paths in ReleaseSafe
(a loop, a list, a map, calls, strings built by `..` and by `join`, a scan
and a whole read), the VM's beside the tree-walker's. This box's runs
differ by up to half from one day to the next: compare runs made side by
side, never a day's with another's (`legacy_zig/tools/bench.shale` reads
the logs of both).

### On the live site: `script_route`

`shale.script_route` (`legacy_zig/src/script_route.zig`) is the reusable half of an
application's `POST /admin/script`, which angry-gopher mounts. Every
refusal comes before the script runs, in this order, each with its status
and reason:
1. the roots: 500 `bad_config` when the auth root and the data root nest
   (before the body is read);
2. the envelope, read: 400 `malformed`;
3. the server's config (`{auth}/shale.conf`): 403 `no_key` when there is
   none (the route never falls open), 500 `bad_config`;
4. the Ed25519 signature: 403 `bad_signature`;
5. the target: 403 `wrong_target`;
6. the expiry: 403 `expired`, or `expires_too_far`;
7. the sequence: 409 `replayed` at or under the last one run, 503
   `sequence_unreadable`;
8. the mode: 501 `no_background` on a host that steps no background run,
   503 `busy` while one runs, 409 `not_running` for a kill with none;
9. the sequence written, the source kept (`{auth}/shale/runs/<n>.shale`)
   and the start logged, then the store made durable (`store.makeDurable`,
   which each host sets): 503 `not_recorded` when any of it failed.

Then the script runs and the reply is in the runner's layout: an atomic run
is 200 however it ended (500 when its end could not be logged), a
background run's start is 202 with its number, and a kill is 200. The
envelope's format, and the `mode` field (`background`, `kill`), are in the
file's header.

**Keys and the sequence.** A key is set only by `installKey`
(angry-gopher's `/admin/script-key`), which raises the sequence to the
clock's seconds with it. A missing sequence file is refused, never read as
0, and a key set again reopens nothing signed before.

**The roots.** The route refuses when the auth root and the data root
nest, by their spellings. Symlinks inside the data root are not checked
(metal has none).

**The signer is gone** (2026-11-17): Shale's `shale-sign`, which made the
key pair and signed a script, was a relic of bare metal. angry-gopher
removed its `/admin/script` route on 2026-11-18, so nothing imports the
route now; it goes with the Zig source.

### The installed suite: scripts on a schedule

**An application's own scripts, run every so often** (`legacy_zig/src/shale_suite.zig`):
it declares each as `{name, source =
@embedFile(...), args, period_s}`, installs them once (`Suite.install`, with
its long-lived allocator, the background budgets and the auth paths), and
calls `suite.step(io, now)` from its `between`, which answers a `Wake`.

- **Each runs as a background run**: it only reads, a slice at a time
  between requests. A change is the background run's `argument` error.
- **On a schedule**: every script at the first step, then every
  `period_s` from when it was due (`wake.periodAfter`), never from when it
  ran, so lateness does not accumulate. One runs at a time.
- **A signed background run goes first**: while one is going, the suite
  waits.
- **What it keeps**: each name's last run, `{auth}/shale/suite/<name>.out`,
  replaced whole: its first line `<unix seconds> <how it ended>`, then what
  it printed, at most 64 KiB (the run's output budget, capped). A line in
  `shale/log` as each ends. `readKept` reads one; `writeStatus` is a GET's
  page of them.
- **Not built: running one by name on request** (it would be a run behind
  the admin's bearer key alone, with no signature).

### For a host

#### The Zig API

```zig
script.run(io, backing_allocator, root, source, budgets, now, out) -> Result
```

The `Result` owns the run's arena, so call `result.deinit()` when done. It
says:
- whether the run finished, or where it stopped: line, column, class, the
  budget if a budget stopped it, and the function it was in;
- what `print` wrote, a prefix of `out`;
- every store change the script attempted, in order, each with its outcome.

A script's top-level `return v` ends it; `v` goes nowhere.


#### The contract: a run as a host sees it

**`legacy_zig/src/script/process.zig` is the whole of what a host may know of a
run:** the VM is an opaque box to the kernel. A host starts a run with
`Process.start` (or `startWith`, which takes `Options`: the mode, the
script's values for `arg`, and on Linux the host, its path hook and the
preludes after the core's), steps it with `step`, reads `output`,
`status` and `effects`, and ends it with `kill`, and touches nothing
else of the script module's insides. A source that doesn't parse or fit
gives a process already stopped, saying why.

- **A slice** (`step(.{ .steps, .now })`) ends between ops, after at most
  `steps` **or after any store call**, whichever comes first, and says
  `paused`, `finished` or `stopped`; `now()` is the slice's clock. A store
  call is synchronous, so its end is where a host can let a request in,
  whether it returned or failed into an `attempt`. Pure work is cut by
  `steps`; a builtin is never cut, its work bounded by the caps instead
  (`call_bytes`, `call_entries`).
- **It owns all it holds,** from the allocator `start` is handed, never a
  request's heap: the values' arena, the machine's memory and its
  output, each under its budget. `kill` gives back every byte, whatever
  state the run is in.
- **Two modes.** `atomic` runs whole inside one handler, and may change
  the store. `background` is stepped in slices between handlers and
  **only reads**: `replace`, `append`, `edit`, `mkdir`, `remove` and
  `remove_tree` are `argument` errors naming `atomic`. A script that
  finds and then deletes is a background run to find, then an atomic
  one to act.
- **The one-shot route and the runner run through it too** (slice after
  slice, with nothing between), so every test holds the contract
  (`process_test.zig`).

#### The VM

**A script runs on a bytecode VM** (`legacy_zig/src/script/compile.zig`,
`legacy_zig/src/script/vm.zig`). The route and the runner use it. The tree-walker
(`interp.zig`) stays in the tests as the second implementation. The VM is
a stack machine over the walker's own semantics: every operator, index,
builtin and charge is the walker's code, called from an op. What is the
VM's own is the control flow: the operand stack, the frames, the loops'
hidden slots, and `attempt` as a frame marked with its answer. It never
recurses, so a run's whole state is data, which a `yield` can keep.

**The same run, step for step.** The walker charges a step as it enters
each node, and checks the depth budget there. The compiler keeps those
enters in the walker's order, each with its node's place and its depth in
its function, and hangs each run of them on the op whose work follows.
The VM charges a run at once when it fits the budgets, and node by node
when it doesn't, so a stop names the same node.

**The gate.** In the tests every `script.run` runs twice: the VM on the
store it was given, and the walker on a copy made before (same path
length, same file times). The two must agree on the output, the
effects, the stop (class, budget, line, column, function, message), the
steps, the work counted, the arena held, and the store each leaves, so
every test that runs a script is a parity test (`gate_test.zig`). A
difference panics with both runs, and the test it happened in is the
reproduction.

**The machine's memory is not the arena.** The frames, the operands and
the code come from the machine's own arena (the `machine` budget,
`machine_bytes`), beside the values' arena, so the two engines take the
same values' arena and stop on it at the same place.

Speed is not the VM's point (Zig Shale's `zig build script-bench` timed the
two side by side, within noise of each other); the state a yield can keep is.

**`yield` under the tree-walker.** The tree-walker kept as the VM's second implementation never collects,
so the tests' gate holds a script that yields to the same output,
effects and stop, but not to the same steps or arena.

#### The Zig stack, and the run's memory

- Metal's stack is 16 MB, and Linux's main thread has 8 MB.
- Debug frames are about a kilobyte, so the call depth times the nesting
  (64 × 200) would need about 20 MB.
- So the walk is bounded by the **depth** budget instead, and its
  recursive frames are kept small. The VM (above) never recurses, but
  keeps the depth budget exactly, so a script stops at the same place on
  either.
- `interp_test.zig` measures the deepest parse and the deepest walk and
  holds both under 4 MB in Debug, and the VM's run of the same script
  under 512 KiB.

**The run allocates its values only from its arena** and writes only
the caller's `out`; the machine's own memory (the frames' slots, the VM's
operands and frames, the compiled code) comes from the caller's
allocator beside the arena, bounded by the call-depth and depth budgets
and by `machine_bytes`, and freed when the run ends. It assumes no threads. `legacy_zig/src/script/portable_test.zig` reads each of the
module's sources and refuses anything that names the host outside its
tests: `std.posix`, `std.os`, `std.c`, `std.process`, `std.Thread`,
`std.time`, `Io.Dir`, `Threaded`, `page_allocator`, `std.debug.print`, and
`std.fs` other than `std.fs.path`. The test also checks that its own list
holds every source of the module.
