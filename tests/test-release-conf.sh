#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-release-conf.sh
# Description: lib/release-conf.bash reads the release.yaml subset exactly, and
#              refuses every line outside it instead of skipping it.
# -----------------------------------------------------------------------------
# release.yaml drives create_release.sh and bin/pin-env-repo.sh, and the repo
# ships no yaml parser: the reader in lib/release-conf.bash accepts a
# deliberately restricted subset (see release.yaml's header). The whole point
# is that it is STRICT - env_conf_get in lib/common.bash returns empty for a
# key it cannot find, which is right for optional shell settings, but a release
# that read "draft" or a gate from a typo is the failure this file prevents.
# So every refusal below is checked as a refusal, not as an empty value.
#
# The real release.yaml is parsed too, so a change to it that leaves the subset
# fails here rather than at the next release.
#
# Runs in a throwaway folder with no network.
#
# Usage: tests/test-release-conf.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # check() evals the single-quoted conditions, which read these variables
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/release-conf-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" SETUP_ENV_LOG="$T/setup-env.log"
mkdir -p "$HOME"

# shellcheck source=lib/common.bash
source "$REPO/lib/common.bash"
# shellcheck source=lib/release-conf.bash
source "$REPO/lib/release-conf.bash"

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; fail=$((fail + 1)); fi
}

# conf TEXT -> write TEXT to a fresh file and echo its path
n=0
conf() {
  n=$((n + 1))
  local f="$T/conf-$n.yaml"
  printf '%s\n' "$1" > "$f"
  printf '%s' "$f"
}

# refused FILE: true when the reader rejected the file rather than reading it.
# The subshell is what makes this a refusal test: die exits, so a reader that
# merely returned empty would leave status 0 here and fail the check.
refused() { ( release_conf_flat "$1" ) >/dev/null 2>&1; [ $? -ne 0 ]; }

echo "the repo's own release.yaml"
f="$REPO/release.yaml"
check "parses"                         'release_conf_flat "$f" >/dev/null 2>&1'
check "tag_prefix is set"              '[ -n "$(release_conf_get tag_prefix "$f")" ]'
check "first_version is a version"     '[[ "$(release_conf_get first_version "$f")" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]'
check "release.workflow names a workflow file" \
      'grep -qx "name: $(release_conf_get release.workflow "$f")" "$REPO/.github/workflows/ci.yml"'
check "release.notes_from is pr or commits" \
      'case "$(release_conf_get release.notes_from "$f")" in pr|commits) true ;; *) false ;; esac'
check "release.ci_poll_seconds is a positive integer" \
      '[[ "$(release_conf_get release.ci_poll_seconds "$f")" =~ ^[1-9][0-9]*$ ]]'
check "release.ci_wait_seconds is whole seconds" \
      '[[ "$(release_conf_get release.ci_wait_seconds "$f")" =~ ^[0-9]+$ ]]'
# A budget shorter than one interval would sleep past its own deadline, so the
# gate refuses it; 0 is the deliberate "do not wait at all".
check "release.ci_wait_seconds is 0 or at least one poll" \
      '[ "$(release_conf_get release.ci_wait_seconds "$f")" -eq 0 ] ||
       [ "$(release_conf_get release.ci_wait_seconds "$f")" -ge "$(release_conf_get release.ci_poll_seconds "$f")" ]'
check "release.draft is a boolean"     'release_conf_bool release.draft "$f" || [ $? -eq 1 ]'
check "pin.path is set"                '[ -n "$(release_conf_get pin.path "$f")" ]'

echo "the accepted subset"
f="$(conf 'top: one
# a whole-line comment

section:
  child: two
  spaced: three   # trailing comment
  quoted: "has # a hash"
  single: '\''keeps   spaces'\''
after: four')"
check "left-margin scalar"             '[ "$(release_conf_get top "$f")" = one ]'
check "nested scalar"                  '[ "$(release_conf_get section.child "$f")" = two ]'
check "trailing comment stripped"      '[ "$(release_conf_get section.spaced "$f")" = three ]'
check "a hash inside quotes is kept"   '[ "$(release_conf_get section.quoted "$f")" = "has # a hash" ]'
check "single quotes keep inner spaces" '[ "$(release_conf_get section.single "$f")" = "keeps   spaces" ]'
check "a scalar after a section closes it" '[ "$(release_conf_get after "$f")" = four ]'
check "an absent key is empty, not an error" '[ -z "$(release_conf_get section.nope "$f")" ]'
check "release_conf_keys lists the section, in file order" \
      '[ "$(release_conf_keys section "$f" | tr "\n" " ")" = "child spaced quoted single " ]'
check "a left-margin key is not a child of a section" \
      '[ -z "$(release_conf_keys top "$f")" ]'

echo "required keys and booleans"
f="$(conf 'yes_key: true
no_key: false
maybe: TRUE')"
check "bool true"                      'release_conf_bool yes_key "$f"'
check "bool false"                     '! release_conf_bool no_key "$f"'
check "a non-boolean is refused, not read as off" \
      '( release_conf_bool maybe "$f" ) >/dev/null 2>&1; [ $? -ne 0 ]'
check "require returns the value"      '[ "$(release_conf_require yes_key "$f")" = true ]'
check "require dies on a missing key"  '( release_conf_require gone "$f" ) >/dev/null 2>&1; [ $? -ne 0 ]'
check "a missing file is refused"      'refused "$T/no-such-file.yaml"'

echo "everything outside the subset is refused"
check "a tab indent"                   'refused "$(conf "s:
'"$(printf '\t')"'x: 1")"'
check "a three-space indent"           'refused "$(conf "s:
   x: 1")"'
check "a list item"                    'refused "$(conf "s:
  - one")"'
check "a key with no colon"            'refused "$(conf "just-a-word")"'
check "an indented key with no section above it" \
      'refused "$(conf "  orphan: 1")"'
check "an indented key under a scalar" 'refused "$(conf "scalar: v
  child: 1")"'
check "a duplicate key"                'refused "$(conf "k: 1
k: 2")"'
check "a duplicate nested key"         'refused "$(conf "s:
  k: 1
  k: 2")"'
check "a reopened section"             'refused "$(conf "s:
  a: 1
s:
  b: 2")"'
check "a flow collection"              'refused "$(conf "k: [one, two]")"'
check "a flow mapping"                 'refused "$(conf "k: {a: 1}")"'
check "an anchor"                      'refused "$(conf "k: &anchor 1")"'
check "a block scalar"                 'refused "$(conf "k: |")"'
check "an unterminated double quote"   'refused "$(conf "k: \"open")"'
check "a space inside a key name"      'refused "$(conf "two words: 1")"'
# An explicitly empty value is refused rather than read as a section header:
# "k:" and "k: \"\"" look the same once the quotes are stripped, and a release
# must not depend on telling them apart.
check "an explicitly empty value"      'refused "$(conf "k: \"\"")"'
check "a second level of nesting"      'refused "$(conf "a:
  b:
    c: 1")"'

echo "a refusal names the file and the line"
f="$(conf 'good: 1
k: [bad]')"
msg="$( ( release_conf_flat "$f" ) 2>&1 )"
check "the message carries the file and line 2" 'case "$msg" in *"$f:2:"*) true ;; *) false ;; esac'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
