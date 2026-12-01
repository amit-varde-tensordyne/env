#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-doctor-repo-kind.sh
# Description: env-doctor tells a clone, a submodule, a plain copy and a copy
#              inside another repo apart.
# -----------------------------------------------------------------------------
# A submodule's .git is a file, not a folder, so a [ -d .git ] check called an
# overlay repo's env/ submodule "not a git clone". A folder inside some other
# repo is not a clone of env either, even though git commands work in it.
# Runs in a throwaway HOME against local copies of this checkout.
#
# Usage: tests/test-doctor-repo-kind.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # check() evals the single-quoted conditions, which read these variables
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/doctor-repo-kind-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" SETUP_ENV_LOG="$T/setup-env.log" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME"

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; fail=$((fail + 1)); fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
# The first lines of the "Repo and shell" section for the env copy at $1
repo_lines() { BU="$1" bash "$1/bin/env-doctor" </dev/null 2>/dev/null | sed -n '/Repo and shell/,/^$/p'; }

# The working tree as it is now (with uncommitted changes), committed into a
# fresh repo so every copy below runs the code under test.
SRC="$T/src"
mkdir -p "$SRC"
( cd "$REPO" && git ls-files -co --exclude-standard -z | xargs -0 tar -cf - ) | tar -xf - -C "$SRC"
git -C "$SRC" init -q && git -C "$SRC" add -A && git -C "$SRC" commit -qm src

echo "a clone"
git clone -q "$SRC" "$T/clone"
out="$(repo_lines "$T/clone")"
check "reports a git clone"            'contains "$out" "git clone on branch"'
check "no 'not a git clone' warning"   '! contains "$out" "not a git clone"'

echo "a submodule (.git is a file)"
git init -q "$T/parent"
git -C "$T/parent" -c protocol.file.allow=always submodule add -q "$SRC" env >/dev/null 2>&1
check "fixture: env/.git is a file"    '[ -f "$T/parent/env/.git" ]'
out="$(repo_lines "$T/parent/env")"
check "reports a submodule"            'contains "$out" "git submodule of"'
check "says how to update it"          'contains "$out" "submodule update --remote env"'
check "no 'not a git clone' warning"   '! contains "$out" "not a git clone"'

echo "a plain copy (no .git)"
cp -R "$SRC" "$T/copy" && rm -rf "$T/copy/.git"
out="$(repo_lines "$T/copy")"
check "warns: not a git clone"         'contains "$out" "not a git clone"'

echo "a plain copy inside another repo"
cp -R "$T/copy" "$T/parent/stray"
out="$(repo_lines "$T/parent/stray")"
check "warns: not a git clone"         'contains "$out" "not a git clone"'
check "not mistaken for a submodule"   '! contains "$out" "git submodule of"'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
