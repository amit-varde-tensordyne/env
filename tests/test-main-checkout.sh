#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-main-checkout.sh
# Description: one answer to "is this the main checkout?"
# -----------------------------------------------------------------------------
# A link into any linked worktree is temporary, including one whose path does
# not contain .claude/worktrees. env-doctor, main_checkout and wt_main share
# lib/main-checkout.bash.
#
# Usage: tests/test-main-checkout.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/main-checkout.bash
source "$REPO/lib/main-checkout.bash"

pass=0
fail=0
check() {
    if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
    else echo "  FAIL $1"; [ -n "${3:-}" ] && echo "       $3"; fail=$((fail + 1)); fi
}

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/main-checkout-test.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
git -C "$T" init -q main
git -C "$T/main" config user.email "$(printf '%s@%s' test invalid.example)"
git -C "$T/main" config user.name test
echo a > "$T/main/a"
git -C "$T/main" add a
git -C "$T/main" commit -q -m a
git -C "$T/main" worktree add -q "$T/cursor-style" -b side

check "the side worktree is linked" 'path_is_linked_worktree "$T/cursor-style"'
echo x > "$T/cursor-style/x"
check "a file inside it is linked too" 'path_is_linked_worktree "$T/cursor-style/x"'
check "the main checkout is not linked" '! path_is_linked_worktree "$T/main"'
check "a file in the main checkout is not linked" '! path_is_linked_worktree "$T/main/a"'
check "main_checkout_path of the side is the main" \
    '[ "$(cd "$(main_checkout_path "$T/cursor-style")" && pwd -P)" = "$(cd "$T/main" && pwd -P)" ]'

# git forgets a worktree as soon as it is removed. A link into this repo's
# spelling still has to count, which is what env-doctor sees after cleanup.
mkdir -p "$T/main/.claude/worktrees"
git -C "$T/main" worktree add -q "$T/main/.claude/worktrees/gone" -b gone
git -C "$T/main" worktree remove --force "$T/main/.claude/worktrees/gone"
check "a removed .claude/worktrees path is still linked" \
    'path_is_linked_worktree "$T/main/.claude/worktrees/gone/claude/skills/gu-common"'

# common.bash keeps the caller's spelling when DIR is already the main checkout.
# shellcheck source=../lib/common.bash
source "$REPO/lib/common.bash"
spelled="$(main_checkout "$T/main")"
check "main_checkout keeps the caller's spelling" '[ "$spelled" = "$T/main" ]' "$spelled"

check "env-doctor asks the module" "grep -q path_is_linked_worktree '$REPO/bin/env-doctor'"
check "env-doctor does not match a path fragment" "! grep -q '.claude/worktrees/\\*' '$REPO/bin/env-doctor'"
check "wt_main uses the module" "grep -q main_checkout_path '$REPO/claude/skills/gu-common/lib.sh'"

if [ "$fail" -eq 0 ]; then echo "$pass checks passed"; exit 0; fi
echo "$fail failed, $pass passed"
exit 1
