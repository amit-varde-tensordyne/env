#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-export-ssh-pub.sh
# Description: scripts/export-ssh-pub.sh names, scrubs and never leaks. No network.
# -----------------------------------------------------------------------------
# The bug this guards: exported public keys used to live in two places with two
# naming schemes (.ssh/keys/<label>-<alg>.pub and the git-ignored ssh/*.pub), so
# a key could be exported and still never reach ~/.ssh/authorized_keys. There is
# now one destination, ssh/pubkeys/<user>.<host>.<label>.pub, and the name says
# which machine holds the matching private key.
#
# The script resolves its output directory from its own location, so this runs it
# from a throwaway copy of the repo with HOME pointed at a temp directory.
# Nothing outside that directory is read or written.
#
# Usage: tests/test-export-ssh-pub.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The scripts under test resolve the repo from $BU. env.sh exports BU into every
# configured shell, so without this a developer running the tests from their own
# shell would silently test a DIFFERENT checkout. Pin it.
export BU="$REPO"

command -v ssh-keygen >/dev/null 2>&1 || { echo "ssh-keygen is required" >&2; exit 1; }

# TMPDIR ends with a slash on macOS, which would put "//" inside every path built
# from it, and the script prints the paths it was given.
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/export-ssh-pub-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
[ -n "$T" ] && [ -d "$T" ] || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT

# A copy of just enough repo for scripts/lib.sh to resolve ROOT to it.
FAKE="$T/repo"
mkdir -p "$FAKE/scripts" "$FAKE/lib"
cp "$REPO/scripts/export-ssh-pub.sh" "$FAKE/scripts/export-ssh-pub.sh"
cp "$REPO/scripts/lib.sh" "$FAKE/scripts/lib.sh"
cp "$REPO/lib/scan-patterns.bash" "$FAKE/lib/scan-patterns.bash"
S="$FAKE/scripts/export-ssh-pub.sh"
OUTDIR="$FAKE/ssh/pubkeys"

export HOME="$T/home"
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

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
fp() { ssh-keygen -lf "$1" 2>/dev/null | awk '{print $2}'; }

# The comment carries a host name on purpose: the scrub is what keeps it out.
ssh-keygen -q -t ed25519 -N '' -C 'user@a-private-host.internal' -f "$HOME/.ssh/id_ed25519" </dev/null
ED="$HOME/.ssh/id_ed25519.pub"

echo "a key is exported under <user>.<host>.<label>"
run --user amit --host mbp
check "exit status is 0" "$RC"
D="$OUTDIR/amit.mbp.id_ed25519.pub"
check "wrote ssh/pubkeys/amit.mbp.id_ed25519.pub" "$([ -f "$D" ] && echo 0 || echo 1)"
check "reported it as exported" "$(has "$OUT" "exported ssh/pubkeys/amit.mbp.id_ed25519.pub")"
check "the label is the source file name" "$(is "$(awk '{print $3}' "$D")" "amit.mbp.id_ed25519")"
check "the key blob is unchanged" "$(is "$(awk '{print $2}' "$D")" "$(awk '{print $2}' "$ED")")"
check "the fingerprint survives" "$(is "$(fp "$D")" "$(fp "$ED")")"
check "mode is 644" "$(is "$(ls -l "$D" | cut -c2-10)" "rw-r--r--")"

echo
echo "the original comment never reaches the repo"
check "the private host name is scrubbed" "$(lacks "$(cat "$D")" "a-private-host")"
check "no user@host comment survives" "$(lacks "$(cat "$D")" "user@a-private-host")"

echo
echo "private keys are neither read nor written"
check "no private key in the output directory" "$(lacks "$(cat "$OUTDIR"/* 2>/dev/null)" "PRIVATE KEY")"
check "only .pub files were written" "$(is "$(find "$OUTDIR" -type f ! -name '*.pub' | wc -l | tr -d ' ')" "0")"
check "the source private key is untouched" "$([ -f "$HOME/.ssh/id_ed25519" ] && echo 0 || echo 1)"
check "the script says so" "$(has "$OUT" "Private keys are never read")"

echo
echo "nothing is staged or committed"
check "it says publishing is a separate step" "$(has "$OUT" "Nothing was staged or committed")"

echo
echo "re-running is idempotent"
run --user amit --host mbp
check "the second run reports unchanged" "$(has "$OUT" "unchanged ssh/pubkeys/amit.mbp.id_ed25519.pub")"
check "it is not reported as exported again" "$(lacks "$OUT" "exported ssh/pubkeys/amit.mbp.id_ed25519.pub")"

echo
echo "fields are sanitized, so the three can always be split again"
run --user 'Amit' --host 'Amits MacBook.Air'
check "lowercased, spaces and dots become dashes" \
  "$([ -f "$OUTDIR/amit.amits-macbook-air.id_ed25519.pub" ] && echo 0 || echo 1)"
run --user '  ' --host mbp
check "an empty user field is refused" "$([ "$RC" -eq 2 ] && echo 0 || echo 1)"
check "and says which field" "$(has "$(cat "$T/err")" "empty <user> field")"

echo
echo "a file that is not a public key is skipped, not failed"
echo 'just some notes' > "$HOME/.ssh/notes.pub"
run --user amit --host mbp
check "exit status is still 0" "$RC"
check "it says what it skipped" "$(has "$OUT" "skip (not a recognised public key)")"
check "no file was written for it" "$([ ! -f "$OUTDIR/amit.mbp.notes.pub" ] && echo 0 || echo 1)"
rm -f "$HOME/.ssh/notes.pub"

echo
echo "a rotated key overwrites its file"
before="$(awk '{print $2}' "$OUTDIR/amit.mbp.id_ed25519.pub")"
rm -f "$HOME/.ssh/id_ed25519" "$ED"
ssh-keygen -q -t ed25519 -N '' -C 'user@a-private-host.internal' -f "$HOME/.ssh/id_ed25519" </dev/null
run --user amit --host mbp
check "it is reported as updated" "$(has "$OUT" "updated ssh/pubkeys/amit.mbp.id_ed25519.pub")"
check "the stored blob changed" "$([ "$(awk '{print $2}' "$OUTDIR/amit.mbp.id_ed25519.pub")" != "$before" ] && echo 0 || echo 1)"
check "no .bak- file was left behind" "$(is "$(find "$OUTDIR" -name '*.bak*' | wc -l | tr -d ' ')" "0")"

echo
echo "named keys, and keys that are not there"
ssh-keygen -q -t rsa -b 2048 -N '' -C '' -f "$HOME/.ssh/id_rsa" </dev/null
run --user amit --host mbp id_rsa.pub
check "exported only the named key" "$([ -f "$OUTDIR/amit.mbp.id_rsa.pub" ] && echo 0 || echo 1)"
check "it mentioned one key" "$(is "$(printf '%s\n' "$OUT" | grep -c '^exported ')" "1")"
run --user amit --host mbp absent.pub
check "a missing named key fails" "$([ "$RC" -eq 1 ] && echo 0 || echo 1)"
check "and names the file" "$(has "$(cat "$T/err")" "no such public key")"

echo
echo "the old label argument fails loudly"
run amit-varde
check "a bare non-.pub word is refused" "$([ "$RC" -eq 2 ] && echo 0 || echo 1)"
check "the message explains the change" "$(has "$(cat "$T/err")" "The label argument is gone")"
check "nothing was written under that name" \
  "$(is "$(find "$OUTDIR" -name 'amit-varde.*' | wc -l | tr -d ' ')" "0")"

echo
echo "--dry-run writes nothing"
run --user dry --host box --dry-run
check "exit status is 0" "$RC"
check "it reports what it would do" "$(has "$OUT" "[dry-run]")"
check "no file appeared" "$([ ! -f "$OUTDIR/dry.box.id_ed25519.pub" ] && echo 0 || echo 1)"

echo
echo "an empty key directory is not a failure"
mkdir -p "$T/empty"
RC=0; OUT="$(SSH_PUB_HOME="$T/empty" bash "$S" --user amit --host mbp 2>"$T/err")" || RC=$?
check "exit status is 0" "$RC"
check "it says there was nothing to export" "$(has "$OUT" "no public keys found")"

echo
echo "passed: $pass   failed: $fail"
[ "$fail" -eq 0 ]
