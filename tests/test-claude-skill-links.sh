#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-claude-skill-links.sh
# Description: setup-env.sh links skills AND their helper kits (gu-common) into
#              ~/.claude/skills, at the repo's MAIN worktree, and env-doctor
#              reports a missing helper link or one into a temporary worktree.
# -----------------------------------------------------------------------------
# Every /gu-* skill runs ~/.claude/skills/gu-common/bin/gu and reads
# ~/.claude/skills/gu-common/CONVENTIONS.md. gu-common has no SKILL.md, so a loop
# that linked only SKILL.md folders left it out, and on a machine with per-skill
# links (not ~/.claude -> claude/) every /gu-* skill failed with "No such file or
# directory". Runs in a throwaway HOME with ~/.claude as a real folder.
#
# The second half covers the worktree case. This repo's own flow works in
# <repo>/.claude/worktrees/<name> and `gu worktree --cleanup` deletes those once
# their PR merges, so a run from inside one used to leave every ~/.claude link
# pointing at a checkout that was about to be removed. The links must name the
# main checkout instead, and env-doctor must FAIL on a machine that already has
# the broken ones.
#
# Usage: tests/test-claude-skill-links.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2034  # variables are read by the check conditions, which check() evals
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BU="$REPO"     # pin the checkout under test (env.sh exports BU into shells)
# Host links name the repo's MAIN worktree, so that one made from a linked worktree
# still works after that worktree is removed. Same path when this test is run from
# the main checkout; different when it is run from a worktree, as CI is not but a
# contributor following docs/worktree-flow.md is.
MAIN="$(git -C "$REPO" worktree list --porcelain 2>/dev/null | awk '/^worktree /{sub(/^worktree /, ""); print; exit}')"
{ [ -n "$MAIN" ] && [ -d "$MAIN" ]; } || MAIN="$REPO"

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
check "gu-common is linked to the main checkout's folder" '[ -L "$SK/gu-common" ] && [ "$(phys "$SK/gu-common")" = "$(phys "$MAIN/claude/skills/gu-common")" ]'
check "the path the /gu-* skills call exists" '[ -f "$SK/gu-common/bin/gu" ] && [ -f "$SK/gu-common/CONVENTIONS.md" ]'
check "~/.claude/skills/gu-common/bin/gu runs" 'bash "$SK/gu-common/bin/gu" help >/dev/null 2>&1'
missing=""
for d in "$MAIN"/claude/skills/*/; do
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
check "re-pointed link goes to the repo again" '[ "$(phys "$SK/gu-push")" = "$(phys "$MAIN/claude/skills/gu-push")" ]'
check "nothing named *.bak-* is left in ~/.claude/skills" '[ -z "$(ls "$SK" | grep "\.bak-")" ]'
check "the re-point is in the change log with the old target" 'grep -q "RELINK $SK/gu-push -> .* (was -> $T)" "$SETUP_ENV_LOG"'
check "a real skill folder is moved to ~/.claude/skills-backup, contents kept" 'grep -qx keep "$HOME"/.claude/skills-backup/gu-auth.bak-*/SKILL.md'
check "and gu-auth is then the repo's link" '[ -L "$SK/gu-auth" ] && [ -f "$SK/gu-auth/SKILL.md" ]'
ln -s "$MAIN/claude/skills/gu-push" "$SK/gu-push.bak-20000101-000000"
out="$(bash "$REPO/bin/env-doctor" 2>&1)"
check "env-doctor warns about a leftover *.bak-* in skills/" 'contains "$out" "backup(s) named *.bak-* in ~/.claude/skills"'

# ---- A run from inside a linked worktree ------------------------------------
# A throwaway repo with a worktree of its own, so nothing here depends on how the
# checkout running this test happens to be laid out, and a second throwaway HOME.
echo "setup-env.sh from inside a linked worktree"
CLONE="$T/clone"
WT="$CLONE/.claude/worktrees/wt-test"
H2="$T/home2"
mkdir -p "$H2/.claude" "$CLONE"
SK2="$H2/.claude/skills"
CLONE_P=""             # git prints paths with the symlinks resolved ($TMPDIR has them)
# Built from THIS working tree, not cloned from what is committed: the run below
# has to exercise the code in this checkout, uncommitted changes included. Its
# .git and .claude are dropped, so nothing of this machine comes along.
build_repo() {
  cp -R "$REPO/." "$CLONE/" || return 1
  rm -rf "$CLONE/.git" "$CLONE/.claude" || return 1
  git -C "$CLONE" init -q || return 1
  git -C "$CLONE" add -A || return 1
  git -C "$CLONE" -c user.name=t -c user.email=t@t \
      commit -q -m "working tree under test" || return 1
  git -C "$CLONE" worktree add -q -b wt-test "$WT" HEAD
}
if ! build_repo >/dev/null 2>&1; then
  echo "  FAIL could not build a repo with a worktree to test"; fail=$((fail + 1))
else
  out="$(HOME="$H2" BU="$WT" SETUP_ENV_LOG="$T/setup-env-wt.log" \
         SETUP_ENV_MANIFEST="$T/manifest-wt" \
         bash "$WT/setup-env.sh" -y --only claude </dev/null 2>&1)"; rc=$?
  check "setup-env.sh exits 0 from the worktree" '[ "$rc" -eq 0 ]'
  CLONE_P="$(phys "$CLONE")"
  check "it says links will point at the main checkout" 'contains "$out" "main checkout $CLONE_P"'
  check "gu-common is linked to the MAIN checkout, not the worktree" \
    '[ "$(phys "$SK2/gu-common")" = "$(phys "$CLONE/claude/skills/gu-common")" ]'
  check "no ~/.claude link points into the worktree" \
    '[ -z "$(find "$SK2" -maxdepth 1 -type l -lname "$WT/*" 2>/dev/null)" ]'
  check "the change log records both paths" \
    'grep -q "SETUP start: repo=$WT links=$CLONE_P" "$T/setup-env-wt.log"'

  # The failure this guards: the worktree goes, every link into it dangles, and
  # the path every /gu-* skill runs by absolute path is the first to break.
  git -C "$CLONE" worktree remove --force "$WT" 2>/dev/null
  check "the worktree is really gone" '[ ! -d "$WT" ]'
  check "the path the /gu-* skills call still works" \
    'bash "$SK2/gu-common/bin/gu" help >/dev/null 2>&1'

  echo "env-doctor on a machine linked from a worktree"
  ln -sfn "$WT/claude/skills/gu-common" "$SK2/gu-common"
  out="$(HOME="$H2" BU="$CLONE" bash "$CLONE/bin/env-doctor" 2>&1)"; rc=$?
  check "a link into a worktree is a FAIL with the fix" \
    'printf "%s\n" "$out" | grep -q "FAIL.*temporary git worktree.*setup-env.sh --only claude"'
  check "env-doctor exits 1 on it" '[ "$rc" -eq 1 ]'
  out="$(HOME="$H2" BU="$CLONE" bash "$CLONE/setup-env.sh" -y --only claude </dev/null 2>&1)"
  check "setup-env.sh re-points it at the main checkout" \
    '[ "$(phys "$SK2/gu-common")" = "$(phys "$CLONE/claude/skills/gu-common")" ]'
  out="$(HOME="$H2" BU="$CLONE" bash "$CLONE/bin/env-doctor" 2>&1)"
  check "env-doctor then reports no worktree link" \
    'contains "$out" "no ~/.claude link points into a temporary git worktree"'
fi

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
