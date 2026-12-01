#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-backup-names.sh
# Description: backup(), move_aside() and link_to() never overwrite an earlier
#              backup made in the same second.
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
# contains TEXT NEEDLE: true when TEXT has NEEDLE
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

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

echo "move_aside(): a folder is moved, not copied, and the first one is kept"
mkdir -p "$HOME/.pyenv/versions/3.11.8"
echo first > "$HOME/.pyenv/marker"
move_aside "$HOME/.pyenv" >/dev/null
check "the tree is gone from its own path"   '[ ! -e "$HOME/.pyenv" ]'
check "and is intact in the backup"          '[ "$(cat "$HOME/.pyenv.bak-$STAMP/marker")" = first ] && [ -d "$HOME/.pyenv.bak-$STAMP/versions/3.11.8" ]'
check "MOVED_ASIDE names where it went"      '[ "$MOVED_ASIDE" = "$HOME/.pyenv.bak-$STAMP" ]'
check "the move is in the change log"        'grep -q "BACKUP-MOVED $HOME/.pyenv -> $HOME/.pyenv.bak-$STAMP" "$SETUP_ENV_LOG"'

# The second reinstall in the same second must not bury the only original.
mkdir -p "$HOME/.pyenv"
echo second > "$HOME/.pyenv/marker"
move_aside "$HOME/.pyenv" >/dev/null
check "a second move in one second gets -1"  '[ "$(cat "$HOME/.pyenv.bak-$STAMP-1/marker")" = second ]'
check "the first backup still holds the original" '[ "$(cat "$HOME/.pyenv.bak-$STAMP/marker")" = first ]'

# A failed reinstall leaves nothing at the path; re-running must be a no-op so
# the backup it already made is not replaced by an empty one.
move_aside "$HOME/.pyenv" >/dev/null; mrc=$?
check "a missing path is a silent no-op"     '[ "$mrc" -eq 0 ] && [ -z "$MOVED_ASIDE" ]'

echo "move_aside(): dry-run reports the move without making it"
mkdir -p "$HOME/.nvm"
out="$(DRY=1 move_aside "$HOME/.nvm")"
check "dry-run prints the mv and moves nothing" 'contains "$out" "[dry-run] mv $HOME/.nvm" && [ -d "$HOME/.nvm" ]'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
