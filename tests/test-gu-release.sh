#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-gu-release.sh
# Description: the advisory WARN lines of `gu release`, against throwaway repos
#              and a local bare origin. No network, no gh.
# -----------------------------------------------------------------------------
# `gu release` never stops on these; the /gu-release skill reads them. So each
# warning is checked both ways: that it fires on the repo that earns it, and
# that it stays silent on one that does not. A warning that fires everywhere
# is as useless as one that never fires.
#
# Usage: tests/test-gu-release.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BU="$REPO"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

U="$REPO/claude/skills/gu-common/bin/gu"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/gu-release-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
[ -n "$T" ] && [ -d "$T" ] || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
WORK="$T/work"
mkdir -p "$WORK"

pass=0
fail=0
check() { # name, 0 to pass, [detail]
  if [ "$2" -eq 0 ]; then
    echo "  ok   $1"
    pass=$((pass + 1))
  else
    echo "  FAIL $1 ${3:-}"
    fail=$((fail + 1))
  fi
}
has() { case "$1" in *"$2"*) echo 0 ;; *) echo 1 ;; esac; }
lacks() { case "$1" in *"$2"*) echo 1 ;; *) echo 0 ;; esac; }

# gh always fails: the notes fall back to commit subjects, and nothing is fetched.
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/gh"
chmod +x "$T/bin/gh"

gu() { # gu "$@"; stdout and stderr in OUT
  OUT=$(PATH="$T/bin:$PATH" WORK="$WORK" bash "$U" "$@" 2>&1)
}

# mkrepo NAME BRANCH [FILE=CONTENT ...]: a repo under $WORK whose origin is a
# bare repo with BRANCH as its default, one commit holding the given files, and
# origin/HEAD pointing at BRANCH, as a fresh clone would have it.
mkrepo() {
  local name="$1" br="$2" d="$WORK/$1" o="$T/$1.git" kvp f
  shift 2
  git init -q --bare -b "$br" "$o"
  git init -q -b "$br" "$d"
  for kvp in "$@"; do
    f="${kvp%%=*}"
    mkdir -p "$d/$(dirname "$f")"
    printf '%s\n' "${kvp#*=}" > "$d/$f"
  done
  printf '# %s\n' "$name" > "$d/README.md"
  git -C "$d" add -A
  git -C "$d" commit -q -m "feat: first"
  git -C "$d" remote add origin "$o"
  git -C "$d" push -q -u origin "$br"
  git -C "$d" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$br"
}

CI=".github/workflows/ci.yml=on: push"

echo "1. a repo on main with CI is quiet"
mkrepo good main "$CI"
gu release good
check "it suggests a version"           "$(has "$OUT" "suggested: v0.1.0")" "$OUT"
check "  no default-branch warning"     "$(lacks "$OUT" "WARN default-branch")" "$OUT"
check "  no no-ci warning"              "$(lacks "$OUT" "WARN no-ci")" "$OUT"

echo "2. a default branch of feature/* warns"
mkrepo feat feature/init-work "$CI"
gu release feat
check "it warns default-branch"         "$(has "$OUT" "WARN default-branch")" "$OUT"
check "  it names the target"           "$(has "$OUT" "the target is feature/init-work")" "$OUT"
check "  it names origin's default"     "$(has "$OUT" "origin's default branch is feature/init-work")" "$OUT"
check "  it still drafts the notes"     "$(has "$OUT" "--- notes draft")" "$OUT"

echo "3. --target main does not hide a feature/* origin/HEAD"
git -C "$WORK/feat" push -q origin feature/init-work:main
git -C "$WORK/feat" fetch -q origin
gu release feat --target main
check "it warns default-branch"         "$(has "$OUT" "WARN default-branch")" "$OUT"
check "  not about the target"          "$(lacks "$OUT" "the target is")" "$OUT"
check "  about origin's default"        "$(has "$OUT" "origin's default branch is feature/init-work")" "$OUT"

echo "4. a target other than main/master warns, origin/HEAD aside"
mkrepo dev develop "$CI"
gu release dev
check "it warns default-branch"         "$(has "$OUT" "the target is develop, not main or master")" "$OUT"
check "  develop is not a working branch" "$(lacks "$OUT" "a working branch")" "$OUT"

echo "5. master is as good as main"
mkrepo old master "$CI"
gu release old
check "no default-branch warning"       "$(lacks "$OUT" "WARN default-branch")" "$OUT"

echo "6. no workflow warns no-ci"
mkrepo noci main "docs/x.md=x"
gu release noci
check "it warns no-ci"                  "$(has "$OUT" "WARN no-ci: origin/main has no .github/workflows")" "$OUT"
check "  no default-branch warning"     "$(lacks "$OUT" "WARN default-branch")" "$OUT"

echo "7. a .yaml workflow counts; a non-yaml file there does not"
mkrepo yaml main ".github/workflows/ci.yaml=on: push"
gu release yaml
check "a .yaml workflow is quiet"       "$(lacks "$OUT" "WARN no-ci")" "$OUT"
mkrepo readme main ".github/workflows/README.md=none yet"
gu release readme
check "a README alone warns"            "$(has "$OUT" "WARN no-ci")" "$OUT"

echo "8. a workflow only in the working tree does not count"
mkrepo local main "docs/x.md=x"
mkdir -p "$WORK/local/.github/workflows"
printf 'on: push\n' > "$WORK/local/.github/workflows/ci.yml"
gu release local
check "it reads origin/main, not the tree" "$(has "$OUT" "WARN no-ci")" "$OUT"

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
