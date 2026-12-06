#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-release-notes.sh
# Description: gu release and create_release.sh share one release-notes module
# -----------------------------------------------------------------------------
# The bump, the grouping, the first version and the tag prefix used to be two
# copies. The drift test compared the copied text, so the version arithmetic
# outside the copies could disagree and the test stayed green. Both callers
# now source claude/skills/gu-common/release-notes.bash, and this test runs
# that module.
#
# Usage: tests/test-release-notes.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOD="$REPO/claude/skills/gu-common/release-notes.bash"
REL="$REPO/claude/skills/gu-common/cmd/release.sh"
CR="$REPO/create_release.sh"

pass=0
fail=0
check() {
    if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
    else echo "  FAIL $1"; [ -n "${3:-}" ] && echo "       $3"; fail=$((fail + 1)); fi
}

# shellcheck source=../claude/skills/gu-common/release-notes.bash
source "$MOD"
die() { printf 'die: %s\n' "$*" >&2; exit 1; }

rows=$'12|feat: add widgets|feature\n9|fix: stop the crash|bug\n3|chore: tidy|\n4|feat!: drop the old flag|breaking'

check "a breaking row is major" '[ "$(release_notes_bump "$rows")" = major ]'
check "a feature row is minor" '[ "$(release_notes_bump "1|feat: add|")" = minor ]'
check "anything else is a patch" '[ "$(release_notes_bump "1|chore: tidy|")" = patch ]'

notes="$(release_notes_render "$rows")"
check "breaking is its own section" 'printf "%s" "$notes" | grep -q "^## Breaking$"'
check "the feature is grouped" 'printf "%s" "$notes" | grep -q "^- feat: add widgets (#12)$"'
check "the fix is grouped" 'printf "%s" "$notes" | grep -q "^- fix: stop the crash (#9)$"'
check "a subject with no PR has no number" 'printf "%s" "$(release_notes_render "-|docs: note|")" | grep -q "^- docs: note$"'

check "no last tag uses first_version" '[ "$(release_notes_next "" v 0.1.0 "$rows")" = "0.1.0 first release" ]'
check "a fix on v1.2.3 is 1.2.4" '[ "$(release_notes_next v1.2.3 v 0.1.0 "1|fix: x|bug")" = "1.2.4 patch" ]'
check "a feature on v1.2.3 is 1.3.0" '[ "$(release_notes_next v1.2.3 v 0.1.0 "1|feat: x|")" = "1.3.0 minor" ]'
check "a breaking row is 2.0.0" '[ "$(release_notes_next v1.2.3 v 0.1.0 "1|feat!: x|breaking")" = "2.0.0 major" ]'
check "a non-v prefix is stripped" '[ "$(release_notes_next release-1.2.3 release- 0.1.0 "1|fix: x|")" = "1.2.4 patch" ]'
check "a tag that is not the prefix fails" '! release_notes_next v1.2.3 release- 0.1.0 "1|fix: x|" >/dev/null'

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/release-notes-test.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo"
printf 'tag_prefix: release-\nfirst_version: 2.0.0\n' > "$T/repo/release.yaml"
settings="$(release_notes_settings "$T/repo")"
check "release.yaml supplies prefix and first version" '[ "$settings" = "release- 2.0.0" ]' "$settings"
settings="$(release_notes_settings "$T/empty")"
check "no release.yaml keeps v and 0.1.0" '[ "$settings" = "v 0.1.0" ]' "$settings"

for f in "$REL" "$CR"; do
    base="${f#"$REPO/"}"
    check "$base calls release_notes_next" "grep -q release_notes_next '$f'"
    check "$base calls release_notes_render" "grep -q release_notes_render '$f'"
    check "$base has no copied bump block" "! grep -q '>>> release-bump' '$f'"
    check "$base has no copied notes awk" "! grep -q '## Breaking' '$f'"
done

if [ "$fail" -eq 0 ]; then
    echo "$pass checks passed"
    exit 0
fi
echo "$fail failed, $pass passed"
exit 1
