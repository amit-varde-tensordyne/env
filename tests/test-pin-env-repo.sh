#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-pin-env-repo.sh
# Description: bin/pin-env-repo.sh pins this repo into another one at a release
#              tag, and `verify` catches a pin that is not that tag's commit.
# -----------------------------------------------------------------------------
# An overlay repo keeps env as a submodule. Without a pin it tracks whatever is
# on the default branch, which `git submodule update --remote` will move under
# it; with one, the consumer's committed gitlink names one commit and `verify`
# is the audit that it really is a release.
#
# So every refusal is checked twice - that it says so, and that the consumer
# repo did not change - and `verify` is checked against three ways of being
# wrong, not only against a correct pin: a pin moved to an untagged commit, a
# gitlink forged to a commit the submodule does not even have, and a
# lightweight tag that could be moved with no trace.
#
# Origin is a local bare repo, so the clones, fetches and tag reads are real
# without touching the network. Runs in a throwaway HOME.
#
# Usage: tests/test-pin-env-repo.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # check() evals the single-quoted conditions, which read these variables
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PIN="$REPO/bin/pin-env-repo.sh"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/pin-env-repo-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

export HOME="$T/home"
export GIT_CONFIG_NOSYSTEM=1
export GIT_TERMINAL_PROMPT=0
export SETUP_ENV_LOG="$T/setup-env.log"
mkdir -p "$HOME"
git config --global user.name  "env tests"
git config --global user.email "tests@env.invalid"   # env-scan:ignore - .invalid is reserved and unroutable
git config --global init.defaultBranch main
git config --global advice.detachedHead false
# Submodules from a local path are refused by default (CVE-2022-39253); the
# origin here IS a local path, which is what keeps the test off the network.
git config --global protocol.file.allow always

# shellcheck source=lib/common.bash
source "$REPO/lib/common.bash"
SLUG="$(env_conf_get ENV_REPO "$REPO/env.conf")"
[ -n "$SLUG" ] || { echo "ENV_REPO is not set in env.conf" >&2; exit 1; }

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; fail=$((fail + 1)); fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
# kv_is OUT KEY VALUE: true when OUT has the status line "KEY:   VALUE".
# Matched as a whole line, so a padding change here is a test failure rather
# than a silently passing substring. awk, not grep: values carry "(" and ")".
kv_is() {
  printf '%s\n' "$1" | awk -v k="$2:" -v v="$3" '
    $1 == k { $1 = ""; sub(/^ +/, ""); if ($0 == v) found = 1 }
    END { exit !found }'
}
# has_fail OUT: true when verify printed a FAIL finding. The summary line
# always carries the word, so only the mark column counts.
has_fail() { printf '%s\n' "$1" | grep -qE '^  FAIL'; }

# ---- the remote: a repo with two annotated releases and one lightweight tag --
# Its path carries the owner/name from env.conf, so the url matches the slug
# pin-env-repo.sh reads from there - no second copy of the slug in this test.
BARE="$T/remote/$SLUG.git"
mkdir -p "$(dirname "$BARE")"
git init -q --bare "$BARE"
# The remote is this checkout, tracked and untracked-but-not-ignored, so the
# submodule a consumer gets really is this env repo - which is what lets the
# last check run pin-env-repo.sh out of the submodule itself, the way a
# colleague who only cloned the consumer repo would.
SRC="$T/src"
mkdir -p "$SRC"
( cd "$REPO" && git ls-files -co --exclude-standard -z | xargs -0 tar -cf - ) \
    | tar -xf - -C "$SRC" || { echo "could not copy the checkout into the fixture" >&2; exit 1; }
git init -q "$SRC"
(
  cd "$SRC" || exit 1
  git add -A && git commit -q -m "env at v0.1.0"
  git tag -a v0.1.0 -m "release v0.1.0"
  printf '\n' >> README.md; git commit -q -am "env at v0.2.0"
  git tag -a v0.2.0 -m "release v0.2.0"
  printf '\n' >> README.md; git commit -q -am "env at v0.3.0"
  git tag v0.3.0                              # lightweight on purpose
  printf '\n' >> README.md; git commit -q -am "after the last release"
  git remote add origin "$BARE"
  git push -q --tags origin main
) || { echo "could not build the fixture remote" >&2; exit 1; }
SHA_V1="$(git -C "$SRC" rev-parse v0.1.0^{commit})"
SHA_V2="$(git -C "$SRC" rev-parse v0.2.0^{commit})"
SHA_TIP="$(git -C "$SRC" rev-parse main)"

# consumer NAME -> a fresh repo with one commit, path echoed
consumer() {
  local c="$T/$1"
  git init -q "$c"
  ( cd "$c" && echo app > app.txt && git add app.txt && git commit -q -m app )
  printf '%s' "$c"
}
# gitlink REPO PATH -> the committed gitlink sha, or empty
gitlink() { git -C "$1" ls-tree HEAD -- "$2" 2>/dev/null | awk '$1 == "160000" { print $3 }'; }
staged_gitlink() { git -C "$1" ls-files -s -- "$2" 2>/dev/null | awk '$1 == "160000" { print $2 }'; }

echo "the header prints as help"
out="$("$PIN" --help 2>&1)"
check "-h is not empty and names the commands" \
      'contains "$out" "OPTIONS:" && contains "$out" "verify" && contains "$out" "--allow-untagged"'

echo "add"
C="$(consumer app1)"
out="$("$PIN" -C "$C" add --release v0.1.0 --url "$BARE" 2>&1)"; rc=$?
check "add succeeds"                   '[ "$rc" -eq 0 ]'
check ".gitmodules records the path"   '[ "$(git -C "$C" config -f "$C/.gitmodules" --get submodule.env.url)" = "$BARE" ]'
check "the gitlink is staged, not committed" \
      '[ "$(staged_gitlink "$C" env)" = "$SHA_V1" ] && [ -z "$(gitlink "$C" env)" ]'
check "the submodule is detached at the tag" \
      '[ "$(git -C "$C/env" rev-parse HEAD)" = "$SHA_V1" ]'
check "it prints the commit to make, rather than making it" \
      'contains "$out" "git -C" && contains "$out" "commit -m"'
git -C "$C" commit -q -m "Pin env at v0.1.0"
check "after committing, the pin is in the tree" '[ "$(gitlink "$C" env)" = "$SHA_V1" ]'

echo "add refuses a second pin and a bad tag"
before="$(git -C "$C" rev-parse HEAD)"
out="$("$PIN" -C "$C" add --release v0.2.0 --url "$BARE" 2>&1)"; rc=$?
check "a second add is refused"        '[ "$rc" -ne 0 ] && contains "$out" "already pinned"'
check "and the repo did not change"    '[ "$(git -C "$C" rev-parse HEAD)" = "$before" ]'
C2="$(consumer app2)"
out="$("$PIN" -C "$C2" add --release v9.9.9 --url "$BARE" 2>&1)"; rc=$?
check "an unknown tag is refused"      '[ "$rc" -ne 0 ] && contains "$out" "no tag v9.9.9"'
check "and nothing was added"          '[ ! -e "$C2/env" ] && [ ! -e "$C2/.gitmodules" ]'
out="$("$PIN" -C "$C2" add --url "$BARE" 2>&1)"; rc=$?
check "add with no version is bad usage (exit 2)" '[ "$rc" -eq 2 ]'

echo "status and list"
out="$("$PIN" -C "$C" status 2>&1)"
check "status names the pinned tag"    'kv_is "$out" pinned-tag v0.1.0'
check "status says it is committed"    'contains "$out" "(committed)"'
check "status does not touch the remote without --fetch" 'contains "$out" "not checked (pass --fetch)"'
out="$("$PIN" -C "$C" status --fetch 2>&1)"
check "with --fetch it reports the latest release" 'kv_is "$out" latest v0.3.0'
check "and how far behind the pin is"  'kv_is "$out" behind "2 release(s)"'
out="$("$PIN" -C "$C" list 2>&1)"
check "list marks the pinned release"  'contains "$out" "* v0.1.0 (pinned here)"'
check "list orders by version"         '[ "$(printf "%s\n" "$out" | grep -oE "v[0-9]+\.[0-9]+\.[0-9]+" | tr "\n" " ")" = "v0.1.0 v0.2.0 v0.3.0 " ]'

echo "verify: a correct pin"
out="$("$PIN" -C "$C" verify 2>&1)"; rc=$?
check "exit 0"                         '[ "$rc" -eq 0 ]'
check "it names the release"           'contains "$out" "pinned at release v0.1.0"'
check "and that the tag is annotated"  'contains "$out" "annotated tag"'
check "no FAIL findings"               '! has_fail "$out"'

echo "verify: the submodule checked out somewhere else"
git -C "$C/env" checkout -q --detach "$SHA_V2"
out="$("$PIN" -C "$C" verify 2>&1)"; rc=$?
check "exit 1"                         '[ "$rc" -ne 0 ]'
check "it names the drift and the fix" 'contains "$out" "but the pin records" && contains "$out" "submodule update"'
git -C "$C" submodule update -q -- env

echo "verify: a pin moved to an untagged commit"
C3="$(consumer app3)"
"$PIN" -C "$C3" add --release v0.1.0 --url "$BARE" >/dev/null 2>&1
git -C "$C3" commit -q -m "Pin env at v0.1.0"
git -C "$C3/env" checkout -q --detach "$SHA_TIP"
git -C "$C3" add -- env && git -C "$C3" commit -q -m "move off a release"
out="$("$PIN" -C "$C3" verify 2>&1)"; rc=$?
check "exit 1"                         '[ "$rc" -ne 0 ]'
check "it says the pin is not a release" 'contains "$out" "not the commit of any release tag"'
out="$("$PIN" -C "$C3" verify --allow-untagged 2>&1)"; rc=$?
check "--allow-untagged downgrades it to a warning" \
      '[ "$rc" -eq 0 ] && contains "$out" "warn" && ! has_fail "$out"'

echo "verify: a gitlink forged to a commit the submodule does not have"
C4="$(consumer app4)"
"$PIN" -C "$C4" add --release v0.2.0 --url "$BARE" >/dev/null 2>&1
git -C "$C4" commit -q -m "Pin env at v0.2.0"
FORGED="0123456789012345678901234567890123456789"
git -C "$C4" update-index --add --cacheinfo "160000,$FORGED,env"
git -C "$C4" commit -q -m "forge the gitlink"
check "the forged sha really is what the tree records" '[ "$(gitlink "$C4" env)" = "$FORGED" ]'
out="$("$PIN" -C "$C4" verify 2>&1)"; rc=$?
check "exit 1"                         '[ "$rc" -ne 0 ]'
check "verify trusts the tree, not the checkout" \
      'contains "$out" "not the commit of any release tag"'

echo "verify: a lightweight tag is not a release"
C5="$(consumer app5)"
"$PIN" -C "$C5" add --release v0.3.0 --url "$BARE" >/dev/null 2>&1
git -C "$C5" commit -q -m "Pin env at v0.3.0"
out="$("$PIN" -C "$C5" verify 2>&1)"; rc=$?
check "exit 1"                         '[ "$rc" -ne 0 ]'
check "it says the tag is lightweight" 'contains "$out" "lightweight tag"'

echo "verify: an uninitialized submodule, the state a fresh clone is in"
CLONE="$T/clone"
git clone -q "$C" "$CLONE"
check "the clone has no submodule content" '[ -z "$(ls -A "$CLONE/env" 2>/dev/null)" ]'
out="$(cd "$CLONE" && "$PIN" verify 2>&1)"; rc=$?
check "exit 0: the pin is checked against the remote" '[ "$rc" -eq 0 ]'
check "and it says so"                 'contains "$out" "verified against the remote"'
check "it still names the release"     'contains "$out" "pinned at release v0.1.0"'

echo "verify: a staged-but-uncommitted pin is only a warning"
C6="$(consumer app6)"
"$PIN" -C "$C6" add --release v0.1.0 --url "$BARE" >/dev/null 2>&1
out="$("$PIN" -C "$C6" verify 2>&1)"; rc=$?
check "exit 0"                         '[ "$rc" -eq 0 ]'
check "it warns that only a commit pins it" 'contains "$out" "staged but not committed"'

echo "move"
out="$("$PIN" -C "$C" move --release v0.2.0 2>&1)"; rc=$?
check "move succeeds"                  '[ "$rc" -eq 0 ]'
check "the gitlink is staged at the new release" '[ "$(staged_gitlink "$C" env)" = "$SHA_V2" ]'
check "the submodule followed it"      '[ "$(git -C "$C/env" rev-parse HEAD)" = "$SHA_V2" ]'
git -C "$C" commit -q -m "Move env pin to v0.2.0"
out="$("$PIN" -C "$C" move --release v0.2.0 2>&1)"
check "moving to where it already is says so" 'contains "$out" "already pinned at v0.2.0"'
out="$("$PIN" -C "$C" move --latest 2>&1)"; rc=$?
check "--latest moves to the newest release" \
      '[ "$rc" -eq 0 ] && [ "$(git -C "$C/env" rev-parse HEAD)" = "$(git -C "$SRC" rev-parse v0.3.0^{commit})" ]'
git -C "$C" checkout -q -- . 2>/dev/null; git -C "$C" submodule update -q -- env

echo "move refuses to strand work"
before="$(gitlink "$C" env)"
printf 'local edit\n' >> "$C/env/README.md"
out="$("$PIN" -C "$C" move --release v0.1.0 2>&1)"; rc=$?
check "a dirty submodule is refused"   '[ "$rc" -ne 0 ] && contains "$out" "local changes"'
check "and the pin did not move"       '[ "$(gitlink "$C" env)" = "$before" ]'
check "and the edit is still there"    'grep -q "^local edit$" "$C/env/README.md"'
git -C "$C/env" checkout -q -- README.md

git -C "$C/env" checkout -q -B local-work
printf 'work only here\n' >> "$C/env/README.md"
git -C "$C/env" commit -q -am "work only here"
out="$("$PIN" -C "$C" move --release v0.1.0 2>&1)"; rc=$?
check "a commit on no remote is refused" '[ "$rc" -ne 0 ] && contains "$out" "on no remote"'
check "and the pin did not move"       '[ "$(gitlink "$C" env)" = "$before" ]'
git -C "$C/env" checkout -q --detach "$before"

echo "dry run changes nothing"
C7="$(consumer app7)"
out="$("$PIN" -C "$C7" add --release v0.1.0 --url "$BARE" --dry-run 2>&1)"; rc=$?
check "exit 0"                         '[ "$rc" -eq 0 ]'
check "it prints the git commands"     'contains "$out" "[dry-run] git" && contains "$out" "submodule add"'
check "and nothing was created"        '[ ! -e "$C7/env" ] && [ ! -e "$C7/.gitmodules" ] && [ -z "$(git -C "$C7" status --porcelain)" ]'

echo "it refuses to run as the env submodule, and names where to run instead"
out="$("$PIN" -C "$C/env" status 2>&1)"; rc=$?
check "exit 1"                         '[ "$rc" -ne 0 ]'
check "it points at the superproject"  'contains "$out" "Run it from there instead" && contains "$out" "$C"'

echo "it works with no env on PATH and no BU, straight out of the submodule"
out="$(cd "$C" && env -u BU -u ENV_REPO PATH="/usr/bin:/bin:/usr/sbin:/sbin" bash "$C/env/bin/pin-env-repo.sh" verify 2>&1)"; rc=$?
check "exit 0"                         '[ "$rc" -eq 0 ]'
check "and it verified the real pin"   'contains "$out" "pinned at release"'

echo "the script never forces anything"
check "no --force, reset --hard, checkout -f or clean" \
      '! grep -nE -- "--force|reset --hard|checkout -f|git clean|branch -D" "$PIN"'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
