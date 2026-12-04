#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/scripts/export-ssh-pub.sh
# Description: Copy ONLY public keys from ~/.ssh into the repo's ssh/pubkeys/
# -----------------------------------------------------------------------------
# Each key becomes ssh/pubkeys/<user>.<host>.<label>.pub:
#
#   <user>   your login name ($USER, or --user)
#   <host>   the short hostname (hostname -s, or --host)
#   <label>  the source file's basename  (~/.ssh/id_rsa.pub -> id_rsa)
#
# so ~/.ssh/id_rsa.pub on host mbp for user amit lands at
# ssh/pubkeys/amit.mbp.id_rsa.pub. The name says which machine holds the
# matching private key, which the old <label>-<alg> names did not.
#
# The comment INSIDE each file is replaced by that same stem, so an original
# "user@host" comment never reaches the repo (see docs/privacy.md).
#
# Private keys are never read, never written and never referenced.
#
# These files are tracked by git, but this script never stages or commits
# anything: publishing a key is a deliberate act, done by opening a pull
# request that contains it.
#
# Usage:
#   ./scripts/export-ssh-pub.sh [options] [name.pub ...]
#
#   name.pub ...   export only these keys (a bare name is looked up in ~/.ssh,
#                  an absolute path is used as given). Default: every *.pub
#                  in ~/.ssh
#
# Options:
#   --user U       value for the <user> field (default: $USER)
#   --host H       value for the <host> field (default: hostname -s)
#   -n, --dry-run  report what would be written, write nothing
#   -h, --help     show this help
#
# Environment: SSH_PUB_USER, SSH_PUB_HOST (defaults for the two fields),
#              SSH_PUB_HOME (the directory to read, default ~/.ssh)
#
# Every field is sanitized the same way: lowercased, anything outside
# [a-z0-9_-] becomes '-', repeats collapse, leading and trailing '-' go. '.' is
# included in that, so the three fields can always be split apart again.
#
# Exit: 0 every key handled (including "nothing to export"), 1 a key failed,
#       2 the command line was wrong. A key that is not a recognised public
#       key is skipped with a message and is not a failure. Nothing is written
#       for a key that fails, and re-running is safe: a key whose stored bytes
#       already match is reported "unchanged" and left alone.
# -----------------------------------------------------------------------------
set -u
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

OUT="$ROOT/ssh/pubkeys"
SSH_HOME="${SSH_PUB_HOME:-$HOME/.ssh}"
USER_FIELD="${SSH_PUB_USER:-${USER:-}}"
HOST_FIELD="${SSH_PUB_HOST:-}"
DRY=0
names=()

usage() {
    sed -n '/^# Usage:/,/^# Exit:/p' "$0" | sed -e 's/^# \{0,1\}//' -e '$d'
}

# sanitize FIELD: lowercase, non [a-z0-9_-] to '-', collapse and trim '-'.
sanitize() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9_-]/-/g' -e 's/--*/-/g' -e 's/^-*//' -e 's/-*$//'
}

# default_host: the short hostname, however this machine spells it.
default_host() {
    local h=""
    h="$(hostname -s 2>/dev/null)" || h=""
    [ -n "$h" ] || h="${HOSTNAME:-}"
    [ -n "$h" ] || h="$(uname -n 2>/dev/null)" || h=""
    printf '%s' "${h%%.*}"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --user)     shift; [ $# -gt 0 ] || { echo "--user needs a value" >&2; exit 2; }; USER_FIELD="$1" ;;
        --user=*)   USER_FIELD="${1#*=}" ;;
        --host)     shift; [ $# -gt 0 ] || { echo "--host needs a value" >&2; exit 2; }; HOST_FIELD="$1" ;;
        --host=*)   HOST_FIELD="${1#*=}" ;;
        -n|--dry-run) DRY=1 ;;
        -h|--help)  usage; exit 0 ;;
        --)         shift; while [ $# -gt 0 ]; do names+=("$1"); shift; done; break ;;
        -*)         echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
        *.pub)      names+=("$1") ;;
        *)          # This used to be an optional label, e.g. "export-ssh-pub.sh amit-varde".
                    # The label is now the key's own basename, so fail loudly rather than
                    # quietly writing <that word>.<host>.<label>.pub.
                    echo "not a key name: $1" >&2
                    echo "The label argument is gone; the <label> field is now the key's own file name." >&2
                    echo "Name keys as <name>.pub, or set the first field with --user." >&2
                    exit 2 ;;
    esac
    shift
done

[ -n "$HOST_FIELD" ] || HOST_FIELD="$(default_host)"
U="$(sanitize "$USER_FIELD")"
H="$(sanitize "$HOST_FIELD")"
[ -n "$U" ] || { echo "empty <user> field; pass --user" >&2; exit 2; }
[ -n "$H" ] || { echo "empty <host> field; pass --host" >&2; exit 2; }

# Named keys must exist; a glob that matches nothing is not an error.
explicit=0
srcs=()
if [ "${#names[@]}" -gt 0 ]; then
    explicit=1
    for n in "${names[@]}"; do
        case "$n" in /*) srcs+=("$n") ;; *) srcs+=("$SSH_HOME/$n") ;; esac
    done
else
    for f in "$SSH_HOME"/*.pub; do [ -e "$f" ] && srcs+=("$f"); done
fi

fail=0
n=0
for pub in "${srcs[@]:-}"; do
    [ -n "$pub" ] || continue
    if [ ! -f "$pub" ]; then
        if [ "$explicit" -eq 1 ]; then echo "no such public key: $pub" >&2; fail=1; fi
        continue
    fi
    first="$(head -1 "$pub")"
    case "$first" in
        ssh-ed25519\ *|ssh-rsa\ *|ecdsa-sha2-*\ *|sk-ssh-ed25519@openssh.com\ *|sk-ecdsa-sha2-*\ *) ;;
        *) echo "skip (not a recognised public key): $pub"; continue ;;
    esac
    type="$(printf '%s' "$first" | awk '{print $1}')"
    blob="$(printf '%s' "$first" | awk '{print $2}')"
    if [ -z "$type" ] || [ -z "$blob" ]; then
        echo "skip (not a recognised public key): $pub"; continue
    fi
    label="$(sanitize "$(basename "$pub" .pub)")"
    if [ -z "$label" ]; then
        echo "cannot name $pub: its file name is empty once sanitized" >&2; fail=1; continue
    fi
    stem="$U.$H.$label"
    dst="$OUT/$stem.pub"
    line="$type $blob $stem"

    state=exported
    if [ -f "$dst" ]; then
        if [ "$(cat "$dst")" = "$line" ]; then state=unchanged; else state=updated; fi
    fi

    if [ "$DRY" -eq 1 ]; then
        echo "[dry-run] $state ssh/pubkeys/$stem.pub   <- $pub"
        n=$((n + 1))
        continue
    fi

    if [ "$state" = unchanged ]; then
        echo "unchanged ssh/pubkeys/$stem.pub"
        n=$((n + 1))
        continue
    fi

    mkdir -p "$OUT" || { echo "cannot create $OUT" >&2; fail=1; continue; }
    # A rotated key overwrites its file: git holds the previous bytes, so the
    # pull request diff is the backup. A .bak- file here would be committed.
    if ! printf '%s\n' "$line" > "$dst"; then
        echo "cannot write $dst" >&2; fail=1; continue
    fi
    chmod 644 "$dst"
    n=$((n + 1))
    echo "$state ssh/pubkeys/$stem.pub   <- $pub   fingerprint: $(ssh-keygen -lf "$dst" 2>/dev/null | awk '{print $2}')"
done

[ "$n" -gt 0 ] || echo "no public keys found in $SSH_HOME"
echo "Private keys are never read by this script."
[ "$DRY" -eq 1 ] || echo "Nothing was staged or committed: publish a key by opening a pull request that adds it."
[ "$fail" -eq 0 ]
