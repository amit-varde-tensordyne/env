#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-claude-skill-links.sh
# Description: setup-env.sh links skills AND their helper kits (gu-common) into
#              ~/.claude/skills, and env-doctor reports a missing helper link.
# -----------------------------------------------------------------------------
# Every /gu-* skill runs ~/.claude/skills/gu-common/bin/gu and reads
# ~/.claude/skills/gu-common/CONVENTIONS.md. gu-common has no SKILL.md, so a loop
# that linked only SKILL.md folders left it out, and on a machine with per-skill
# links (not ~/.claude -> claude/) every /gu-* skill failed with "No such file or
# directory". Runs in a throwaway HOME with ~/.claude as a real folder.
#
# Usage: tests/test-claude-skill-links.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2034  # variables are read by the check conditions, which check() evals
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BU="$REPO"     # pin the checkout under test (env.sh exports BU into shells)

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/skill-links-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" SETUP_ENV_LOG="$T/setup-env.log" SETUP_ENV_MANIFEST="$T/setup-env.manifest"
mkdir -p "$HOME/.claude"
SK="$HOME/.claude/skills"

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; fail=$((fail + 1)); fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
phys() { ( cd -P "$1" 2>/dev/null && pwd -P ); }

echo "setup-env.sh --only claude (per-skill links)"
out="$(bash "$REPO/setup-env.sh" -y --only claude </dev/null 2>&1)"; rc=$?
check "setup-env.sh exits 0" '[ "$rc" -eq 0 ]'
check "gu-common is linked to the repo's folder" '[ -L "$SK/gu-common" ] && [ "$(phys "$SK/gu-common")" = "$(phys "$REPO/claude/skills/gu-common")" ]'
check "the path the /gu-* skills call exists" '[ -f "$SK/gu-common/bin/gu" ] && [ -f "$SK/gu-common/CONVENTIONS.md" ]'
check "~/.claude/skills/gu-common/bin/gu runs" 'bash "$SK/gu-common/bin/gu" help >/dev/null 2>&1'
missing=""
for d in "$REPO"/claude/skills/*/; do
  d="${d%/}"; [ -f "$d/SKILL.md" ] || continue
  [ -f "$SK/$(basename "$d")/SKILL.md" ] || missing="$missing $(basename "$d")"
done
check "every SKILL.md folder is linked (missing:${missing:- none})" '[ -z "$missing" ]'
# synced/ and other app folders (no SKILL.md, no CONVENTIONS.md, no bin/) stay out.
mkdir -p "$T/synced/some-skill"
kind_of() { BU="$REPO" bash -c 'source "$BU/lib/common.bash"; claude_skill_kind "$1"' _ "$1"; }
check "claude_skill_kind: SKILL.md folder is a skill" '[ "$(kind_of "$REPO/claude/skills/gu-push")" = skill ]'
check "claude_skill_kind: gu-common is a helper" '[ "$(kind_of "$REPO/claude/skills/gu-common")" = helper ]'
check "claude_skill_kind: an app folder like synced/ is neither" '[ -z "$(kind_of "$T/synced")" ]'

echo "env-doctor"
out="$(bash "$REPO/bin/env-doctor" 2>&1)"
check "reports gu-common as reachable" 'contains "$out" "skill helper gu-common reachable"'
check "no FAIL in the Claude section" '! printf "%s\n" "$out" | sed -n "/Claude Code settings and skills/,/^$/p" | grep -q FAIL'

rm "$SK/gu-common"
out="$(bash "$REPO/bin/env-doctor" 2>&1)"; rc=$?
check "missing gu-common link is a FAIL with the fix" 'printf "%s\n" "$out" | grep -q "FAIL.*skill helper gu-common not linked.*setup-env.sh --only claude"'
check "env-doctor exits 1 (FAIL)" '[ "$rc" -eq 1 ]'

out="$(bash "$REPO/setup-env.sh" -y --only claude </dev/null 2>&1)"
check "setup-env.sh puts the link back" '[ -L "$SK/gu-common" ] && [ -f "$SK/gu-common/bin/gu" ]'

echo "backups (link_to)"
# Re-pointing a skill link must not leave <name>.bak-* in skills/ (Claude loads it
# as a second copy of the skill), and a real folder must be moved, not lost.
ln -sfn "$T" "$SK/gu-push"                         # a link to somewhere else
rm -f "$SK/gu-auth"; mkdir "$SK/gu-auth"
echo keep > "$SK/gu-auth/SKILL.md"                 # a real folder (a stale copy)
out="$(bash "$REPO/setup-env.sh" -y --only claude </dev/null 2>&1)"
check "re-pointed link goes to the repo again" '[ "$(phys "$SK/gu-push")" = "$(phys "$REPO/claude/skills/gu-push")" ]'
check "nothing named *.bak-* is left in ~/.claude/skills" '[ -z "$(ls "$SK" | grep "\.bak-")" ]'
check "the re-point is in the change log with the old target" 'grep -q "RELINK $SK/gu-push -> .* (was -> $T)" "$SETUP_ENV_LOG"'
check "a real skill folder is moved to ~/.claude/skills-backup, contents kept" 'grep -qx keep "$HOME"/.claude/skills-backup/gu-auth.bak-*/SKILL.md'
check "and gu-auth is then the repo's link" '[ -L "$SK/gu-auth" ] && [ -f "$SK/gu-auth/SKILL.md" ]'
ln -s "$REPO/claude/skills/gu-push" "$SK/gu-push.bak-20000101-000000"
out="$(bash "$REPO/bin/env-doctor" 2>&1)"
check "env-doctor warns about a leftover *.bak-* in skills/" 'contains "$out" "backup(s) named *.bak-* in ~/.claude/skills"'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
