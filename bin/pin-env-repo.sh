#!/usr/bin/env bash
# =============================================================================
# File:        bin/pin-env-repo.sh
# =============================================================================
#
# DESCRIPTION: Pin this env repo into another repo, at an exact release tag.
#   Run it from inside the OTHER repo - the one that wants a fixed version of
#   this environment. It keeps env as a git submodule parked on an annotated
#   release tag, so the consumer repo records one commit and nobody's
#   `git submodule update --remote` can move it.
#
#   There is no pin file, on purpose. Git already records the pin in two places
#   that cannot disagree with reality: .gitmodules holds the path and url, and
#   the committed tree holds the gitlink (mode 160000). A third copy holding
#   the tag NAME could drift from the gitlink, and then `verify` would be
#   checking a file against itself instead of auditing the pin. The tag name is
#   derived instead - from the submodule when it is checked out, and from the
#   remote when it is not.
#
#   It never pushes and never commits unless asked: it stages the gitlink and
#   prints the commit to make. Nothing here needs the GitHub CLI; releases are
#   read as tags with `git ls-remote`, so a consumer needs nothing but git.
#
# ARGUMENTS:
#   status   (default)  What is pinned, and how it compares to the releases
#   add                 Add env as a submodule at a release tag
#   list                The releases available, with the pinned one marked
#   move                Move the pin to another release
#   verify               Audit the pin; exit 1 on any FAIL. For a consumer's CI
#
# OPTIONS:
#   -C DIR              Act on the repo at DIR (default: the repo holding $PWD)
#       --path NAME     Submodule path inside that repo (default: the one
#                       already pointing at this repo, else pin.path in
#                       release.yaml)
#       --release TAG   The release to pin to, as the tag (v1.2.0)
#       --latest        The newest release, by version order
#       --url URL       Clone url for `add` (default: built from ENV_REPO)
#       --commit        Also commit the staged gitlink, after asking
#       --fetch         Let `status` read the remote for the release list
#       --allow-untagged
#                       `verify`: a pin that is not a release tag is a warning
#                       rather than a FAIL. For a repo deliberately pinning a
#                       commit, which is outside the contract this checks
#   -q, --quiet         `verify`: print findings only
#   -n, --dry-run       Print what would change; change nothing
#   -y, --yes           Accept every prompt
#   -h, --help          Show this help
#
# ENVIRONMENT:
#   ENV_REPO     owner/name of this environment's repo. Default: env.conf
#                beside this script's checkout. An environment variable wins
#   RELEASE_CONF Path of release.yaml (default: beside this script's checkout)
#
# EXIT CODES:
#   0 - Done, or `verify` found nothing wrong
#   1 - A refusal, a failed step, or a `verify` FAIL
#   2 - Bad usage
#
# USAGE:
#   cd ~/work/my-repo
#   pin-env-repo.sh add --latest --commit    # pin env at the newest release
#   pin-env-repo.sh                          # what is pinned here
#   pin-env-repo.sh list --fetch
#   pin-env-repo.sh move --release v0.2.0
#   pin-env-repo.sh verify                   # in CI: exit 1 if the pin is off
#
#   With no env installed, the same commands work through the submodule
#   itself, which is the state a colleague who only cloned your repo is in:
#
#   bash env/bin/pin-env-repo.sh verify
#
# OTHER:
#   $BU is NOT used to find the repo to act on, unlike every other bin/
#   command here. $BU is a login-shell variable that may name a different env
#   checkout; this script resolves its own location for the library it needs,
#   and takes the repo to act on from $PWD or -C. That is what lets it run
#   from inside a consumer repo, or straight out of the submodule.
#
# =============================================================================
set -uo pipefail

_PIN_SELF="${BASH_SOURCE[0]:-$0}"
_PIN_SELF="$(realpath "$_PIN_SELF" 2>/dev/null || printf '%s' "$_PIN_SELF")"
ENV_DIR="$(cd "$(dirname "$_PIN_SELF")/.." && pwd)" || { printf 'ERROR: cannot locate the env checkout holding this script\n' >&2; exit 1; }
[ -f "$ENV_DIR/lib/common.bash" ] || { printf 'ERROR: %s/lib/common.bash not found; run this from an env checkout\n' "$ENV_DIR" >&2; exit 1; }
# shellcheck source=../lib/common.bash
source "$ENV_DIR/lib/common.bash"
# shellcheck source=../lib/release-conf.bash
source "$ENV_DIR/lib/release-conf.bash"
handle_help "$@"

# confirm() and ask() read these with no default, and setup_env_main - which
# sets them - is never reached from here.
ASSUME_YES=0
HAVE_TTY=0
if [ -r /dev/tty ] && { : </dev/tty; } 2>/dev/null; then HAVE_TTY=1; fi

export RELEASE_CONF="${RELEASE_CONF:-$ENV_DIR/release.yaml}"

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
WORK_TMP="$(mktemp -d "$TMP_BASE/pin-env-repo.XXXXXX")" || die "cannot create a temp dir"
trap 'rm -rf "$WORK_TMP"' EXIT

usage_err() { err "$*"; printf 'Try: %s --help\n' "$(basename "$_PIN_SELF")" >&2; exit 2; }

# ---- arguments --------------------------------------------------------------
CMD=""
DIR="$PWD"
SUB_PATH=""
WANT_TAG=""
WANT_LATEST=0
CLONE_URL=""
DO_COMMIT=0
DO_FETCH=0
ALLOW_UNTAGGED=0
QUIET=0
DRY=0

while [ $# -gt 0 ]; do
    case "$1" in
        status|add|list|move|verify)
            [ -z "$CMD" ] || usage_err "only one command at a time (got $CMD and $1)"
            CMD="$1" ;;
        -C)              [ $# -ge 2 ] || usage_err "-C needs a directory"; DIR="$2"; shift ;;
        --path)          [ $# -ge 2 ] || usage_err "--path needs a name"; SUB_PATH="$2"; shift ;;
        --release)       [ $# -ge 2 ] || usage_err "--release needs a tag"; WANT_TAG="$2"; shift ;;
        --url)           [ $# -ge 2 ] || usage_err "--url needs a url"; CLONE_URL="$2"; shift ;;
        --latest)        WANT_LATEST=1 ;;
        --commit)        DO_COMMIT=1 ;;
        --fetch)         DO_FETCH=1 ;;
        --allow-untagged) ALLOW_UNTAGGED=1 ;;
        -q|--quiet)      QUIET=1 ;;
        -n|--dry-run)    DRY=1 ;;
        -y|--yes)        ASSUME_YES=1 ;;
        -h|--help)       show_help "$_PIN_SELF"; exit 0 ;;
        *) usage_err "Unknown option: $1" ;;
    esac
    shift
done
[ -n "$CMD" ] || CMD="status"
[ "$WANT_LATEST" -eq 0 ] || [ -z "$WANT_TAG" ] || usage_err "--release and --latest are two answers to one question"

# ---- the two repos ----------------------------------------------------------
ENV_SLUG="${ENV_REPO:-$(env_conf_get ENV_REPO "$ENV_DIR/env.conf")}"
[ -n "$ENV_SLUG" ] || die "ENV_REPO is not set in $ENV_DIR/env.conf"
DEFAULT_URL="https://github.com/$ENV_SLUG.git"

[ -d "$DIR" ] || die "no such directory: $DIR"
SUPER="$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null)" \
    || die "$DIR is not inside a git repository. Pinning records a gitlink, so the repo doing the pinning has to be one."

# Refuse to act on the env submodule itself: `pin-env-repo.sh` run from inside
# env would otherwise try to pin env into env. The same call bin/env-doctor
# makes to recognise a submodule, used here to recognise the wrong cwd.
ENCLOSING="$(git -C "$SUPER" rev-parse --show-superproject-working-tree 2>/dev/null)"
if [ -n "$ENCLOSING" ]; then
    this_url="$(git -C "$SUPER" remote get-url origin 2>/dev/null || true)"
    case "$this_url" in
        *"$ENV_SLUG"*)
            die "this is the env submodule of $ENCLOSING, not a repo that can pin it.
       Run it from there instead: $(basename "$_PIN_SELF") -C \"$ENCLOSING\" $CMD" ;;
    esac
fi

GITMODULES="$SUPER/.gitmodules"

# gm_paths -> every submodule path in .gitmodules whose url names this env repo
gm_paths() {
    [ -f "$GITMODULES" ] || return 0
    git config -f "$GITMODULES" --get-regexp '^submodule\..*\.url$' 2>/dev/null \
        | while read -r key url; do
            case "$url" in
                *"$ENV_SLUG"*|*"$ENV_SLUG".git) ;;
                *) continue ;;
            esac
            key="${key#submodule.}"
            printf '%s\n' "${key%.url}"
          done
}

# Resolve the submodule path: what was asked for, else the one already pinned,
# else the default from release.yaml. Several candidates is a question for the
# user, not a guess.
resolve_path() {
    if [ -n "$SUB_PATH" ]; then printf '%s' "$SUB_PATH"; return 0; fi
    local found n
    found="$(gm_paths)"
    n="$(printf '%s\n' "$found" | grep -c '[^[:space:]]')"
    if [ "$n" -gt 1 ]; then
        die "this repo pins $ENV_SLUG at more than one path; name one with --path:
$(printf '%s\n' "$found" | sed 's/^/       /')"
    fi
    if [ "$n" -eq 1 ]; then printf '%s' "$(printf '%s\n' "$found" | grep '[^[:space:]]')"; return 0; fi
    release_conf_require pin.path
}
PIN_PATH="$(resolve_path)" || exit 1
FULL_PATH="$SUPER/$PIN_PATH"

# recorded_url -> the url .gitmodules has for this path, or empty
recorded_url() {
    [ -f "$GITMODULES" ] || return 0
    git config -f "$GITMODULES" --get "submodule.$PIN_PATH.url" 2>/dev/null || true
}

pin_url() {
    local u
    [ -n "$CLONE_URL" ] && { printf '%s' "$CLONE_URL"; return 0; }
    u="$(recorded_url)"
    [ -n "$u" ] && { printf '%s' "$u"; return 0; }
    printf '%s' "$DEFAULT_URL"
}

# ---- the pin ----------------------------------------------------------------
# The committed tree is the pin. The index is only what is about to become one,
# which is the state `add` and `move` leave behind, so both are reported and
# never confused: PIN_SRC says which one PIN_SHA came from.
PIN_SHA=""
PIN_SRC="none"
read_pin() {
    local line
    PIN_SHA=""; PIN_SRC="none"
    if git -C "$SUPER" rev-parse --verify -q HEAD >/dev/null 2>&1; then
        line="$(git -C "$SUPER" ls-tree HEAD -- "$PIN_PATH" 2>/dev/null)"
        case "$line" in
            160000\ commit\ *) PIN_SHA="$(printf '%s' "$line" | awk '{print $3}')"; PIN_SRC="committed"; return 0 ;;
        esac
    fi
    line="$(git -C "$SUPER" ls-files -s -- "$PIN_PATH" 2>/dev/null)"
    case "$line" in
        160000\ *) PIN_SHA="$(printf '%s' "$line" | awk '{print $2}')"; PIN_SRC="staged" ;;
    esac
}

sub_initialized() { [ -n "$(git -C "$SUPER" config --get "submodule.$PIN_PATH.url" 2>/dev/null)" ] && [ -e "$FULL_PATH/.git" ]; }

# ---- releases, read as tags -------------------------------------------------
# One ls-remote per run, cached: it is the only thing here that touches the
# network, and `verify` must not need it at all when the submodule is present.
REMOTE_TAGS=""
remote_tags() {
    local f="$WORK_TMP/ls-remote"
    if [ -z "$REMOTE_TAGS" ]; then
        git ls-remote --tags "$(pin_url)" > "$f" 2>"$WORK_TMP/ls-remote.err" \
            || die "cannot read the tags of $(pin_url)
$(sed 's/^/       /' "$WORK_TMP/ls-remote.err")"
        REMOTE_TAGS="$f"
    fi
    cat "$REMOTE_TAGS"
}

# release_tags -> every release tag on the remote, oldest version first.
# An annotated tag shows up twice in ls-remote (refs/tags/X and refs/tags/X^{});
# the plain line is the tag, the ^{} line is the commit it points at.
release_tags() {
    local prefix; prefix="$(release_conf_require tag_prefix)" || exit 1
    remote_tags | awk -v p="refs/tags/$prefix" '
        $2 ~ /\^\{\}$/ { next }
        index($2, p) == 1 { print substr($2, length("refs/tags/") + 1) }' \
    | sed "s/^$prefix//" \
    | awk -F. 'NF == 3 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/' \
    | sort -t. -k1,1n -k2,2n -k3,3n \
    | sed "s/^/$prefix/"
}

latest_release() { release_tags | tail -1; }

# remote_tag_commit TAG -> the commit that tag points at, annotated or not
remote_tag_commit() {
    remote_tags | awk -v t="refs/tags/$1" '
        $2 == t "^{}" { peeled = $1 }
        $2 == t       { plain  = $1 }
        END { print (peeled != "" ? peeled : plain) }'
}

# remote_tag_annotated TAG -> 0 when the remote has a peeled line for it, which
# only an annotated (or signed) tag has
remote_tag_annotated() {
    remote_tags | awk -v t="refs/tags/$1^{}" '$2 == t { found = 1 } END { exit !found }'
}

# tag_of_sha SHA -> the release tag whose commit is SHA, or empty.
# Local first, so the common case needs no network; the remote is consulted
# only when the local refs do not know the tag (a stale or absent submodule).
tag_of_sha() {
    local sha="$1" t
    if sub_initialized; then
        t="$(git -C "$FULL_PATH" describe --tags --exact-match "$sha" 2>/dev/null || true)"
        [ -n "$t" ] && { printf '%s' "$t"; return 0; }
    fi
    for t in $(release_tags); do
        if [ "$(remote_tag_commit "$t")" = "$sha" ]; then printf '%s' "$t"; return 0; fi
    done
    return 0
}

# tag_is_annotated TAG -> 0 when annotated. Local when we can, remote otherwise.
tag_is_annotated() {
    local t="$1"
    if sub_initialized && git -C "$FULL_PATH" rev-parse -q --verify "refs/tags/$t" >/dev/null 2>&1; then
        [ "$(git -C "$FULL_PATH" cat-file -t "refs/tags/$t" 2>/dev/null)" = tag ]
        return
    fi
    remote_tag_annotated "$t"
}

# The tag this run is about, from --release or --latest
chosen_tag() {
    if [ -n "$WANT_TAG" ]; then printf '%s' "$WANT_TAG"; return 0; fi
    if [ "$WANT_LATEST" -eq 1 ]; then
        local t; t="$(latest_release)"
        [ -n "$t" ] || die "$ENV_SLUG has no release tags yet; cut one with create_release.sh"
        printf '%s' "$t"
        return 0
    fi
    return 1
}

run() {
    if [ "$DRY" -eq 1 ]; then printf '  [dry-run] %s\n' "$*"; return 0; fi
    "$@"
}

kv() { printf '%-14s %s\n' "$1:" "$2"; }

# ---- status -----------------------------------------------------------------
cmd_status() {
    read_pin
    kv superproject "$SUPER"
    kv path "$PIN_PATH"
    kv url "$(pin_url)"
    if [ "$PIN_SRC" = none ]; then
        kv pinned "nothing - $ENV_SLUG is not a submodule at $PIN_PATH"
        info "Pin it with: $(basename "$_PIN_SELF") add --latest"
        return 0
    fi
    kv pinned-sha "$(printf '%.7s' "$PIN_SHA") ($PIN_SRC)"
    local tag; tag="$(tag_of_sha "$PIN_SHA")"
    kv pinned-tag "${tag:-not a release tag}"
    if sub_initialized; then
        kv initialized yes
        kv worktree-sha "$(printf '%.7s' "$(git -C "$FULL_PATH" rev-parse HEAD 2>/dev/null || echo unknown)")"
        if [ -n "$(git -C "$FULL_PATH" status --porcelain 2>/dev/null)" ]; then kv dirty yes; else kv dirty no; fi
    else
        kv initialized "no (git submodule update --init -- $PIN_PATH)"
    fi
    if [ "$DO_FETCH" -eq 1 ]; then
        local latest n
        latest="$(latest_release)"
        kv latest "${latest:-none}"
        if [ -n "$tag" ] && [ -n "$latest" ]; then
            n="$(release_tags | awk -v t="$tag" 'seen { c++ } $0 == t { seen = 1 } END { print c + 0 }')"
            kv behind "$n release(s)"
        fi
    else
        kv latest "not checked (pass --fetch)"
    fi
}

# ---- list -------------------------------------------------------------------
cmd_list() {
    read_pin
    local tag all
    tag="$(tag_of_sha "${PIN_SHA:-}")"
    all="$(release_tags)"
    [ -n "$all" ] || { info "$ENV_SLUG has no release tags yet."; return 0; }
    printf '%s\n' "$all" | while read -r t; do
        if [ "$t" = "$tag" ]; then printf '* %s (pinned here)\n' "$t"; else printf '  %s\n' "$t"; fi
    done
}

# ---- add --------------------------------------------------------------------
cmd_add() {
    local tag url
    tag="$(chosen_tag)" || usage_err "add needs --release TAG or --latest"
    url="$(pin_url)"

    read_pin
    [ "$PIN_SRC" = none ] || die "$PIN_PATH is already pinned ($PIN_SRC at $(printf '%.7s' "$PIN_SHA")). Use: $(basename "$_PIN_SELF") move --release $tag"
    [ -z "$(recorded_url)" ] || die ".gitmodules already has submodule.$PIN_PATH; use move, or pick another --path"
    [ ! -e "$FULL_PATH" ] || die "$FULL_PATH already exists; move it aside or pick another --path"
    [ -z "$(git -C "$SUPER" diff --cached --name-only -- "$PIN_PATH" .gitmodules 2>/dev/null)" ] \
        || die "$PIN_PATH or .gitmodules already has staged changes; commit or reset them first"
    [ -n "$(remote_tag_commit "$tag")" ] || die "$url has no tag $tag. Available: $(release_tags | tr '\n' ' ')"

    info_bold "Pinning $ENV_SLUG at $tag into $SUPER as $PIN_PATH"
    run git -C "$SUPER" submodule add -- "$url" "$PIN_PATH" || die "git submodule add failed"
    run git -C "$FULL_PATH" fetch --quiet --tags origin || die "cannot fetch tags in $PIN_PATH"
    run git -C "$FULL_PATH" checkout --quiet --detach "refs/tags/$tag" || die "cannot check out $tag in $PIN_PATH"
    run git -C "$SUPER" add -- "$PIN_PATH" .gitmodules || die "cannot stage the pin"
    [ "$DRY" -eq 1 ] && return 0

    ok "Staged: $PIN_PATH pinned at $tag"
    finish_commit "Pin $ENV_SLUG at $tag" "$tag"
}

# ---- move -------------------------------------------------------------------
cmd_move() {
    local tag from
    tag="$(chosen_tag)" || usage_err "move needs --release TAG or --latest"
    read_pin
    [ "$PIN_SRC" != none ] || die "$PIN_PATH is not pinned here yet; use: $(basename "$_PIN_SELF") add --release $tag"
    sub_initialized || die "$PIN_PATH is not checked out, so there is nothing to move.
       Initialize it first: git -C \"$SUPER\" submodule update --init -- $PIN_PATH"
    [ -z "$(git -C "$FULL_PATH" status --porcelain 2>/dev/null)" ] \
        || die "$PIN_PATH has local changes. Moving the pin would leave them stranded; commit or clear them yourself first (this never discards work)."
    local unpushed
    unpushed="$(git -C "$FULL_PATH" log --branches --not --remotes --oneline 2>/dev/null | head -5)"
    [ -z "$unpushed" ] || die "$PIN_PATH has commits that are on no remote:
$(printf '%s\n' "$unpushed" | sed 's/^/       /')
       Push them from there first, or they become unreachable when the pin moves."

    from="$(tag_of_sha "$PIN_SHA")"
    [ -n "$(remote_tag_commit "$tag")" ] || die "$(pin_url) has no tag $tag. Available: $(release_tags | tr '\n' ' ')"
    [ "$from" != "$tag" ] || { ok "$PIN_PATH is already pinned at $tag"; return 0; }

    info_bold "Moving $PIN_PATH from ${from:-$(printf '%.7s' "$PIN_SHA")} to $tag"
    run git -C "$FULL_PATH" fetch --quiet --tags origin || die "cannot fetch tags in $PIN_PATH"
    run git -C "$FULL_PATH" checkout --quiet --detach "refs/tags/$tag" || die "cannot check out $tag in $PIN_PATH"
    run git -C "$SUPER" add -- "$PIN_PATH" || die "cannot stage the pin"
    [ "$DRY" -eq 1 ] && return 0

    ok "Staged: $PIN_PATH moved to $tag"
    finish_commit "Move $ENV_SLUG pin to $tag" "$tag"
}

# finish_commit SUBJECT TAG: offer the commit, or print it for the user to make
finish_commit() {
    local subject="$1"
    if [ "$DO_COMMIT" -eq 1 ] && confirm "Commit \"$subject\" in $(basename "$SUPER")?" Y; then
        git -C "$SUPER" commit -q -m "$subject" -- "$PIN_PATH" .gitmodules \
            || die "the pin is staged, but the commit failed; commit it yourself"
        ok "Committed: $subject"
    else
        info "Nothing was committed. To record the pin:"
        printf '  git -C %s commit -m %s\n' "$(printf '%q' "$SUPER")" "$(printf '%q' "$subject")"
    fi
}

# ---- verify -----------------------------------------------------------------
# The audit. Same vocabulary and exit contract as bin/env-doctor: ok / warn /
# FAIL, and exit 1 on any FAIL, so a consumer repo can run it in its own CI.
N_OK=0; N_WARN=0; N_FAIL=0
if [ -t 1 ]; then V_G=$'\033[32m'; V_Y=$'\033[33m'; V_R=$'\033[31m'; V_Z=$'\033[0m'; else V_G=""; V_Y=""; V_R=""; V_Z=""; fi
v_ok()   { N_OK=$((N_OK + 1));     [ "$QUIET" -eq 1 ] || printf '  %sok%s    %s\n' "$V_G" "$V_Z" "$*"; }
v_warn() { N_WARN=$((N_WARN + 1)); printf '  %swarn%s  %s\n' "$V_Y" "$V_Z" "$*"; }
v_fail() { N_FAIL=$((N_FAIL + 1)); printf '  %sFAIL%s  %s\n' "$V_R" "$V_Z" "$*"; }

cmd_verify() {
    [ "$QUIET" -eq 1 ] || printf '%s pinned in %s\n' "$ENV_SLUG" "$SUPER"
    read_pin

    local rec_url
    rec_url="$(recorded_url)"
    if [ -z "$rec_url" ]; then
        v_fail ".gitmodules has no submodule.$PIN_PATH; nothing is pinned at $PIN_PATH"
    else
        case "$rec_url" in
            *"$ENV_SLUG"*) v_ok "$PIN_PATH points at $ENV_SLUG" ;;
            *) v_warn "$PIN_PATH points at $rec_url, which is not $ENV_SLUG" ;;
        esac
    fi

    if [ "$PIN_SRC" = none ]; then
        v_fail "no gitlink recorded for $PIN_PATH, so no version is pinned"
        verify_done; return
    fi
    if [ "$PIN_SRC" = staged ]; then
        v_warn "the pin is staged but not committed; only a commit pins a version for anyone else"
    fi

    local tag
    tag="$(tag_of_sha "$PIN_SHA")"
    if [ -z "$tag" ]; then
        if [ "$ALLOW_UNTAGGED" -eq 1 ]; then
            v_warn "pinned at $(printf '%.7s' "$PIN_SHA"), which is not a release tag (allowed by --allow-untagged)"
        else
            v_fail "pinned at $(printf '%.7s' "$PIN_SHA"), which is not the commit of any release tag.
        A pin is meant to name a release: $(basename "$_PIN_SELF") move --latest, or pass --allow-untagged."
        fi
    else
        v_ok "pinned at release $tag"
        if tag_is_annotated "$tag"; then
            v_ok "$tag is an annotated tag"
        else
            v_fail "$tag is a lightweight tag. A release tag carries its notes and its author; a lightweight one can be moved with no trace."
        fi
    fi

    if sub_initialized; then
        local head
        head="$(git -C "$FULL_PATH" rev-parse HEAD 2>/dev/null)"
        if [ "$head" = "$PIN_SHA" ]; then
            v_ok "the checkout at $PIN_PATH is the pinned commit"
        else
            v_fail "$PIN_PATH is checked out at $(printf '%.7s' "${head:-unknown}") but the pin records $(printf '%.7s' "$PIN_SHA").
        Fix the checkout: git -C \"$SUPER\" submodule update -- $PIN_PATH"
        fi
        if [ -n "$(git -C "$FULL_PATH" status --porcelain 2>/dev/null)" ]; then
            v_warn "$PIN_PATH has local changes, so what is running is not what is pinned"
        fi
    else
        v_ok "$PIN_PATH is not checked out; the pin was verified against the remote"
    fi
    verify_done
}

verify_done() {
    [ "$QUIET" -eq 1 ] || printf '\n%s ok, %s warn, %s FAIL\n' "$N_OK" "$N_WARN" "$N_FAIL"
    [ "$N_FAIL" -eq 0 ]
}

case "$CMD" in
    status) cmd_status ;;
    add)    cmd_add ;;
    list)   cmd_list ;;
    move)   cmd_move ;;
    verify) cmd_verify ;;
    *)      usage_err "Unknown command: $CMD" ;;
esac
