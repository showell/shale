# Building C Shale: the ladder

This file says how C Shale is compiled, during the port and after it, and
why each build exists. Two priorities set its shape. During the port, the
C must build for Linux x86-64 quickly. After the cut-over from Zig, the
runtime must be fast on the work that matters: cross-file greps, hunts and
edit sweeps.

## The compilers

- **TCC** (the Tiny C Compiler) compiles in one pass with almost no
  optimization, about ten times faster than GCC does at `-O0`. `tcc -run`
  compiles and runs a file in one step. It is the inner loop and never
  builds what we ship. The box's TCC is Ubuntu's 0.9.27 snapshot, and it
  has bugs: it miscompiles a struct of 9 to 15 bytes returned straight into
  another call as its argument, and it passes structs through `...` wrongly
  (`style.md` steers around both). The discipline check holds the first,
  with a canary that fails when TCC gets it right; the tier's frozen
  outputs, run under TCC, are the guard for the rest.
- **GCC** builds everything else: the sanitizer builds, the warnings build
  and every binary we run. It needs no LLVM.
- **Clang** builds only the browser playground, later, since GCC and TCC
  can't target wasm. It is the one LLVM exception.

C Shale builds as one translation unit (`style.md`, "Files"), which suits
both ends: TCC compiles the whole program at once, and GCC sees every
function at once, so it inlines across modules as link-time optimization
would.

## During the port

`shale c/build.shale` is the fast tier; `shale c/build.shale full=1` adds
the rest. Run the fast tier on every edit. Run the full tier before a
merge, and defer it while you're about 90% sure it has nothing new to say.
A change to a prelude or to docs/SHALE-AGENTS.md always has something new
to say: the goldens freeze prelude line numbers in their stop messages and
each docs example's line, so run `shale tests/golden.shale` before pushing
one.

**The full tier on GitHub.** `.github/workflows/c-full.yml` runs `shale
c/build.shale full=1` (or `plants=all`) on an Ubuntu 24.04 runner, the
box's Ubuntu, so a heavy run leaves the box's two cores free. It is
`workflow_dispatch` only, never on a push, a PR or a schedule:
`shale cookbook:build_on_github.shale workflow=c-full.yml ref=<branch>`
dispatches it and returns, and `run=<id>` reads its verdict later, with the
tier's `PASS full` and wall time. The runner starts with no `shale`: it
builds the first one as "First install on a new machine" below says and
installs it by `c/install.shale`, under a mounts file the workflow writes for
itself, and runs the tier under the runner's own umask, 022 (the golden
tests set their own, below). Beside the checkout it installs what the tier reaches for: TCC, the
pinned Zig and zig-ast built by it, roc-ast, go-ast, ocaml-ast, the pinned Roc nightly
and roc-types under `~/tools` (with a second nightly, a pin roc-types
refuses, for rewrite_module_calls_as_method_calls' goldens), and every sibling `tools/doc_check.shale`
names checked out beside shale for the docs' citations, as the box has them. The tier's whole output is the run's
`c-full-log` artifact.

| Build | Compiler | Tier | What it's for |
|---|---|---|---|
| Every test, built and run | TCC | fast | does it compile, do the tests pass |
| The discipline check and the C `shale --check` smoke test | TCC, Shale | fast | the style rules hold; the command still works |
| Every test under the sanitizers | GCC `-O0`, ASan and UBSan | full | use after free, overruns, leaks, undefined behavior |
| The code at `-O2 -Werror`, run nowhere | GCC | full | the warnings only the optimizer finds (`-Wrestrict`, some `-Warray-bounds`) |
| Every planted fault not yet proven | TCC, or GCC's ASan where the plant names `build = "asan"` | full | each test proven able to fail, once |
| A block's scripts and the gate's golden cases, held to their frozen outputs (`c/tests/frozen/`) | each build's `shale` and `shale-gate` | fast and full | the VM's, the host text calls' and the Zig tools' scripts; every hook input the gate answers |
| `c/shale.c` at `-O2` | GCC | full | the binary the golden tests judge |
| The golden tests, `tests/golden.shale`, under that binary | Shale | full | every input the harness collects, held to its frozen output: the one judge of Shale's behaviour |
| Every cookbook file's `shale --check`, under that binary | Shale | full | each `.shale` under `cookbook/`, plants included and the Roc and Zig recipes left out, parses and compiles; a failure is named, the count printed |
| The cookbook's two lints, `cookbook/check_recipe_names.shale` and `cookbook/check_walk_parts.shale`, over the cookbook | Shale | full | every recipe named for what it does; no loop over `walk(` loses its later parts |
| Shale's docs' citations, `tools/doc_check.shale` (`self=. at=repos: only=shale`), its fixtures first | Shale | full | every path and name the docs cite resolves, here or in a sibling the `repos` mount reaches; under a second |

**The golden tests** ([tests/harness/README.md](../../tests/harness/README.md))
are every input the harness collects, frozen in `tests/golden/` with the
output a C `shale` gave it, masked. The full tier runs them last, under
`c/out/release/shale`, as a phase of its own (`golden`). `shale
tests/golden.shale bin=<path>` runs them under any binary; `shale
tests/golden.shale freeze=1` rebuilds them from `bin` (the release build
unset), and refuses a changed case that `refreeze=` does not name: a
deliberate change refreezes the cases it names, and its commit says why for
each. Their run's folder is padded to a fixed length, and they run under
umask 002 whatever the caller's (tests/golden.shale sets it), so they hold
on any box.

**The frozen outputs** (`c/tests/frozen/`, c/build/lib.shale's "Frozen
outputs") hold what the vm, host_text and host_zig blocks' scripts print
under every build, and the gate's golden cases
(`c/tests/frozen/gate/cases.txt`, c/build/gate_golden.shale), each hook
input with the answer `shale-gate` gives it. Both tiers run them under
every build. `shale c/build.shale refreeze=<block>[/<name>]` writes the
named ones from the first build's run, for a deliberate change. No gate runs
the cookbook's self-tests (Steve, 2026-12-20): the language is settled, so
the cookbook's gate is its `--check`, and whoever changes a recipe runs its
`self_test=1`.

No test runs at `-O2` during the port (Steve, 2026-11-17): the
optimizer's value then is its warnings, and the sanitizers at `-O0` are
where the real bugs show up.

**A plant is a one-time proof** (Steve, 2026-11-17: "We don't want
overkill on plants... don't want to pay too much in future builds"). Once
a plant is caught, its proof is kept in `c/out/proofs/<phase>.json`, not
tracked: the plant's own text (its fields and the block's flags) and the
SHA-256 of each file it stands on (`sha256sum`, so a lane's worktree needs
no git), the file it plants its fault in and
the test file of its aimed tests (and, for a part, the binary it builds;
for the harness fixture's plants, the fixture and its `.expected`).

**A plain `full=1` runs no plants** (Steve, 2026-11-18: the care goes into
reading a refactor and judging its risk, and a clearly safe change is tested
minimally). Every plant is still held to the tree: its `old` must be in its
file exactly once and its aim must name its tests, or the tier fails, loud.
**`full=1 plants=due`** runs the plants whose proof is stale (their text or
files changed) and skips the rest, each block saying how many ran and how
many were skipped as already proven. Use it when a lane changes a test or a
plant, or the code a plant guards in a way that matters.
**`full=1 plants=all`** forgets every proof and runs every plant. Use it
after a change no proof can see: a new compiler, a change to test.h (the
harness every plant's run goes through), to `c/build/lib.shale`'s plant
machinery, or to a file a plant's tests reach that is not its own (a
fixture, an include).

A plant builds under TCC unless only a sanitizer sees its fault: a
plant's aimed test fails by its own `EXPECT` under either compiler, and
TCC compiles a unity build about ten times faster than GCC with the
sanitizers. The GCC compiles run two at a time, one per core, and in the
full tier they run in one pool before any test does (`c/build/pool.shale`):
each block first plans its compiles, its asan plants' among them, then the
pool runs every block's at once, the longest first by the last run's CPU,
and then each block runs its tests on the binaries the pool built, each
held to the argv its plan gave. So no block's lone compile (the file
builtins' -O2 build, its asan build) runs with the other core idle. Every
compile has 150 s (`COMPILE_TIMEOUT_MS`, lib.shale), and one past it fails
saying it timed out, naming the compile, never as a compile error. The
tier's checks of wall time hold
under `nice` and a busy box: a program that burns CPU is held to its
CPU time, and only programs that wait are held to their wall time.

**The test files that run sources share one binary.** c/tests/ran.c
includes every module of c/script and c/host, so a test file that includes
it is a compile of the whole interpreter, about 23 s of CPU at -O2 and 11 s
under ASan on this box. test_vm.c, file_system/test_builtins.c,
host_builtins/test_host_run.c and text/test_host_text.c are parts of one
binary instead, c/tests/ran_tests.c (`TEST_PART` and `TEST_PARTS_MAIN`,
test.h): each build compiles the interpreter once for all four, not once a
file, which took about 90 s of CPU out of the full tier. The binary prints
each part's count in a line of its own, as the file alone did, and
c/build/ran.shale holds each line to that part's `TEST(` lines
(`said_by`, lib.shale), holds every part to exactly one binary of
`TEST_BINARIES`, and in the full tier runs `TEST_ONLY` across parts on the
ASan binary. A part's plants stay in its own block and name the part as
`caught_by`; `plant_copy` builds the part's binary and holds the aim to the
part's own tests. A new test file that includes ran.c is a part too: end it
with `TEST_PART`, include it from ran_tests.c and add it to
`TEST_PARTS_MAIN`.

**Arena fault injection, on demand only** (Steve, 2026-11-18: "show some
restraint here"). `shale c/build/arena_faults.shale` proves that an
allocation refused anywhere ends in a clean stop: the arena budget's or the
machine budget's, exit 1, or a refusal naming the memory, exit 2, with no
sanitizer's report, no crash, no refusal swallowed into a finished run, and
nothing left behind by a stop under `--undo-on-stop`. It is in neither tier.
It builds `c/shale.c` under ASan with `-DSHALE_ARENA_FAULTS` to
`c/out/arena_faults/shale`; the define turns on arena.h's hook, which counts
every `arena_alloc` of the process and refuses the one SHALE_ARENA_FAULT
names, and no other build has it, so a normal build pays nothing. Then it
runs eight golden inputs (the VM, strings, maps, files, `run`, JSON and two
of the regular expressions): every allocation of each script's own run is
refused in turn, and the setup every script shares (about 6,400
allocations, mostly the preludes' parse) is split eight ways, so each of
its allocations is refused once among them. Run it after a change to how a
refusal travels (arena.h, err.h's `run_oom`, a new allocation site's error
path). It takes about 4 minutes on this box (about 6,900 runs of the
binary), and says one line a script. An unclean end is run again with
SHALE_ARENA_FAULT_TRACE=1 and named by the function that asked for the
refused allocation. No refusal may be swallowed: a finish is clean only when
the hook says no refusal flag was left set, which leaves one way to finish
after a refusal, a stop's message falling back to its format text (which
reads the refusal) inside an `attempt` (the driver's `FALLBACK_CAUGHT`).

When the full tier passes 150 seconds of wall time on an idle box, stop
and propose ways to cut it, ranked by what they'd save, before adding more
to it. (The line was 90 s until 2026-11-17, when the idle tier measured
135 s.)

## After the cut-over

Each step is measured with `bench/baseline.shale` against the last C
baseline (`bench/baselines/`), and taken only if it pays.

1. **GCC `-O2`, as one translation unit:** the default release build.
2. **A baseline CPU, chosen once:** `-march=x86-64-v2` or `-v3`, for the
   byte scanning that dominates greps. Measure both.
3. **Profile-guided optimization:** build once instrumented
   (`-fprofile-generate`), run the baseline harness's workloads, and
   rebuild with the profile (`-fprofile-use`). It typically buys 10 to 30%
   for an interpreter, with no code change.
4. **Hot spots by hand, last, and only where `perf` points:** the list in
   `after-cutover.md`.

TCC stays the development compiler for editing Shale's C. Coverage may move
to `gcc --coverage` then, if its counts mean what linecov's do.

## Installing: the cut-over

`shale c/install.shale` puts the C binary on PATH, and the C gate beside
it. It runs the fast tier, builds `c/out/release/shale` through the
command's block (`c/build/command.shale builds=release`) and
`c/out/release/shale-gate` through the gate's (`c/build/gate.shale
builds=release`), both under `nice -n 19`, and smoke tests them: a print, a
read, a `run`, a stop and its exit code, a print under the box's own prelude
and mounts, `--version` and `--help`, each held to its exact output, and
the gate over a launch and a refusal. Any difference stops it before
anything is written. Then it copies the binary to `dest` (`tools:shale/bin`)
as `shale.new`, runs it once and renames it over `shale`, and the gate the
same way, as `shale-gate`: the file `tools/shale-gate.sh`, the hook,
runs. It points the
`shale` link in `links` (`localbin:.`, which needs the mount line
`localbin = ~/.local/bin`) at the binary by making a new link and renaming
it over the old one. Every write is a rename, so a running `shale` never
sees a half-written file and PATH is never without one. Nothing else in
`links` changes, and the run checks that. A real install wants a clean
checkout. It prints the old and new link targets and what `shale
--version` on PATH says after.

`self_test=1` installs into planted folders under `c/out`: a first
install, a reinstall (the binary's inode changes, so it was renamed, not
written in place), and a binary that fails the smoke test, which leaves the
old link, the old binary and a neighboring link as they were. The build and
the smoke test are `c/release_checks.shale`'s, a library.

**A box with a root-owned install** (docs/SHALE-AGENTS.md, "A root-owned
install (the box's)") installs by `tools/install_on_this_box.sh` instead:
`c/build_and_check_release.shale` builds and checks as the owner, from a
clean checkout, writing nothing outside `c/out`, then
`sudo tools/install_root.sh` copies the binaries into `/usr/local/lib/shale`.

## First install on a new machine

The build's scripts are Shale, so the first `shale` is built by hand, from
a checkout's root, with TCC and GCC and nothing else:

    tcc -run c/gen_preludes.c
    mkdir -p c/out/release
    gcc -std=c11 -Wall -Wextra -Werror -Ic/foundation -O2 -Ic/out/gen -Ic c/shale.c -o c/out/release/shale
    PATH="$HOME/.local/bin:$PWD/c/out/release:$PATH" shale c/install.shale

The first line writes `c/out/gen/preludes.h` from `c/preludes/`
(`gcc -o gen c/gen_preludes.c && ./gen` does the same without TCC; the
fast tier needs TCC anyway). The compile is the command block's release
line (`command_argv` in `c/build/lib.shale`). The new `shale` then runs the
install above, which builds and checks everything again and puts its own
`shale` on PATH; it needs the mount lines its header names (`tools`, and
`localbin = ~/.local/bin`). `~/.local/bin` comes before the new `shale`'s
folder on PATH: it holds no `shale` yet, so the new one runs the install,
and once the install links its own there, the install's last check finds
that one on PATH, as it requires.

## Summary

| Build | Compiler | When |
|---|---|---|
| Fast tier | TCC | every edit, during the port and after |
| Safety net | GCC `-O0`, ASan and UBSan | before a merge |
| Warnings | GCC `-O2 -Werror`, run nowhere | before a merge |
| Judged binary | GCC `-O2` | the golden tests in the full tier |
| Release | GCC `-O2`, a chosen `-march`, then profile-guided | after the cut-over |
| Playground | Clang to wasm | later, a tiebreaker |
