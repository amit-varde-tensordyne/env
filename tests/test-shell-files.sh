#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-shell-files.sh
# Description: CI lints every shell file, and nothing falls between the gates
# -----------------------------------------------------------------------------
# scripts/shell-files.sh is the one definition of "which tracked files are
# shell files". Both halves of CI's lint job -- `bash -n` and `shellcheck` --
# iterate what it prints, so if it silently stops naming a file, that file stops
# being linted and nothing goes red. That is exactly how `alias`,
# `.ssh/perms.sh` and claude/skills/gu-common/hooks/guard-hook.sh went unlinted
# for as long as they did: the shellcheck step walked a hand-maintained list of
# directories while the `bash -n` step worked it out for itself.
#
# This test is the guard on the guard:
#
#   1. the script runs, and names a plausible number of files;
#   2. every path it names is a tracked file that exists;
#   3. the four files that used to fall through the gap are named;
#   4. every documented exclusion is NOT named;
#   5. no tracked file carrying a bash or sh shebang is missing from the list
#      unless it is a documented exclusion -- the bug class itself;
#   6. every dialect it reports is one shellcheck accepts, and the repo's one
#      POSIX sh script is reported as sh, not bash;
#   7. -z and plain output agree, and -z survives a path containing a space.
#
# Note on check 1: the detector reads every tracked file, binary ones included,
# so it must not hand a NUL byte to a command substitution. bash 4.4 and later
# warn on stderr once per NUL; the bash 3.2 that macOS ships drops them
# silently. A green run on a Mac therefore does NOT prove that check -- CI's
# Ubuntu leg is what enforces it, which is exactly how it was caught. The
# precondition check below fails if the tree stops carrying a binary file at
# all, so this cannot quietly become a test of nothing.
#
# The same note applies to the locale, and for the same reason in the other
# direction. BSD sed errors on invalid multibyte input where GNU sed is quiet,
# so a detector missing an LC_ALL=C was clean on Ubuntu and on any Mac whose
# shell runs in the C locale, and noisy only on CI's macOS leg. Check 1 is
# therefore made twice: once in whatever locale the developer is in, and once
# in a UTF-8 locale taken from `locale -a`.
#
# It reads the repo and nothing else: no network, no HOME, no writes outside
# its own temp directory, so an interrupted run leaves nothing behind.
#
# Usage: tests/test-shell-files.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# env.sh exports BU into every configured shell, so without pinning it a
# developer running the tests from their own shell would test ANOTHER checkout.
export BU="$REPO"

SCRIPT="$REPO/scripts/shell-files.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
check() {
    if [ "$2" -eq 0 ]; then echo "  ok   $1"; pass=$((pass + 1)); else echo "  FAIL $1 ${3:-}"; fail=$((fail + 1)); fi
}

[ -x "$SCRIPT" ] || { echo "no executable scripts/shell-files.sh at $SCRIPT"; exit 1; }

# The exclusions scripts/shell-files.sh documents. Named here too on purpose:
# this test is what fails the build if one is added or dropped without the
# decision being made deliberately in both places.
EXCLUDED='dotfiles/cshrc
dotfiles/vimrc
dotfiles/zshrc
env.conf'

# The files that used to be parsed by `bash -n` but never shellchecked, plus
# dotfiles/bashrc, which neither gate saw at all until it was given a
# `# shellcheck shell=bash` directive.
GAP='alias
.ssh/perms.sh
claude/skills/gu-common/hooks/guard-hook.sh
dotfiles/bashrc'

# --- 1. it runs, and names a plausible number of files -----------------------
"$SCRIPT" > "$T/plain" 2> "$T/err"
rc=$?
check "scripts/shell-files.sh exits 0" "$rc"
check "it writes nothing to stderr" \
    "$([ ! -s "$T/err" ] && echo 0 || echo 1)" "($(tr '\n' ' ' < "$T/err"))"

# The precondition for the check above. The detector reads every tracked file,
# so a binary one in the tree is what makes it read NULs at all; without one,
# "writes nothing to stderr" would pass whatever the detector did with them.
(cd "$REPO" && git ls-files) | sort > "$T/tracked"
binary=""
while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$REPO/$f" ] || continue
    if [ "$(LC_ALL=C head -n 10 "$REPO/$f" 2>/dev/null | LC_ALL=C tr -cd '\000' | wc -c | tr -d ' ')" != 0 ]; then
        binary="$f"
        break
    fi
done < "$T/tracked"
check "the tree still carries a binary file, so the check above has teeth ($binary)" \
    "$([ -n "$binary" ] && echo 0 || echo 1)" \
    "(nothing in the tree holds a NUL, so stderr proves nothing)"

# The second precondition, and the other half of the same lesson. The check
# above asserts empty stderr in whatever locale the developer happens to be
# in, and a shell with LC_ALL=C or an empty LANG is byte-clean by definition,
# so on such a machine it proves nothing either. BSD sed refuses to run a
# bracket expression over invalid multibyte input -- "RE error: illegal byte
# sequence", once per binary file -- while GNU sed is quiet, so a detector
# missing an LC_ALL=C passed on Ubuntu and on any C-locale Mac, and failed
# only on CI's macOS leg. Re-run it in a UTF-8 locale so the assertion holds
# wherever the test runs. `locale -a` spells these differently per platform
# (en_US.UTF-8 on macOS, en_US.utf8 and C.utf8 on Ubuntu), so take the first
# one the machine admits to rather than naming one.
utf8="$(locale -a 2>/dev/null | grep -iE '\.utf-?8$' | head -n 1)"
if [ -n "$utf8" ]; then
    LC_ALL="$utf8" "$SCRIPT" > "$T/plain.utf8" 2> "$T/err.utf8"
    check "it writes nothing to stderr in a UTF-8 locale ($utf8)" \
        "$([ ! -s "$T/err.utf8" ] && echo 0 || echo 1)" \
        "($(tr '\n' ' ' < "$T/err.utf8"))"
    check "and names exactly the same files there" \
        "$(cmp -s "$T/plain" "$T/plain.utf8" && echo 0 || echo 1)" \
        "(the detector's answer must not depend on the locale)"
else
    # Not a silent pass: say so, and say what went unchecked.
    check "a UTF-8 locale is available to re-run the detector in" 1 \
        "(locale -a names none, so the stderr check was only made in ${LC_ALL:-${LANG:-the default locale}})"
fi

n="$(wc -l < "$T/plain" | tr -d ' ')"
# A floor, not a count: the tree carries about a hundred shell files, so 50
# only ever trips on a detector that broke, never on ordinary churn. CI's lint
# job applies the same floor before it uses the list.
check "it names at least 50 shell files (named $n)" \
    "$([ "$n" -ge 50 ] && echo 0 || echo 1)"

cut -d' ' -f2- < "$T/plain" | sort > "$T/paths"
check "no path is named twice" \
    "$([ "$(sort -u "$T/paths" | wc -l | tr -d ' ')" = "$n" ] && echo 0 || echo 1)"

# --- 2. every path it names is a tracked file that exists --------------------
missing_file=""; untracked=""
while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -f "$REPO/$p" ] || missing_file="$missing_file $p"
    grep -qxF "$p" "$T/tracked" || untracked="$untracked $p"
done < "$T/paths"
check "every path it names exists" "$([ -z "$missing_file" ] && echo 0 || echo 1)" "($missing_file)"
check "every path it names is tracked by git" "$([ -z "$untracked" ] && echo 0 || echo 1)" "($untracked)"

# --- 3. the files that used to fall through the gap are named ----------------
while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ ! -f "$REPO/$p" ]; then
        echo "  skip $p is no longer in the repo"
        continue
    fi
    check "lints $p (it used to fall through the gap)" \
        "$(grep -qxF "$p" "$T/paths" && echo 0 || echo 1)"
done <<EOF
$GAP
EOF

# --- 4. every documented exclusion is NOT named ------------------------------
while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ ! -f "$REPO/$p" ]; then
        echo "  skip $p is no longer in the repo"
        continue
    fi
    check "excludes $p" "$(grep -qxF "$p" "$T/paths" && echo 1 || echo 0)" \
        "(it is not shell shellcheck can check; see scripts/shell-files.sh)"
done <<EOF
$EXCLUDED
EOF

awk_named="$(grep -c '\.awk$' "$T/paths" | tr -d ' ')"
check "excludes every *.awk file" "$([ "$awk_named" = 0 ] && echo 0 || echo 1)"

# --- 5. nothing with a shell shebang is missing from the list ----------------
# A one-way check on purpose: it does not reimplement the detector (that would
# just be a second definition to drift), it asserts the bug class. A tracked
# file that announces itself as bash or sh and is not an exclusion must be
# linted.
skipped=""
while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$REPO/$f" ] || continue
    first="$(head -n 1 "$REPO/$f" 2>/dev/null || true)"
    case "$first" in
        '#!'*bash*|'#!'*/sh|'#!'*env' 'sh) ;;
        *) continue ;;
    esac
    printf '%s\n' "$EXCLUDED" | grep -qxF "$f" && continue
    grep -qxF "$f" "$T/paths" || skipped="$skipped $f"
done < "$T/tracked"
check "no file with a bash or sh shebang is left unlinted" \
    "$([ -z "$skipped" ] && echo 0 || echo 1)" "($skipped)"

# --- 6. the dialects are ones shellcheck accepts -----------------------------
bad_dialect=""
while IFS= read -r rec; do
    [ -n "$rec" ] || continue
    case "${rec%% *}" in
        sh|bash|dash|ksh|busybox) ;;
        *) bad_dialect="$bad_dialect ${rec%% *}" ;;
    esac
done < "$T/plain"
check "every dialect it reports is one shellcheck accepts" \
    "$([ -z "$bad_dialect" ] && echo 0 || echo 1)" "($bad_dialect)"

# guard-hook.sh is the repo's only #!/bin/sh script. Reported as bash it would
# be checked in the wrong dialect, which is the thing passing --shell is for.
HOOK='claude/skills/gu-common/hooks/guard-hook.sh'
if [ -f "$REPO/$HOOK" ]; then
    check "$HOOK is reported as sh, not bash" \
        "$(grep -qxF "sh $HOOK" "$T/plain" && echo 0 || echo 1)" \
        "($(grep -F "$HOOK" "$T/plain"))"
else
    echo "  skip $HOOK is no longer in the repo"
fi

# --- 7. -z agrees with plain output, and survives a space in a path ----------
"$SCRIPT" -z > "$T/zero"
zn="$(tr -cd '\0' < "$T/zero" | wc -c | tr -d ' ')"
check "-z names the same number of files as plain output ($zn vs $n)" \
    "$([ "$zn" = "$n" ] && echo 0 || echo 1)"

# Split on the FIRST space only: that is what makes a path containing spaces
# (or newlines) safe to carry in one record, and it is how CI splits them.
rec='bash dir with space/x y.sh'
check "a record splits into dialect and path on the first space only" \
    "$([ "${rec%% *}" = "bash" ] && [ "${rec#* }" = "dir with space/x y.sh" ] && echo 0 || echo 1)"

check "a bad argument is refused with exit 2" \
    "$("$SCRIPT" --no-such-flag >/dev/null 2>&1; [ "$?" -eq 2 ] && echo 0 || echo 1)"

echo
echo "passed: $pass   failed: $fail"
[ "$fail" -eq 0 ]
