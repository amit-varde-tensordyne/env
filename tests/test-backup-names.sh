#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-backup-names.sh
# Description: backup() and link_to() never overwrite an earlier backup made in
#              the same second.
# -----------------------------------------------------------------------------
# An overlay repo runs setup-env.sh (which replaces ~/.zshrc and backs it up to
# ~/.zshrc.bak-STAMP), then backs up ~/.zshrc again before appending its own
# line. Both ran in the same second, so the second cp overwrote the first and
# the original ~/.zshrc was lost. Runs in a throwaway folder.
#
# Usage: tests/test-backup-names.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # check() evals the single-quoted conditions, which read these variables
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/backup-names-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" SETUP_ENV_LOG="$T/setup-env.log"
mkdir -p "$HOME"

# shellcheck source=lib/common.bash
source "$REPO/lib/common.bash"
STAMP="20260101-000000"

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; fail=$((fail + 1)); fi
}

echo "backup(): same file twice in one second"
rc="$HOME/.zshrc"
echo original > "$rc"
backup "$rc" >/dev/null
echo replaced > "$rc"
backup "$rc" >/dev/null
echo replaced-again > "$rc"
backup "$rc" >/dev/null
check "first backup keeps the original"  '[ "$(cat "$rc.bak-$STAMP")" = original ]'
check "second backup gets -1"            '[ "$(cat "$rc.bak-$STAMP-1")" = replaced ]'
check "third backup gets -2"             '[ "$(cat "$rc.bak-$STAMP-2")" = replaced-again ]'

echo "backup(): a symlink is copied as a link, and a dangling one still counts as taken"
ln -s "$T/nowhere" "$HOME/link"
ln -s "$T/nowhere" "$HOME/link.bak-$STAMP"
backup "$HOME/link" >/dev/null
check "dangling .bak is not overwritten" '[ -L "$HOME/link.bak-$STAMP" ] && [ -L "$HOME/link.bak-$STAMP-1" ]'

echo "link_to(): moving a real folder aside next to an existing backup"
mkdir -p "$HOME/skills/demo" "$HOME/skills-backup/demo.bak-$STAMP" "$T/target"
echo keep > "$HOME/skills-backup/demo.bak-$STAMP/marker"
echo new > "$HOME/skills/demo/marker"
link_to "$T/target" "$HOME/skills/demo" "$HOME/skills-backup" >/dev/null
check "earlier backup untouched"         '[ "$(cat "$HOME/skills-backup/demo.bak-$STAMP/marker")" = keep ]'
check "new backup gets -1"               '[ "$(cat "$HOME/skills-backup/demo.bak-$STAMP-1/marker")" = new ]'
check "link points at the target"        '[ "$(readlink "$HOME/skills/demo")" = "$T/target" ]'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
