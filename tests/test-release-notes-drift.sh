#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-release-notes-drift.sh
# Description: create_release.sh and `gu release` must answer the same way
#              about the same commit range.
# -----------------------------------------------------------------------------
# `gu release` (claude/skills/gu-common/cmd/release.sh) already works out the
# bump from what merged and groups the notes into Breaking / Features / Fixes /
# Other. create_release.sh needs the same two answers, and carries COPIES of
# both blocks rather than sourcing them: claude/skills/ is linked into
# ~/.claude/skills and `gu` runs standalone against its own lib.sh, so a shared
# library in lib/ would break `gu` on any machine where the skills are linked
# without this checkout.
#
# That is the same trade bootstrap.sh makes, and it gets the same guard:
# tests/check-helper-drift.sh keeps bootstrap.sh's copies honest, and this
# keeps these two honest. Without it the two would quietly start suggesting
# different versions for one set of pull requests, and the release notes a tag
# carries would stop matching what `gu release` showed before cutting it.
#
# Alignment is not drift, so both sides are compared with runs of whitespace
# collapsed - exactly what check-helper-drift.sh does for the same reason.
#
# Usage: tests/test-release-notes-drift.sh
# Exit:  0 the copies match, 1 one drifted, is empty, or lost its markers
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO/claude/skills/gu-common/cmd/release.sh"
DST="$REPO/create_release.sh"
BLOCKS="release-bump release-notes"

for f in "$SRC" "$DST"; do
    [ -f "$f" ] || { echo "MISSING  $f"; exit 1; }
done

# block FILE NAME: the lines between the "# >>> NAME, ... >>>" and
# "# <<< NAME <<<" markers, with runs of whitespace collapsed.
block() {
    # Not named "close": that is an awk built-in, and using it as a variable
    # is a syntax error rather than a wrong answer.
    awk -v m_open=">>> $2," -v m_end="<<< $2 <<<" '
        index($0, m_open) { p = 1; next }
        index($0, m_end)  { exit }
        p { print }
    ' "$1" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//'
}

rc=0
for name in $BLOCKS; do
    a="$(block "$SRC" "$name")"
    b="$(block "$DST" "$name")"
    if [ -z "$a" ] || [ -z "$b" ]; then
        echo "MISSING  $name: no marked block in $([ -z "$a" ] && echo "${SRC#"$REPO/"}" || echo "${DST#"$REPO/"}")"
        echo "         markers are '# >>> $name, ... >>>' and '# <<< $name <<<'"
        rc=1
    elif [ "$a" != "$b" ]; then
        echo "DRIFT    $name differs between ${SRC#"$REPO/"} and ${DST#"$REPO/"}:"
        diff <(printf '%s\n' "$a") <(printf '%s\n' "$b") | sed 's/^/           /'
        rc=1
    else
        echo "same     $name ($(printf '%s\n' "$a" | grep -c .) lines)"
    fi
done

if [ "$rc" -eq 0 ]; then
    echo "create_release.sh is in step with gu release"
else
    echo "Update both copies so they match, or they will suggest different versions."
fi
exit "$rc"
