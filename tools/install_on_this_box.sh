#!/bin/sh
# tools/install_on_this_box.sh: install Shale on this box, root's, at
# /usr/local/lib/shale, in one command. The box's owner runs it, as himself,
# from a clean checkout; no agent does (the gate refuses `sudo`).
#
#   ~/showell_repos/shale/tools/install_on_this_box.sh
#
# Its steps, a line each, the first failure stopping it:
#   checkout, tests, build, smoke   c/build_and_check_release.shale, as you:
#                                   the fast tier, c/out/release/shale and
#                                   c/out/release/shale-gate built, the smoke
#                                   test; a dirty checkout is refused
#   install                         sudo tools/install_root.sh (sudo asks for
#                                   your password): the copy, root's, and its
#                                   own checks of what it copied
#   verify                          the head unchanged since the build, each
#                                   installed file the bytes it was copied
#                                   from, and PATH's `shale` the installed one,
#                                   saying `shale ReleaseSafe`
# Then install_root.sh's own record: the installed commit, each file's
# sha256 and the /usr/local/bin/shale link.
#
# Only the copy runs as root, so the checkout gets no root-owned file, and
# nothing is copied unless every check before it passed. The first time, the
# hook and the mounts change by hand: docs/SHALE-AGENTS.md, "A root-owned
# install (the box's)".
set -eu
cd "$(dirname "$0")/.."
LIB=/usr/local/lib/shale

fail() { echo "install_on_this_box: $*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || fail "run it as yourself, not with sudo: it builds as you and asks sudo for the copy alone"
[ -z "$(git status --porcelain)" ] || fail "the checkout has changes: an install ships a commit, so commit first"
head="$(git rev-parse --short HEAD)"

shale c/build_and_check_release.shale || fail "the build or a check failed (above), so nothing was installed"

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
echo "install: sudo tools/install_root.sh copies c/out/release into $LIB"
if ! sudo tools/install_root.sh >"$log" 2>&1; then
    cat "$log"
    fail "tools/install_root.sh failed (above)"
fi

# same FROM TO: TO holds FROM's bytes.
same() {
    [ "$(sha256sum <"$1")" = "$(sha256sum <"$2")" ] || fail "verify: $2 is not the bytes of $1"
}
[ "$(git rev-parse --short HEAD)" = "$head" ] && [ -z "$(git status --porcelain)" ] \
    || fail "verify: the checkout changed during the install; it was $head"
same c/out/release/shale "$LIB/bin/shale"
same c/out/release/shale-gate "$LIB/bin/shale-gate"
same tools/shale-gate-root.sh "$LIB/shale-gate.sh"
on_path="$(command -v shale)" || fail "verify: no shale on PATH"
[ "$(readlink -f "$on_path")" = "$LIB/bin/shale" ] || fail "verify: PATH's shale is $on_path, which is not $LIB/bin/shale"
v="$(shale --version)"
[ "$v" = "shale ReleaseSafe" ] || fail "verify: PATH's shale --version said: $v"
echo "verify: $head's files are in $LIB, and PATH's shale ($on_path) says $v"
cat "$log"
