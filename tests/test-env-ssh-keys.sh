#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-env-ssh-keys.sh
# Description: env-ssh.sh export-keys copies, release-keys undoes adopt-keys. No network.
# -----------------------------------------------------------------------------
# The bug this guards: the env-ssh skill used to MOVE ~/.ssh/*.pub into
# <env>/ssh/ and symlink them back (adopt-keys). That folder is git-ignored, so
# the keys never travelled with the repo, and once ssh/pubkeys/ became the one
# export location nothing read them either - all it left was a ~/.ssh that
# breaks when the checkout moves. adopt-keys is gone; export-keys copies through
# scripts/export-ssh-pub.sh, and release-keys still undoes an old adopt-keys.
#
# What is proved here:
#   - adopt-keys refuses and names its replacements, rather than silently
#     falling through to the usage dump
#   - export-keys is a dry run until --apply, and then COPIES: the source stays
#     a regular file in ~/.ssh, never a link into the repo
#   - export-keys reaches the exporter with this script's SSH_HOME, so
#     ENV_SSH_SSH_HOME is honoured end to end
#   - release-keys turns a link back into a regular file at mode 644 (adopt-keys
#     moved the file with its mode, which could be 600)
#   - release-keys says plainly that it cannot recover a link whose target is
#     already gone, instead of leaving a broken link behind
#   - status reports the leftovers, and that ssh/pubkeys/ is tracked
#   - no private key is read, moved or exported
#
# Both scripts resolve their paths from their own location, so this runs them
# from a throwaway copy of the repo with HOME and SSH_HOME inside a temp
# directory. Nothing outside that directory is read or written.
#
# Usage: tests/test-env-ssh-keys.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The scripts under test resolve the repo from $BU. env.sh exports BU into every
# configured shell, so without this a developer running the tests from their own
# shell would silently test a DIFFERENT checkout. Pin it.
export BU="$REPO"

command -v ssh-keygen >/dev/null 2>&1 || { echo "ssh-keygen is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "git is required" >&2; exit 1; }

# TMPDIR ends with a slash on macOS, which would put "//" inside every path built
# from it, and the scripts print the paths they were given.
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/env-ssh-keys-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
[ -n "$T" ] && [ -d "$T" ] || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT

# Just enough repo for scripts/lib.sh to resolve ROOT to it and for env-ssh.sh
# to accept it as ENV_DIR.
FAKE="$T/repo"
mkdir -p "$FAKE/scripts" "$FAKE/lib" "$FAKE/ssh" "$FAKE/claude/skills/env-ssh/scripts"
cp "$REPO/scripts/export-ssh-pub.sh" "$FAKE/scripts/export-ssh-pub.sh"
cp "$REPO/scripts/lib.sh"            "$FAKE/scripts/lib.sh"
cp "$REPO/lib/scan-patterns.bash"    "$FAKE/lib/scan-patterns.bash"
cp "$REPO/.gitignore"                "$FAKE/.gitignore"
cp "$REPO/claude/skills/env-ssh/scripts/env-ssh.sh" "$FAKE/claude/skills/env-ssh/scripts/env-ssh.sh"
: > "$FAKE/env.sh"
S="$FAKE/claude/skills/env-ssh/scripts/env-ssh.sh"
OUTDIR="$FAKE/ssh/pubkeys"
# status reads check-ignore, which needs no commits and no identity.
git -C "$FAKE" init -q >/dev/null 2>&1

# HOME and SSH_HOME are deliberately different directories: the exporter
# defaults to $HOME/.ssh, so a key only lands in ssh/pubkeys/ if export-keys
# passed this script's SSH_HOME through to it.
export HOME="$T/home"
ALT="$T/altssh"
mkdir -p "$HOME/.ssh" "$ALT"
chmod 700 "$HOME/.ssh" "$ALT"
export ENV_SSH_ENV_DIR="$FAKE"
export ENV_SSH_SSH_HOME="$ALT"

pass=0
fail=0
check() { # name, 0 to pass, [detail]
  if [ "$2" -eq 0 ]; then
    echo "  ok   $1"
    pass=$((pass + 1))
  else
    echo "  FAIL $1 ${3:-}"
    fail=$((fail + 1))
  fi
}
has() { # echo 0 if $1 contains $2
  case "$1" in *"$2"*) echo 0 ;; *) echo 1 ;; esac
}
lacks() { # echo 0 if $1 does not contain $2
  case "$1" in *"$2"*) echo 1 ;; *) echo 0 ;; esac
}
is() { # echo 0 when the two strings are equal
  [ "$1" = "$2" ] && echo 0 || echo 1
}
run() { # run the script; stdout in OUT, stderr in $T/err, status in RC
  RC=0
  OUT="$(bash "$S" "$@" 2>"$T/err")" || RC=$?
}
mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }
count_pub() { local n=0 f; for f in "$OUTDIR"/*.pub; do [ -f "$f" ] && n=$((n + 1)); done; echo "$n"; }

# The comment carries a host name on purpose: the exporter's scrub is what keeps
# it out, and this proves export-keys goes through the exporter rather than
# copying the bytes itself.
ssh-keygen -t ed25519 -N '' -C 'someone@secret-internal-box' -f "$ALT/id_test" -q
chmod 600 "$ALT/id_test"
chmod 644 "$ALT/id_test.pub"
PRIV_BEFORE="$(cat "$ALT/id_test")"

echo "adopt-keys is gone and says what replaced it"
run adopt-keys
check "adopt-keys exits non-zero" "$([ "$RC" -ne 0 ] && echo 0 || echo 1)" "rc=$RC"
check "adopt-keys names export-keys"  "$(has "$OUT" 'export-keys')"
check "adopt-keys names release-keys" "$(has "$OUT" 'release-keys')"
check "adopt-keys moved nothing" "$(is "$(mode_of "$ALT/id_test.pub")x" "644x")"
check "adopt-keys left a regular file" "$([ -f "$ALT/id_test.pub" ] && [ ! -L "$ALT/id_test.pub" ] && echo 0 || echo 1)"

echo "export-keys is a dry run until --apply"
run export-keys
check "export-keys dry run succeeds" "$(is "$RC" 0)" "$(cat "$T/err")"
check "export-keys dry run says so"  "$(has "$OUT" '[dry-run]')"
check "export-keys dry run warns to re-run" "$(has "$OUT" '--apply')"
check "export-keys dry run writes nothing" "$(is "$(count_pub)" 0)"

echo "export-keys --apply copies into ssh/pubkeys/"
run export-keys --user tester --host box --apply
check "export-keys --apply succeeds" "$(is "$RC" 0)" "$(cat "$T/err")"
check "export-keys --apply wrote one key" "$(is "$(count_pub)" 1)"
check "named <user>.<host>.<label>.pub" "$([ -f "$OUTDIR/tester.box.id_test.pub" ] && echo 0 || echo 1)" "got: $(ls "$OUTDIR" 2>/dev/null)"
# Only possible if SSH_HOME reached the exporter: $HOME/.ssh is empty.
check "read SSH_HOME, not \$HOME/.ssh" "$(is "$(count_pub)" 1)"

echo "export-keys copies - it never moves or links"
check "source still in SSH_HOME" "$([ -f "$ALT/id_test.pub" ] && echo 0 || echo 1)"
check "source is not a link" "$([ -L "$ALT/id_test.pub" ] && echo 1 || echo 0)"
check "source keeps mode 644" "$(is "$(mode_of "$ALT/id_test.pub")x" "644x")"

echo "private keys are never read, moved or exported"
check "private key still present" "$([ -f "$ALT/id_test" ] && echo 0 || echo 1)"
check "private key unchanged" "$(is "$(cat "$ALT/id_test")" "$PRIV_BEFORE")"
check "private key keeps mode 600" "$(is "$(mode_of "$ALT/id_test")x" "600x")"
EXPORTED="$(cat "$OUTDIR"/*.pub 2>/dev/null)"
check "no private key material exported" "$(lacks "$EXPORTED" 'PRIVATE KEY')"
check "the original comment was scrubbed" "$(lacks "$EXPORTED" 'secret-internal-box')"

echo "release-keys undoes an adopt-keys, restoring mode 644"
# Exactly what the old adopt-keys left: the file moved into the repo with its
# ~/.ssh mode, and a link back.
mkdir -p "$FAKE/ssh"
cp "$ALT/id_test.pub" "$FAKE/ssh/id_test.pub"
chmod 600 "$FAKE/ssh/id_test.pub"
rm -f "$ALT/id_test.pub"
ln -s "$FAKE/ssh/id_test.pub" "$ALT/id_test.pub"
run release-keys
check "release-keys dry run succeeds" "$(is "$RC" 0)" "$(cat "$T/err")"
check "release-keys dry run changes nothing" "$([ -L "$ALT/id_test.pub" ] && [ -f "$FAKE/ssh/id_test.pub" ] && echo 0 || echo 1)"
run release-keys --apply
check "release-keys --apply succeeds" "$(is "$RC" 0)" "$(cat "$T/err")"
check "the link is gone" "$([ -L "$ALT/id_test.pub" ] && echo 1 || echo 0)"
check "a regular file is back" "$([ -f "$ALT/id_test.pub" ] && echo 0 || echo 1)"
check "restored at mode 644" "$(is "$(mode_of "$ALT/id_test.pub")x" "644x")"
check "the repo copy is gone" "$([ -e "$FAKE/ssh/id_test.pub" ] && echo 1 || echo 0)"

echo "release-keys refuses a link whose target is already gone"
ln -s "$FAKE/ssh/vanished.pub" "$ALT/vanished.pub"
run release-keys --apply
check "says it cannot release it" "$(has "$OUT" 'CANNOT release vanished.pub')"
check "gives the ssh-keygen -y recovery" "$(has "$OUT" 'ssh-keygen -y -f')"
check "leaves the broken link alone" "$([ -L "$ALT/vanished.pub" ] && echo 0 || echo 1)"

echo "status reports leftovers and the tracked export location"
ln -s "$FAKE/ssh/id_test.pub" "$ALT/leftover.pub"
cp "$ALT/id_test.pub" "$FAKE/ssh/id_test.pub"
run status
check "status succeeds" "$(is "$RC" 0)" "$(cat "$T/err")"
check "status names the export folder" "$(has "$OUT" 'ssh/pubkeys')"
check "status lists the exported key" "$(has "$OUT" 'tester.box.id_test.pub')"
check "status flags the leftover link" "$(has "$OUT" 'leftover.pub: links into')"
check "status flags the broken leftover" "$(has "$OUT" 'vanished.pub: BROKEN link into')"
check "status points at release-keys" "$(has "$OUT" 'release-keys')"
check "status reports pubkeys tracked" "$(has "$OUT" 'ssh/pubkeys/*.pub tracked')"
check "status reports ssh/*.pub ignored" "$(has "$OUT" 'git: ssh/*.pub ignored')"

echo
echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
