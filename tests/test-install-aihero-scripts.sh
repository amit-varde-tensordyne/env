#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-install-aihero-scripts.sh
# Description: tools/install_aihero_scripts.sh installs five AI Hero skills
#              into a git repo, and the four modes refuse what they must.
# -----------------------------------------------------------------------------
# Nothing is downloaded. A real run is given a fake node and a fake npx on
# PATH; npx records the directory it was started in and the arguments it
# received, then exits 0. --dry-run is checked separately, with a node that
# always fails, so a dry-run that secretly needs Node cannot pass.
#
# What a run must not do is checked on the target repo: --dry-run leaves no
# .agents directory and no skills-lock.json, and a skill whose lock names a
# different source is never named in an add or a remove.
#
# Usage: tests/test-install-aihero-scripts.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # check() evals the single-quoted conditions, which read these variables
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$REPO/tools/install_aihero_scripts.sh"

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/aihero-skills-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin"
export NPX_LOG="$T/npx.log"
cat > "$T/bin/node" << 'EOF'
#!/bin/sh
if [ "${FAKE_NODE_VERSION:-}" = fail ]; then
  echo "node broken" >&2
  exit 1
fi
if [ "$1" = "-p" ]; then
  printf '%s\n' "${FAKE_NODE_VERSION:-22.20.0}"
  exit 0
fi
echo "unexpected node: $*" >&2
exit 1
EOF
cat > "$T/bin/npx" << 'EOF'
#!/bin/sh
printf '%s\n' "$PWD" >> "$NPX_LOG"
printf '%s\n' "$*" >> "$NPX_LOG"
exit 0
EOF
chmod +x "$T/bin/node" "$T/bin/npx"

repo="$T/repo"
git init -q "$repo"
FAKE_PATH="$T/bin:$PATH"

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; printf '%s\n' "$out" | sed 's/^/       | /'; fail=$((fail + 1)); fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

run_s() {
  out="$(cd "$repo" && env FAKE_NODE_VERSION="${FAKE_NODE_VERSION:-}" PATH="$FAKE_PATH" "$S" "$@" 2>&1)"
  rc=$?
}

dry_line() {
  printf '%s\n' "$out" | grep '\[dry-run\]' || true
}

clean_skills() {
  rm -rf "$repo/.agents" "$repo/skills-lock.json"
  rm -f "$NPX_LOG"
}

# plant NAME SOURCE: a skill folder plus a lock entry in the CLI's layout.
plant() {
  local name="$1" source="$2" lock="$repo/skills-lock.json" tmp
  mkdir -p "$repo/.agents/skills/$name"
  printf '%s\n' "---" "name: $name" > "$repo/.agents/skills/$name/SKILL.md"
  tmp="$T/lock.tmp"
  if [ -f "$lock" ]; then
    awk -v name="$name" -v source="$source" '
      /^  "version":/ && !done {
        printf "    \"%s\": {\n      \"source\": \"%s\"\n    },\n", name, source
        done = 1
      }
      { print }
    ' "$lock" > "$tmp"
  else
    cat > "$tmp" << EOF
{
  "skills": {
    "$name": {
      "source": "$source"
    }
  },
  "version": 2
}
EOF
  fi
  mv "$tmp" "$lock"
}

echo "usage"
FAKE_NODE_VERSION=fail
out="$( "$S" --help 2>&1 )"; rc=$?
check "--help exits 0 and names the skills and the modes" \
  '[ "$rc" -eq 0 ] && contains "$out" "improve-codebase-architecture" && contains "$out" "diagnosing-bugs" && contains "$out" "triage" && contains "$out" "wizard" && contains "$out" "implement-spec" && contains "$out" "--uninstall"'

out="$( "$S" --nope 2>&1 )"; rc=$?
check "an unknown option exits 2" '[ "$rc" -eq 2 ] && contains "$out" "unknown option"'

out="$( "$S" --update --uninstall "$repo" 2>&1 )"; rc=$?
check "two modes exit 2" '[ "$rc" -eq 2 ] && contains "$out" "one mode"'

out="$( "$S" update --reinstall "$repo" 2>&1 )"; rc=$?
check "a mode word and a different flag exit 2" '[ "$rc" -eq 2 ]'

out="$( "$S" "$repo" "$repo" 2>&1 )"; rc=$?
check "two repo paths exit 2" '[ "$rc" -eq 2 ]'

out="$( "$S" --mode sideways "$repo" 2>&1 )"; rc=$?
check "--mode rejects a mode it does not have" '[ "$rc" -eq 2 ] && contains "$out" "--mode"'

out="$( "$S" --list --update "$repo" 2>&1 )"; rc=$?
check "--list does not take a mode" '[ "$rc" -eq 2 ]'

mkdir -p "$T/notrepo"
out="$( "$S" --dry-run "$T/notrepo" 2>&1 )"; rc=$?
check "a directory that is not a git repo exits 1" '[ "$rc" -eq 1 ] && contains "$out" "not a git repo"'

out="$( "$S" --dry-run "$T/no-such" 2>&1 )"; rc=$?
check "a missing path exits 1" '[ "$rc" -eq 1 ] && contains "$out" "not a directory"'

echo "install"
clean_skills
FAKE_NODE_VERSION=fail
run_s --dry-run
add="$(dry_line)"
check "dry-run install names every skill and the default agents" \
  '[ "$rc" -eq 0 ] && contains "$add" "skills@latest" && contains "$add" "mattpocock/skills" && contains "$add" "--skill improve-codebase-architecture" && contains "$add" "--skill diagnosing-bugs" && contains "$add" "--skill triage" && contains "$add" "--skill wizard" && contains "$add" "--skill implement-spec" && contains "$add" "--agent claude-code" && contains "$add" "--agent cursor" && contains "$add" " -y " && ! contains "$add" "--all"'
check "dry-run writes nothing and does not need Node" \
  '[ ! -e "$repo/.agents" ] && [ ! -e "$repo/skills-lock.json" ] && [ ! -e "$NPX_LOG" ]'

run_s --dry-run --agent codex
add="$(dry_line)"
check "--agent replaces the default agents" \
  '[ "$rc" -eq 0 ] && contains "$add" "--agent codex" && ! contains "$add" "cursor"'

mkdir -p "$repo/nested/down"
out="$(cd "$repo/nested/down" && env FAKE_NODE_VERSION=fail PATH="$FAKE_PATH" "$S" --dry-run 2>&1)"; rc=$?
check "a path inside the repo uses the repo root" \
  '[ "$rc" -eq 0 ] && contains "$out" "using the repo root" && contains "$out" "$repo"'

plant triage mattpocock/skills
run_s --dry-run
add="$(dry_line)"
check "install leaves a skill that is already from this source" \
  '[ "$rc" -eq 0 ] && contains "$out" "already installed: triage" && ! contains "$add" "--skill triage" && contains "$add" "--skill wizard"'

plant wizard other/skills
run_s --dry-run
add="$(dry_line)"
check "install skips a skill from another source and exits 1" \
  '[ "$rc" -eq 1 ] && contains "$out" "another source" && contains "$out" "wizard" && ! contains "$add" "--skill wizard" && contains "$add" "--skill diagnosing-bugs"'
check "the foreign skill is still on disk" \
  '[ -f "$repo/.agents/skills/wizard/SKILL.md" ]'

echo "list, update, reinstall, uninstall"
clean_skills
plant wizard mattpocock/skills
plant triage other/skills
mkdir -p "$repo/.agents/skills/diagnosing-bugs"
printf '%s\n' "---" "name: diagnosing-bugs" > "$repo/.agents/skills/diagnosing-bugs/SKILL.md"
run_s --list
wizard_line="$(printf '%s\n' "$out" | grep '^wizard ' || true)"
triage_line="$(printf '%s\n' "$out" | grep '^triage ' || true)"
bugs_line="$(printf '%s\n' "$out" | grep '^diagnosing-bugs ' || true)"
spec_line="$(printf '%s\n' "$out" | grep '^implement-spec ' || true)"
check "--list reports present, foreign, unlocked and missing" \
  '[ "$rc" -eq 0 ] && contains "$wizard_line" "present" && contains "$triage_line" "foreign" && contains "$bugs_line" "unlocked" && contains "$spec_line" "missing"'

clean_skills
plant wizard mattpocock/skills
run_s update --dry-run
add="$(dry_line)"
check "update installs the missing skills and updates the one that is there" \
  '[ "$rc" -eq 0 ] && contains "$out" "missing, installing first" && contains "$out" "updating: wizard" && contains "$add" "update" && contains "$add" "-p" && contains "$add" "--source" && contains "$add" "mattpocock/skills" && contains "$add" "wizard" && contains "$add" "--skill triage" && ! contains "$add" "--skill wizard"'

clean_skills
plant wizard mattpocock/skills
run_s --reinstall --dry-run
add="$(dry_line)"
check "reinstall removes the installed skills and adds all five" \
  '[ "$rc" -eq 0 ] && contains "$out" "removing: wizard" && contains "$add" "remove" && contains "$add" "wizard" && contains "$add" "add" && contains "$add" "--skill wizard" && contains "$add" "--skill triage"'
check "reinstall dry-run does not delete the skill" \
  '[ -f "$repo/.agents/skills/wizard/SKILL.md" ]'

clean_skills
plant triage other/skills
plant wizard mattpocock/skills
run_s --reinstall --dry-run
add="$(dry_line)"
check "reinstall stops before removing anything when one skill is not ours" \
  '[ "$rc" -eq 1 ] && contains "$out" "another source" && [ -z "$add" ] && [ -f "$repo/.agents/skills/wizard/SKILL.md" ] && [ -f "$repo/.agents/skills/triage/SKILL.md" ]'

clean_skills
run_s --uninstall --dry-run
check "uninstall of nothing is a no-op" \
  '[ "$rc" -eq 0 ] && contains "$out" "nothing to uninstall" && [ -z "$(dry_line)" ]'

clean_skills
plant wizard mattpocock/skills
plant triage other/skills
run_s --uninstall --dry-run
add="$(dry_line)"
check "uninstall removes only the skills from this source" \
  '[ "$rc" -eq 1 ] && contains "$out" "removing: wizard" && contains "$add" "remove" && contains "$add" "wizard" && ! contains "$add" "triage" && contains "$out" "another source"'

echo "a real run, with a fake npx"
clean_skills
FAKE_NODE_VERSION=22.20.0
run_s
npx_pwd="$(head -n 1 "$NPX_LOG" 2>/dev/null || true)"
npx_args="$(sed -n '2p' "$NPX_LOG" 2>/dev/null || true)"
repo_phys="$(cd "$repo" && pwd -P)"
check "install runs npx in the target repo" \
  '[ "$rc" -eq 0 ] && [ "$npx_pwd" = "$repo_phys" ] && contains "$npx_args" "--yes skills@latest add mattpocock/skills" && contains "$npx_args" "--skill implement-spec"'

clean_skills
plant wizard mattpocock/skills
plant triage mattpocock/skills
plant diagnosing-bugs mattpocock/skills
plant improve-codebase-architecture mattpocock/skills
plant implement-spec mattpocock/skills
run_s
check "install does not call npx when all five are already there" \
  '[ "$rc" -eq 0 ] && contains "$out" "already installed:" && [ ! -e "$NPX_LOG" ]'

clean_skills
FAKE_NODE_VERSION=18.0.0
run_s
check "a node older than 22.20 is refused before npx runs" \
  '[ "$rc" -eq 1 ] && contains "$out" "too old" && [ ! -e "$NPX_LOG" ]'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
