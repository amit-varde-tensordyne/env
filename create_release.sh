#!/usr/bin/env bash
# =============================================================================
# File:        create_release.sh
# Description: Cut an annotated release tag for this repo, with every gate first
# =============================================================================
#
# DESCRIPTION: Tag a release of this repo and publish it on GitHub.
#   The version is still the annotated tag other repos pin. Cutting a release
#   also writes CHANGELOG.md, on its own branch, and opens one pull request
#   titled "Release vX.Y.Z". The script waits until the required checks have
#   finished, merges that pull request, and only then tags the merge commit.
#   A re-run finishes the same pull request instead of opening another.
#
#   Other repos consume a release by pinning this one as a git submodule at
#   the tag. See bin/pin-env-repo.sh and docs/release.md.
#
#   Nothing happens until the repo is releasable: on the default branch, clean,
#   exactly in sync with origin, the secret scan clean, the lint gates clean,
#   and CI green on the commit the release is cut from. Then it asks before the
#   pull request, before the merge, before the tag, before the tag push, and
#   before the GitHub release.
#
#   Untracked .agents/ and skills-lock.json (a local AI Hero install) are set
#   aside for the worktree gate and put back before the release pull request,
#   and also if the run stops earlier. Every other change still has to be
#   committed or set aside by you. The script does not stash.
#
#   Pushing a tag is hard to undo, so the push is the point of no return and
#   the one step -y cannot answer: an unattended run has to say --allow-push.
#   Everything before it is reversible, and a re-run is idempotent - it works
#   out which steps already happened and offers to finish only the rest. The
#   recovery table is in docs/release.md.
#
# OPTIONS:
#   -v, --version TAG   Release this version (1.2.0 or v1.2.0). Default:
#                       worked out from the pull requests in this release, or
#                       first_version when there is no previous release
#       --pr N...       Include these pull requests (1, 2, 3 or 1 2 3).
#                       Default: every pull request merged after the last
#                       merged pull request titled "Release vX.Y.Z". With no
#                       such pull request yet, the ones merged since the last
#                       tag, which is all of them when there is no tag
#   -y, --yes           Accept every default without prompting. Stops before
#                       the push unless --allow-push is given as well
#       --allow-push    Let a -y run push the tag and create the release
#   -n, --dry-run       Run every gate and print what would be done; change
#                       nothing locally and nothing on GitHub
#       --notes-file F  Use these release notes instead of generating them
#       --local-tests   Also run tests/*.sh here. CI is the gate by default:
#                       it ran them on Linux and macOS for this exact commit
#       --skip-ci       Do not require a green CI run for the commit. For a
#                       fork with Actions turned off
#       --wait-ci[=SEC] Wait for a CI run that is queued or still going
#                       instead of refusing. ON by default, for
#                       release.ci_wait_seconds (30 minutes); =SEC overrides
#                       the budget for this run. Waits under -y and -n too.
#                       Refused together with --skip-ci
#       --no-wait-ci    Refuse at once while CI is still going, as a run
#                       before the wait existed did. For a wrapper whose own
#                       timeout is shorter than the budget. Same as
#                       release.ci_wait_seconds: 0
#       --skip-lint     Do not run bash -n and shellcheck. Honest only on a
#                       machine without it (env-install shellcheck)
#       --skip-readme   Do not run `gu readme` over the release range
#       --tag-only      Create and push the tag; no GitHub release
#       --list-gates    Print the gate names and whether each will run
#       --list-config   Print release.yaml as it was parsed, and exit
#   -h, --help          Show this help
#
#   There is no flag that skips the secret scan. This repo is public.
#
# CONFIG:
#   release.yaml beside this script: tag_prefix, first_version,
#   release.workflow, release.ci_wait_seconds, release.ci_poll_seconds,
#   release.draft, release.prerelease, release.notes_from.
#   The repo slug and the release branch come from ENV_REPO and ENV_BRANCH in
#   env.conf, which is this repo's one source of truth for both.
#
# ENVIRONMENT:
#   ENV_REPO, ENV_BRANCH   Override the env.conf values for one run
#   RELEASE_CONF           Path of release.yaml
#
# EXIT CODES:
#   0 - Released, or there was nothing left to do
#   1 - A gate refused, or a step failed
#   2 - Bad usage
#
# USAGE:
#   ./create_release.sh -n                   # every gate, change nothing
#   ./create_release.sh                      # ask at each step
#   ./create_release.sh --version v0.2.0
#   ./create_release.sh -y --allow-push      # unattended
#   ./create_release.sh -h | --help
#
# OTHER:
#   Everything it writes goes in <git-common-dir>/env-release/: the generated
#   notes as notes-<tag>.md, the tag message, and the captured output of the
#   gates. Inside .git on purpose - none of it can be committed by accident,
#   the scan can never see it, and a re-run after a half-finished release
#   finds the same notes instead of asking GitHub again. The presence of
#   notes-<tag>.md is also how a re-run knows THIS machine left a release
#   unfinished.
#
#   Never uses --force, --admin, --no-verify or reset --hard, never deletes a
#   tag, and never moves a tag that is already on origin: per the release
#   skill, "deleting or moving a published tag breaks anyone who has pulled
#   it". A mistake after the push is fixed with the next patch release.
#
# =============================================================================
set -uo pipefail

_REL_SELF="${BASH_SOURCE[0]:-$0}"
if [ ! -f "$_REL_SELF" ]; then
    printf 'ERROR: create_release.sh must be run from a clone (bash path/to/create_release.sh).\n' >&2
    exit 1
fi
_REL_DIR="$(cd "$(dirname "$_REL_SELF")" && pwd)" || exit 1
if [ ! -f "$_REL_DIR/lib/common.bash" ]; then
    printf 'ERROR: %s/lib/common.bash not found. Run this from the env repo.\n' "$_REL_DIR" >&2
    exit 1
fi
# shellcheck source=lib/common.bash
source "$_REL_DIR/lib/common.bash"
# shellcheck source=lib/scan-patterns.bash
source "$_REL_DIR/lib/scan-patterns.bash"
# shellcheck source=lib/release-conf.bash
source "$_REL_DIR/lib/release-conf.bash"
# shellcheck source=claude/skills/gu-common/release-notes.bash
source "$_REL_DIR/claude/skills/gu-common/release-notes.bash"
# shellcheck source=lib/release-tag.bash
source "$_REL_DIR/lib/release-tag.bash"
# shellcheck source=lib/release-pr.bash
source "$_REL_DIR/lib/release-pr.bash"
handle_help "$@"

# confirm(), ask() and step() read these with no default, and setup_env_main -
# which sets them - is never reached from here.
ASSUME_YES=0
HAVE_TTY=0
if [ -r /dev/tty ] && { : </dev/tty; } 2>/dev/null; then HAVE_TTY=1; fi
STEP_N=0
if [ -t 1 ]; then C_B=$'\033[1m'; C_0=$'\033[0m'; else C_B=""; C_0=""; fi

# bin/env-scan and scripts/shell-files.sh locate the repo from $BU, and the
# user's login shell exports a $BU that may name a different checkout. Pin it
# to this one, the same reason CI sets BU="$PWD".
export BU="$_REL_DIR"
export RELEASE_CONF="${RELEASE_CONF:-$_REL_DIR/release.yaml}"

cd "$_REL_DIR" || die "cannot enter $_REL_DIR"

usage_err() { err "$*"; printf 'Try: ./create_release.sh --help\n' >&2; exit 2; }

# ---- arguments --------------------------------------------------------------
WANT_VERSION=""
ALLOW_PUSH=0
DRY=0
NOTES_IN=""
LOCAL_TESTS=0
TAG_ONLY=0
LIST_GATES=0
LIST_CONFIG=0
SKIP_CI=0
# "" means no flag said: release.ci_wait_seconds decides. The flags resolve to
# a number of seconds once the config is read, so the two cannot disagree.
WAIT_CI=""
SKIP_LINT=0
SKIP_README=0
WANT_PRS=""
PR_NUM=""

while [ $# -gt 0 ]; do
    case "$1" in
        -v|--version)  [ $# -ge 2 ] || usage_err "--version needs a version (1.2.0 or v1.2.0)"; WANT_VERSION="$2"; shift ;;
        --notes-file)  [ $# -ge 2 ] || usage_err "--notes-file needs a path"; NOTES_IN="$2"; shift ;;
        -y|--yes)      ASSUME_YES=1 ;;
        --allow-push)  ALLOW_PUSH=1 ;;
        -n|--dry-run)  DRY=1 ;;
        --local-tests) LOCAL_TESTS=1 ;;
        --skip-ci)     SKIP_CI=1 ;;
        --wait-ci)     WAIT_CI=conf ;;
        --wait-ci=*)   WAIT_CI="${1#--wait-ci=}"
                       case "$WAIT_CI" in
                           ''|*[!0-9]*) usage_err "--wait-ci=SECONDS needs whole seconds, not \"$WAIT_CI\"" ;;
                       esac
                       [ "$WAIT_CI" -ge 1 ] \
                           || usage_err "--wait-ci=SECONDS needs at least 1 second; to not wait at all, pass --no-wait-ci" ;;
        --no-wait-ci)  WAIT_CI=0 ;;
        --skip-lint)   SKIP_LINT=1 ;;
        --skip-readme) SKIP_README=1 ;;
        --pr)
            shift
            [ $# -ge 1 ] || usage_err "--pr needs pull request numbers (1, 2, 3)"
            while [ $# -gt 0 ]; do
                case "$1" in
                    -*) break ;;
                esac
                release_pr_take "$1" || usage_err "--pr needs pull request numbers, not \"$1\""
                shift
            done
            [ -n "$WANT_PRS" ] || usage_err "--pr needs pull request numbers (1, 2, 3)"
            continue
            ;;
        --tag-only)    TAG_ONLY=1 ;;
        --list-gates)  LIST_GATES=1 ;;
        --list-config) LIST_CONFIG=1 ;;
        -h|--help)     show_help "$_REL_SELF"; exit 0 ;;
        *) usage_err "Unknown option: $1" ;;
    esac
    shift
done

# ---- config -----------------------------------------------------------------
if [ "$LIST_CONFIG" -eq 1 ]; then
    printf '%s\n' "$(release_conf_file)"
    release_conf_flat | sed 's/^/  /'
    exit 0
fi

TAG_PREFIX="$(release_conf_require tag_prefix)" || exit 1
FIRST_VERSION="$(release_conf_require first_version)" || exit 1
WORKFLOW="$(release_conf_require release.workflow)" || exit 1
NOTES_FROM="$(release_conf_require release.notes_from)" || exit 1
case "$NOTES_FROM" in pr|commits) ;; *) die "release.notes_from must be pr or commits, not \"$NOTES_FROM\"" ;; esac
CI_WAIT_CONF="$(release_conf_require release.ci_wait_seconds)" || exit 1
CI_POLL="$(release_conf_require release.ci_poll_seconds)" || exit 1
case "$CI_WAIT_CONF" in *[!0-9]*) die "release.ci_wait_seconds must be whole seconds, not \"$CI_WAIT_CONF\"" ;; esac
case "$CI_POLL"      in *[!0-9]*) die "release.ci_poll_seconds must be whole seconds, not \"$CI_POLL\"" ;; esac
[ "$CI_POLL" -ge 1 ] || die "release.ci_poll_seconds must be at least 1; the gate would otherwise ask GitHub in a tight loop"
# A budget shorter than one interval would sleep past its own deadline and
# look like a wait that never happened. 0 is the deliberate "do not wait".
[ "$CI_WAIT_CONF" -eq 0 ] || [ "$CI_WAIT_CONF" -ge "$CI_POLL" ] \
    || die "release.ci_wait_seconds ($CI_WAIT_CONF) must be 0 or at least release.ci_poll_seconds ($CI_POLL)"

# The flags decide over the config, and --skip-ci means there is no run to wait
# for, so asking for both is a contradiction rather than a precedence puzzle.
[ "$SKIP_CI" -eq 0 ] || [ "$WAIT_CI" = 0 ] || [ -z "$WAIT_CI" ] \
    || usage_err "--wait-ci and --skip-ci contradict: one waits for the CI verdict, the other does not ask for it"
case "$WAIT_CI" in
    '' | conf) CI_WAIT="$CI_WAIT_CONF" ;;
    *)         CI_WAIT="$WAIT_CI" ;;
esac
[ "$SKIP_CI" -eq 0 ] || CI_WAIT=0
RELEASE_DRAFT=0;      release_conf_bool release.draft      && RELEASE_DRAFT=1
RELEASE_PRERELEASE=0; release_conf_bool release.prerelease && RELEASE_PRERELEASE=1
case "$FIRST_VERSION" in
    [0-9]*.[0-9]*.[0-9]*) ;;
    *) die "release.yaml first_version must be X.Y.Z, not \"$FIRST_VERSION\"" ;;
esac

SLUG="${ENV_REPO:-$(env_conf_get ENV_REPO "$_REL_DIR/env.conf")}"
[ -n "$SLUG" ] || die "ENV_REPO is not set in $_REL_DIR/env.conf"
CONF_BRANCH="${ENV_BRANCH:-$(env_conf_get ENV_BRANCH "$_REL_DIR/env.conf")}"

# dur_human SECONDS -> "45s", "4m", "1h30m". Only for messages: a wait is
# measured in seconds everywhere it is compared.
dur_human() {
    local t="$1" h m
    if [ "$t" -lt 60 ]; then printf '%ss' "$t"; return; fi
    h=$((t / 3600)); m=$(((t % 3600) / 60))
    if [ "$h" -gt 0 ]; then
        if [ "$m" -gt 0 ]; then printf '%sh%sm' "$h" "$m"; else printf '%sh' "$h"; fi
    else
        printf '%sm' "$m"
    fi
}

# gate_on NAME -> 0 when that gate will run. scan has no off switch.
gate_on() {
    case "$1" in
        scan)   return 0 ;;
        lint)   [ "$SKIP_LINT" -eq 0 ] ;;
        tests)  return 0 ;;
        ci)     [ "$SKIP_CI" -eq 0 ] ;;
        readme) [ "$SKIP_README" -eq 0 ] ;;
        *) die "unknown gate: $1" ;;
    esac
}
GATES="scan lint tests ci readme"

if [ "$LIST_GATES" -eq 1 ]; then
    for g in $GATES; do
        if ! gate_on "$g"; then printf '%-8s skipped\n' "$g"; continue; fi
        # The ci line carries the budget: "run" alone would not say whether
        # this invocation refuses while CI is going or waits half an hour.
        if [ "$g" = ci ] && [ "$CI_WAIT" -gt 0 ]; then
            printf '%-8s run (waits up to %s for a run still going, asking every %s)\n' \
                   "$g" "$(dur_human "$CI_WAIT")" "$(dur_human "$CI_POLL")"
        elif [ "$g" = ci ]; then
            printf '%-8s run (does not wait: --no-wait-ci, or release.ci_wait_seconds is 0)\n' "$g"
        else
            printf '%-8s run\n' "$g"
        fi
    done
    [ "$LOCAL_TESTS" -eq 1 ] && printf '%-8s %s\n' "" "(tests: the whole tests/ suite, --local-tests)" \
                             || printf '%-8s %s\n' "" "(tests: the two lint-gate guards only; --local-tests runs all of tests/)"
    exit 0
fi

# run CMD...: obey --dry-run for anything that changes the world
run() {
    if [ "$DRY" -eq 1 ]; then printf '  [dry-run] %s\n' "$*"; return 0; fi
    "$@"
}

# ---- step 1: preflight ------------------------------------------------------
step "Preflight"
have git || die "git is required."
GH_NEEDED=1
[ "$TAG_ONLY" -eq 1 ] && [ "$SKIP_CI" -eq 1 ] && GH_NEEDED=0
if [ "$GH_NEEDED" -eq 1 ]; then
    have gh || die "the GitHub CLI (gh) is required to read CI and create the release.
       Install it with: env-install gh    (or use --tag-only --skip-ci)"
    gh auth status >/dev/null 2>&1 || die "gh is not logged in. Run: gh auth login   (see /gu-auth)"
fi
git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository: $_REL_DIR"
GIT_DIR_SELF="$(cd "$(git rev-parse --git-dir)" && pwd)" || die "cannot resolve the git dir"
GIT_DIR_COMMON="$(cd "$(git rev-parse --git-common-dir)" && pwd)" || die "cannot resolve the common git dir"

# The default branch, from origin. ENV_BRANCH must agree: a fork whose default
# branch moved would otherwise release from a branch nobody clones.
DEF="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')"
if [ -z "$DEF" ]; then
    DEF="$(git ls-remote --symref origin HEAD 2>/dev/null | awk '/^ref:/ { sub("refs/heads/", "", $2); print $2; exit }')"
fi
[ -n "$DEF" ] || DEF="$CONF_BRANCH"
[ -n "$DEF" ] || die "cannot work out the default branch of origin; set ENV_BRANCH in env.conf"
if [ -n "$CONF_BRANCH" ] && [ "$CONF_BRANCH" != "$DEF" ]; then
    die "env.conf says ENV_BRANCH=$CONF_BRANCH but origin's default branch is $DEF.
       Releasing from one while the repo is cloned from the other would ship a
       version nobody gets. Fix env.conf, or pass ENV_BRANCH=$DEF for this run."
fi
info "$SLUG, releasing from $DEF"
[ "$DRY" -eq 1 ] && info_bold "Dry run: nothing will be tagged, pushed or published."

NOTES_DIR="$GIT_DIR_COMMON/env-release"
mkdir -p "$NOTES_DIR" || die "cannot create $NOTES_DIR"
# Restores a skill install set aside for the worktree gate, including when a
# gate refuses or the run is interrupted. release_pr_flow restores earlier too.
trap 'release_pr_restore_aside' EXIT

# ---- tag facts --------------------------------------------------------------
# normalize_version X -> X.Y.Z with no prefix, or empty when it is not a version
normalize_version() {
    release_tag_strip "$TAG_PREFIX" "$1"
}

local_tag_sha()  { git rev-parse -q --verify "refs/tags/$1^{commit}" 2>/dev/null || true; }
local_tag_type() { git cat-file -t "refs/tags/$1" 2>/dev/null || true; }
# remote_tag_sha TAG -> the commit that tag points at on origin, or empty.
# An annotated tag also shows a peeled "^{}" line, which is the commit.
remote_tag_sha() {
    git ls-remote --tags origin "refs/tags/$1" "refs/tags/$1^{}" 2>/dev/null | release_tag_peel "$1"
}
release_exists() {
    [ "$GH_NEEDED" -eq 1 ] || return 1
    gh release view "$1" --repo "$SLUG" >/dev/null 2>&1
}

# ---- step 2: resume check ---------------------------------------------------
# All the state is in git and on GitHub; there is no state file to go stale.
# A release that stopped half-way leaves one of two traces, and this finds it
# so a plain re-run finishes the job instead of starting a second one.
step "Checking for an unfinished release"
RESUME=""        # "" | push | release
TAG=""
VERSION=""

# What counts as evidence that a run of THIS script stopped half-way: the notes
# it wrote under <git-common-dir>/env-release. Without that, a tag on origin
# with no GitHub release is just a tag somebody made - a --tag-only release, or
# one from before this script existed - and treating it as unfinished would
# publish a release nobody asked for. So the auto path only looks at tags this
# machine has notes for; naming one with --version says so explicitly instead.
unfinished_candidates() {
    local f t
    { for f in "$NOTES_DIR"/notes-*.md; do
          [ -f "$f" ] || continue
          t="${f##*/notes-}"
          printf '%s\n' "${t%.md}"
      done; } \
    | release_tag_select "$TAG_PREFIX" desc
}

consider_tag() {
    local t="$1" lsha rsha
    lsha="$(local_tag_sha "$t")"
    rsha="$(remote_tag_sha "$t")"
    [ -n "$lsha$rsha" ] || return 1
    if [ -n "$lsha" ] && [ -n "$rsha" ] && [ "$lsha" != "$rsha" ]; then
        die "tag $t is $(printf '%.7s' "$lsha") here but $(printf '%.7s' "$rsha") on origin.
       A published tag is never moved: anyone who pulled it would get a
       different release under the same name. Drop the local one and take
       origin's, then release the next version:
         git tag -d $t && git fetch --tags origin"
    fi
    if [ -n "$rsha" ]; then
        if release_exists "$t"; then return 1; fi      # finished
        TAG="$t"; RESUME="release"; return 0
    fi
    # local only
    if [ "$(local_tag_type "$t")" != tag ]; then
        die "local tag $t is lightweight, so it carries no notes and no author.
       Remove it and let this script make the annotated one: git tag -d $t"
    fi
    TAG="$t"; RESUME="push"; return 0
}

if [ -n "$WANT_VERSION" ]; then
    VERSION="$(normalize_version "$WANT_VERSION")" \
        || usage_err "--version must be X.Y.Z or ${TAG_PREFIX}X.Y.Z, not \"$WANT_VERSION\""
    consider_tag "$TAG_PREFIX$VERSION" || true
    if [ -z "$RESUME" ]; then
        want_tag="$TAG_PREFIX$VERSION"
        want_rsha="$(remote_tag_sha "$want_tag")"
        if [ -n "$want_rsha" ] && release_exists "$want_tag"; then
            ok "$want_tag is already released: $(gh release view "$want_tag" --repo "$SLUG" --json url --jq .url 2>/dev/null)"
            exit 0
        fi
        # A release whose tag is on neither side means the tag was deleted
        # under it. Creating one to match would quietly re-point a published
        # release at a new commit, so this is a question for a person.
        if [ -z "$want_rsha" ] && release_exists "$want_tag"; then
            die "$SLUG has a release for $want_tag but no such tag on origin.
       Something deleted the tag. This script will not make one to fit an
       existing release: delete the release if it was a mistake
       (gh release delete $want_tag), or release the next version."
        fi
    fi
else
    for t in $(unfinished_candidates); do
        consider_tag "$t" && break
    done
fi
release_pr_note_unfinished

case "$RESUME" in
    pr)
        VERSION="$(normalize_version "$TAG")"
        warn "PR #$PR_NUM is open for $TAG: a previous run stopped before the merge."
        info "It waits for the checks and merges that pull request. It does not open another."
        ;;
    merged)
        VERSION="$(normalize_version "$TAG")"
        warn "$TAG was merged but not tagged: a previous run stopped before the tag."
        info "The gates run again, then it tags the merge commit."
        ;;
    push)
        VERSION="$(normalize_version "$TAG")"
        warn "$TAG exists here but not on origin: a previous run stopped before the push."
        info "The gates run again, then it resumes at the push. To abandon it instead: git tag -d $TAG"
        ;;
    release)
        VERSION="$(normalize_version "$TAG")"
        warn "$TAG is on origin but has no GitHub release: a previous run stopped before publishing."
        info "Only the release step runs; the tag is left exactly as it is."
        ;;
    *) ok "no unfinished release" ;;
esac

# ---- gates ------------------------------------------------------------------
GATE_FAILS=""
gate_fail() { err "$2"; GATE_FAILS="$GATE_FAILS $1"; }

# Untracked .agents/ and skills-lock.json are the local AI Hero install, not
# part of the commit being tagged. Move them under $NOTES_DIR (inside .git)
# so the worktree gate does not see them. A tracked path is left where it is.
# release_pr_restore_aside puts them back.
aside_local_skills() {
    local p dest dir
    dir="$NOTES_DIR/aside"
    mkdir -p "$dir" || die "cannot create $dir"
    for p in .agents skills-lock.json; do
        [ -e "$p" ] || continue
        if git ls-files --error-unmatch -- "$p" >/dev/null 2>&1; then
            continue
        fi
        dest="$dir/$p"
        if [ -e "$dest" ]; then
            die "cannot set $p aside: $dest already exists.
       Nothing was tagged. Move it back yourself, or remove it, then re-run."
        fi
        mv -- "$p" "$dest" || die "cannot move $p aside to $dest"
    done
}

gate_worktree() {
    local cur sha_local sha_remote dirty op
    cur="$(git rev-parse --abbrev-ref HEAD)"
    [ "$cur" = "$DEF" ] || { gate_fail worktree "a release is cut from $DEF; you are on $cur. Switch with: gu br --switch $DEF"; return; }
    dirty="$(git status --porcelain)"
    if [ -n "$dirty" ]; then
        gate_fail worktree "the working tree is not clean, so the tag would not describe what is on origin:
$(printf '%s\n' "$dirty" | head -10 | sed 's/^/       /')
       Commit or set aside your own changes first; this never stashes for you."
        return
    fi
    for op in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG; do
        [ -e "$GIT_DIR_SELF/$op" ] && { gate_fail worktree "a $op is in progress; finish or abort it first"; return; }
    done
    git fetch --quiet --tags --prune origin \
        || { gate_fail worktree "cannot fetch from origin (network, or a sandbox that blocks it?)"; return; }
    sha_local="$(git rev-parse HEAD)"
    sha_remote="$(git rev-parse "refs/remotes/origin/$DEF" 2>/dev/null)"
    [ -n "$sha_remote" ] || { gate_fail worktree "origin/$DEF is unknown here; run: git fetch origin"; return; }
    if [ "$sha_local" != "$sha_remote" ]; then
        gate_fail worktree "$DEF here is not origin/$DEF ($(printf '%.7s' "$sha_local") vs $(printf '%.7s' "$sha_remote")).
       behind $(git rev-list --count "HEAD..refs/remotes/origin/$DEF"), ahead $(git rev-list --count "refs/remotes/origin/$DEF..HEAD").
       A tag must name a commit everyone else can fetch. Run: gu update"
        return
    fi
    SHA="$sha_local"
    ok "$DEF is clean and exactly origin/$DEF at $(printf '%.7s' "$SHA")"
}

gate_scan() {
    # No off switch: this repo is public, and the scan is what keeps it
    # publishable. CI runs the same scanner on the same commit.
    if bash "$_REL_DIR/bin/env-scan" >"$NOTES_DIR/scan.out" 2>&1; then
        ok "env-scan is clean"
    else
        gate_fail scan "env-scan found something that must not be published:
$(sed 's/^/       /' "$NOTES_DIR/scan.out")
       Fix it, or mark a false positive with an env-scan:ignore comment, then commit."
    fi
}

gate_lint() {
    local out
    if ! have shellcheck; then
        gate_fail lint "shellcheck is not installed, so the lint gate cannot run.
       Install it (env-install shellcheck), or pass --skip-lint and rely on CI."
        return
    fi
    # The flags and the file list live in scripts/shell-files.sh. CI calls the
    # same --lint, so the two gates cannot drift.
    if out="$("$_REL_DIR/scripts/shell-files.sh" --lint 2>&1)"; then
        ok "$out"
    else
        printf '%s\n' "$out" >&2
        gate_fail lint "the lint gates failed"
        return
    fi
}

gate_tests() {
    local t rc=0 list
    # These two are fast, read-only and need no HOME, and they are the guards
    # on the gates above: without them a lint gate can go green while checking
    # nothing. The rest build throwaway HOMEs and are what CI is for.
    list="$_REL_DIR/tests/check-helper-drift.sh $_REL_DIR/tests/test-shell-files.sh"
    if [ "$LOCAL_TESTS" -eq 1 ]; then
        list="$(find "$_REL_DIR/tests" -maxdepth 1 -name '*.sh' -type f | sort | tr '\n' ' ')"
    fi
    for t in $list; do
        [ -f "$t" ] || continue
        if "$t" >"$NOTES_DIR/test.out" 2>&1; then
            ok "$(basename "$t")"
        else
            err "$(basename "$t") failed:"
            # The failing check FIRST, and never truncated. A tail alone hid
            # the one line that mattered when this gate fired in CI: the
            # developer got "a test failed" with twenty passing checks under
            # it, and the failing check scrolled off the top. awk, not head,
            # so the producer is never left writing into a closed pipe.
            grep -nE 'FAIL|FAILED' "$NOTES_DIR/test.out" \
                | awk 'NR <= 10' | sed 's/^/       /' >&2
            # The tail stays: it carries the tally, and a test that dies
            # without printing a FAIL line at all leaves nothing above.
            tail -20 "$NOTES_DIR/test.out" | sed 's/^/       /' >&2
            rc=1
        fi
    done
    [ "$rc" -eq 0 ] || gate_fail tests "a test failed; fix it before tagging"
}

# ci_probe -> one line, "STATE<TAB>DETAIL<TAB>URL<TAB>RUN-ID<TAB>NOTE", from a
# single look at GitHub. STATE is the only thing gate_ci branches on:
#   green    a completed, successful run for this exact commit
#   red      a completed run that concluded anything else (DETAIL)
#   pending  a run that is queued or going (DETAIL), or a check suite for the
#            commit that has not finished while the run index catches up
#   lagging  CI has finished for the commit, but no run for it is listed yet
#   none     GitHub has never seen CI for this commit
# NOTE is a line for the reader when the commit has more than one run, or "-".
# Split out of gate_ci so the waiting loop asks the same question every time
# and there is one place where a GitHub answer becomes a state.
ci_probe() {
    local rows status conclusion url runid suites done_n all_n
    local tab green_row pend_row red_row descs n note
    # The run is found WITHOUT --branch, and the branch is matched in jq
    # instead. GitHub's branch filter is served from an index that LAGS: minutes
    # after two merges landed on main, `gh run list --branch main` and the REST
    # call behind it both still ended at the run before them, while the
    # unfiltered listing had all three. A gate that cannot see the newest run
    # refuses every release cut promptly after a merge -- and it refused with
    # "push the commit and wait for it" about a commit that was already pushed
    # and already tested, which is the one answer it must never give. --limit is
    # generous for the same reason: the run has to be in the page we ask for.
    rows="$(gh run list --repo "$SLUG" --limit 100 \
                --json workflowName,headSha,headBranch,status,conclusion,url,databaseId \
                --jq ".[] | select(.workflowName == \"$WORKFLOW\" and .headSha == \"$SHA\" and .headBranch == \"$DEF\") | [.status, (if ((.conclusion // \"\") == \"\") then \"-\" else .conclusion end), .url, .databaseId] | @tsv" 2>/dev/null)"
    if [ -n "$rows" ]; then
        # "-" for a field GitHub leaves empty, and NO empty field in anything
        # this function prints, because TAB is IFS whitespace: `read` with
        # IFS=TAB collapses a run of tabs into one delimiter, so an empty field
        # does not arrive empty -- it shifts every field after it along. That
        # is what dropped the run URL out of "the run is in_progress. Wait for
        # it:" for a run still going, whose conclusion is empty: url was read
        # from the field after the gap and came out blank.
        # A commit can have SEVERAL runs of one workflow: a re-run, or a
        # workflow_dispatch on top of the run the push made. Taking the newest
        # row was wrong -- a cancelled dispatch fired after a green push run
        # masked it, and the gate refused a commit the suite had passed. The
        # question this gate asks is "has THIS commit passed CI", so a green
        # run answers it whatever landed afterwards: same commit, same tree,
        # and the suite already said yes. Order of preference, and the rows
        # arrive newest first: green, then one still going (worth waiting for),
        # then red. Nothing is hidden -- NOTE names every run when there is
        # more than one, so a green verdict next to a cancelled re-run is on
        # screen rather than quietly dropped.
        tab="$(printf '\t')"
        green_row=""; pend_row=""; red_row=""; descs=""; n=0
        while IFS="$tab" read -r status conclusion url runid; do
            [ -n "$status" ] || continue
            n=$((n + 1))
            if [ "$status" != completed ]; then
                descs="$descs, $status"
                [ -n "$pend_row" ] || pend_row="$(printf 'pending\t%s\t%s\t%s' "$status" "$url" "$runid")"
            elif [ "$conclusion" = success ]; then
                descs="$descs, success"
                [ -n "$green_row" ] || green_row="$(printf 'green\t%s\t%s\t%s' "$conclusion" "$url" "$runid")"
            else
                descs="$descs, $conclusion"
                [ -n "$red_row" ] || red_row="$(printf 'red\t%s\t%s\t%s' "$conclusion" "$url" "$runid")"
            fi
        done <<EOF_ROWS
$rows
EOF_ROWS
        note="-"
        [ "$n" -gt 1 ] && note="$n \"$WORKFLOW\" runs for this commit, newest first: ${descs#, }"
        printf '%s\t%s\n' "${green_row:-${pend_row:-$red_row}}" "$note"
        return
    fi
    # Do not claim there is no CI until the commit itself has been asked.
    # Check suites are keyed to the commit rather than listed per branch, so
    # they answer while the run index is still catching up. "CI has not run",
    # "CI is running and I cannot see the run yet" and "CI ran and I cannot see
    # it yet" need different answers from the developer: one means push, the
    # other two mean wait. That is why BOTH counts come back: a suite that has
    # not finished is a commit whose CI is under way, and the old count of
    # completed suites alone could not tell it from a commit CI never saw.
    suites="$(gh api "repos/$SLUG/commits/$SHA/check-suites" \
                  --jq '[([.check_suites[] | select(.status == "completed")] | length), (.check_suites | length)] | @tsv' 2>/dev/null)"
    IFS="$(printf '\t')" read -r done_n all_n <<EOF_SUITES
$(printf '%s\n' "$suites" | head -1)
EOF_SUITES
    case "$done_n" in ''|*[!0-9]*) done_n=0 ;; esac
    case "$all_n"  in ''|*[!0-9]*) all_n=0 ;; esac
    if [ "$all_n" -gt "$done_n" ]; then
        printf 'pending\tnot in the run list yet\t-\t-\t-\n'
    elif [ "$done_n" -gt 0 ]; then
        printf 'lagging\tfinished, but not in the run list yet\t-\t-\t-\n'
    else
        printf 'none\t-\t-\t-\t-\n'
    fi
}

# gate_ci -> ok, or gate_fail. It waits out a run that has not finished, for at
# most $CI_WAIT seconds, because CI is the one gate a developer cannot fix and
# can only outlast: this repo's runs take about twenty minutes. It NEVER waits
# on a verdict. A red run, and a commit CI has never seen, are refused on the
# first look exactly as they were before the wait existed, so the wait cannot
# turn a red commit into a tag; --skip-ci is still the only way past the gate.
gate_ci() {
    local probe state detail url runid note nap left
    local waited=0 last_seen="" last_report=0 last_note=""
    while :; do
        probe="$(ci_probe)"
        IFS="$(printf '\t')" read -r state detail url runid note <<EOF_PROBE
$probe
EOF_PROBE
        # ci_probe writes "-" where it has nothing, so that no field it prints
        # is empty; see the comment there for why an empty one cannot survive.
        [ "$url" = - ] && url=""
        [ "$runid" = - ] && runid=""
        # Said once per distinct value: during a wait this would otherwise
        # repeat every poll, and the whole point of it is to be read.
        if [ "$note" != - ] && [ "$note" != "$last_note" ]; then
            info "$note"
            last_note="$note"
        fi
        case "$state" in
            green)
                [ "$waited" -gt 0 ] && info "the run finished after a $(dur_human "$waited") wait"
                ok "$WORKFLOW is green for $(printf '%.7s' "$SHA"): $url"
                return
                ;;
            red)
                gate_fail ci "the \"$WORKFLOW\" run for this commit concluded $detail: $url${runid:+
       The failing jobs: gh run view $runid --repo $SLUG --log-failed}"
                return
                ;;
            none)
                # Only a FIRST look may say CI has never seen this commit. Once
                # the wait has started, a run that drops out of the listing is
                # the lagging index ci_probe describes, not an unpushed commit:
                # refusing here would contradict the probe that just saw it.
                if [ "$waited" -eq 0 ]; then
                    gate_fail ci "no \"$WORKFLOW\" run for $(printf '%.7s' "$SHA") on $DEF.
       CI is the test gate: it runs the suite on Linux and macOS for the exact
       commit being tagged. Push the commit and wait for it, or pass --skip-ci."
                    return
                fi
                state=lagging
                detail="not in the run list yet"
                ;;
        esac

        # pending or lagging: unfinished, so nothing but time can change the
        # answer. With no budget this is where the gate used to stop, and the
        # two messages below are the ones it stopped with.
        if [ "$CI_WAIT" -eq 0 ]; then
            # No URL means the state came from the commit's check suites rather
            # than from a listed run, so there is nothing to point the reader at
            # and "wait for it: <nothing>" would be the wrong message.
            if [ "$state" = lagging ] || [ -z "$url" ]; then
                gate_fail ci "$(printf '%.7s' "$SHA") has a check suite, but no \"$WORKFLOW\" run
       for it came back in the run list -- GitHub's run index is behind. Give it
       a minute and run this again; do not reach for --skip-ci for this."
            else
                gate_fail ci "the \"$WORKFLOW\" run for this commit is $detail. Wait for it: $url"
            fi
            return
        fi

        if [ "$waited" -ge "$CI_WAIT" ]; then
            gate_fail ci "the \"$WORKFLOW\" run for this commit is still $detail after waiting $(dur_human "$waited"): ${url:-no run URL yet}
       Nothing was created, and nothing is half-done: run this again when CI is
       green.${runid:+
       Watch it: gh run watch $runid --repo $SLUG}
       A longer wait is release.ci_wait_seconds, or --wait-ci=SECONDS."
            return
        fi

        # One line per state change, and otherwise one a minute: a half-hour
        # wait must never look like a hung script, and must not scroll either.
        left=$((CI_WAIT - waited))
        if [ "$state$detail" != "$last_seen" ] || [ $((waited - last_report)) -ge 60 ]; then
            info "waiting for $WORKFLOW: $detail ($(dur_human "$waited") waited, $(dur_human "$left") left)${url:+ $url}"
            last_seen="$state$detail"
            last_report="$waited"
        fi

        nap="$CI_POLL"
        [ "$nap" -gt "$left" ] && nap="$left"
        sleep "$nap"
        waited=$((waited + nap))
    done
}

# The README rule in claude/skills/gu-common/CONVENTIONS.md: any change landing
# on the default branch runs `gu readme` first. Advisory here, never a refusal:
# the range below is everything the notes describe, and a docs heuristic must
# not be able to block a release.
gate_readme() {
    local range out findings
    if [ ! -x "$_REL_DIR/bin/gu" ]; then
        warn "bin/gu is not executable here, so the README check was skipped"
        return
    fi
    if [ -z "$LAST_TAG" ]; then
        info "readme: first release, no previous tag to diff from (skipped)"
        return
    fi
    range="$LAST_TAG..refs/remotes/origin/$DEF"
    out="$(bash "$_REL_DIR/bin/gu" readme "$range" 2>&1)"
    findings="$(printf '%s\n' "$out" | grep -E '^(MISSING|STALE|BROKEN):' || true)"
    if [ -z "$findings" ]; then
        ok "gu readme is clean over $range"
        return
    fi
    warn "gu readme has findings over $range:"
    printf '%s\n' "$findings" | sed 's/^/       /' >&2
    if ! confirm "Continue the release with these README findings?" N; then
        die "stopped so the docs can be fixed first. Nothing was created."
    fi
}

# ---- step 3-8: run the gates ------------------------------------------------
SHA=""
LAST_TAG=""
RANGE_END="refs/remotes/origin/$DEF"
if [ "$RESUME" = release ]; then
    step "Gates"
    info "skipped: $TAG is already on origin, so there is nothing left to gate"
    SHA="$(remote_tag_sha "$TAG")"
    # Only needed if the notes have to be rebuilt (someone cleared .git, or the
    # tag was pushed from another machine): they must then cover what the tag
    # describes, not everything merged up to the current tip.
    git fetch --quiet --tags origin 2>/dev/null || true
    LAST_TAG="$(git describe --tags --abbrev=0 "refs/tags/$TAG^" 2>/dev/null || true)"
    RANGE_END="refs/tags/$TAG"
else
    if [ "$RESUME" = pr ]; then
        git checkout "$DEF" || die "cannot switch back to $DEF to resume PR #$PR_NUM"
    fi
    aside_local_skills
    step "Worktree"
    gate_worktree
    [ -n "$SHA" ] || die "the worktree gate refused; nothing was created.${GATE_FAILS:+ (failed:${GATE_FAILS})}"
    LAST_TAG="$(git describe --tags --abbrev=0 "refs/remotes/origin/$DEF" 2>/dev/null || true)"
    info "last release: ${LAST_TAG:-none}"

    step "Secret and PII scan"
    gate_scan
    step "Shell syntax and shellcheck"
    if gate_on lint; then gate_lint; else warn "lint gate skipped (--skip-lint)"; fi
    step "Gate guards"
    gate_tests
    step "CI on the commit being tagged"
    if gate_on ci; then
        gate_ci
    else
        warn "CI gate skipped (--skip-ci): $(printf '%.7s' "$SHA") on $DEF goes out without a green run."
    fi

    if [ -n "$GATE_FAILS" ]; then
        die "the gates refused:${GATE_FAILS}. Nothing was created. Fix them and run this again."
    fi

    step "README and docs"
    if gate_on readme; then gate_readme; else warn "README check skipped (--skip-readme)"; fi
fi

# ---- step 9: version --------------------------------------------------------
# merged_rows -> one "number|title|labels" row per merged pull request since the
# last tag, falling back to commit subjects when gh cannot answer. Same shape
# the bump and notes blocks below expect.
merged_rows() {
    local since rows subjects range
    range="$RANGE_END"
    [ -n "$LAST_TAG" ] && range="$LAST_TAG..$RANGE_END"
    subjects="$(git log --format='%s' --no-merges "$range" 2>/dev/null)"
    if [ "$NOTES_FROM" = pr ] && [ "$GH_NEEDED" -eq 1 ]; then
        since=""
        [ -n "$LAST_TAG" ] && since="merged:>=$(git log -1 --format=%cs "$LAST_TAG" 2>/dev/null)"
        rows="$(gh pr list --repo "$SLUG" --state merged --base "$DEF" --limit 200 \
                    ${since:+--search "$since"} --json number,title,labels,mergedAt \
                    --jq '.[] | "\(.number)|\(.title)|\([.labels[].name]|join(","))|\(.mergedAt // "")"' 2>/dev/null)"
        [ -n "$rows" ] && { printf '%s\n' "$rows"; return 0; }
        warn "gh listed no merged pull requests; falling back to commit subjects"
    fi
    printf '%s\n' "$subjects" | sed 's/^/-|/; s/$/|/'
}

# next_version ROWS -> the version the rows imply, from the last tag.
# The bump, the first release, and the prefix all live in release-notes.bash,
# which `gu release` sources too.
next_version() {
    local prs="$1" out
    out="$(release_notes_next "$LAST_TAG" "$TAG_PREFIX" "$FIRST_VERSION" "$prs")" \
        || die "the last tag $LAST_TAG is not ${TAG_PREFIX}X.Y.Z, so the next version cannot be worked out. Pass --version."
    printf '%s' "$out"
}

ROWS=""
if [ -z "$RESUME" ]; then
    step "Version"
    release_pr_prepare
    if [ -z "$LAST_TAG" ] && [ -n "$LAST_RELEASE_VERSION" ]; then
        LAST_TAG="${TAG_PREFIX}${LAST_RELEASE_VERSION}"
    fi
    if [ -z "$(printf '%s\n' "$ROWS" | grep '[^|[:space:]]')" ]; then
        ok "nothing has merged since ${LAST_TAG:-the start}; there is nothing to release"
        exit 0
    fi
    if [ -n "$WANT_VERSION" ]; then
        info "version $VERSION (you asked for it)"
    else
        set -- $(next_version "$ROWS")
        VERSION="$1"; shift
        info "version $VERSION ($*), from ${LAST_TAG:-no previous tag}"
    fi
    TAG="$TAG_PREFIX$VERSION"

    # Never go backwards, and never reuse a tag.
    [ -z "$(local_tag_sha "$TAG")" ]  || die "tag $TAG already exists here. Pass a different --version, or remove it: git tag -d $TAG"
    [ -z "$(remote_tag_sha "$TAG")" ] || die "tag $TAG already exists on origin. Release the next version instead."
    if [ -n "$LAST_TAG" ]; then
        local_newer="$(printf '%s\n%s\n' "$(normalize_version "$LAST_TAG")" "$VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
        [ "$local_newer" = "$VERSION" ] && [ "$VERSION" != "$(normalize_version "$LAST_TAG")" ] \
            || die "$VERSION is not newer than the last release $LAST_TAG."
    fi
    if ! confirm "Release $SLUG $TAG from $(printf '%.7s' "$SHA")?" Y; then
        ok "stopped. Nothing was created."
        exit 0
    fi
fi

# ---- step 10: notes ---------------------------------------------------------
NOTES="$NOTES_DIR/notes-$TAG.md"
MSG="$NOTES_DIR/msg-$TAG.txt"

write_notes() {
    release_notes_render "$1"
}

# The notes are public the moment the release is. Check them against the same
# blocklist and email patterns bin/env-scan uses, rather than a second idea of
# what must not be published.
notes_sanity() {
    local f="$1" hits pat
    pat="$(blocklist_pattern "$_REL_DIR" 2>/dev/null || true)"
    hits=""
    [ -n "$pat" ] && hits="$(grep -nEi -- "$pat" "$f" 2>/dev/null || true)"
    hits="$hits$(grep -nE -- "$EMAIL_RE" "$f" 2>/dev/null || true)"
    [ -n "$(printf '%s' "$hits" | tr -d '[:space:]')" ] || return 0
    warn "the notes match your blocklist or carry an email address, and a release is public:"
    printf '%s\n' "$hits" | sed 's/^/       /' >&2
    confirm "Publish these notes anyway?" N || die "stopped. The notes are at $f; edit them and re-run with --notes-file \"$f\"."
}

step "Release notes"
if [ -n "$NOTES_IN" ]; then
    [ -f "$NOTES_IN" ] || die "--notes-file $NOTES_IN does not exist"
    grep -q '[^[:space:]]' "$NOTES_IN" || die "--notes-file $NOTES_IN is empty"
    cp "$NOTES_IN" "$NOTES" || die "cannot copy $NOTES_IN to $NOTES"
    info "using $NOTES_IN"
elif [ -s "$NOTES" ] && [ -n "$RESUME" ]; then
    info "reusing the notes from the interrupted run: $NOTES"
else
    [ -n "$ROWS" ] || ROWS="$(merged_rows)"
    write_notes "$ROWS" > "$NOTES" || die "cannot write $NOTES"
    grep -q '[^[:space:]]' "$NOTES" || die "the generated notes are empty; write them yourself and pass --notes-file"
    info "written to $NOTES"
fi
printf '\n%s\n' "-------- $TAG --------"
cat "$NOTES"
printf '%s\n\n' "----------------------"
notes_sanity "$NOTES"
{ printf '%s %s\n\n' "$SLUG" "$TAG"; cat "$NOTES"; } > "$MSG" || die "cannot write $MSG"

# ---- step 10b: the release pull request ------------------------------------
# The changelog commit cannot land on the default branch except through a
# pull request. The tag is cut from the merge commit, so this happens first.
case "$RESUME" in
    ""|pr)
        step "Release pull request"
        release_pr_flow
        ;;
esac

# ---- step 11: tag -----------------------------------------------------------
if [ "$RESUME" != release ]; then
    step "Tag"
    if [ -n "$(local_tag_sha "$TAG")" ]; then
        info "$TAG already exists here at $(printf '%.7s' "$(local_tag_sha "$TAG")")"
        [ "$(local_tag_sha "$TAG")" = "$SHA" ] \
            || die "$TAG is at $(printf '%.7s' "$(local_tag_sha "$TAG")") but $DEF is at $(printf '%.7s' "$SHA").
       This script does not move a tag. Either release the next version, or
       drop the local tag and start over: git tag -d $TAG"
    else
        if ! confirm "Create the annotated tag $TAG at $(printf '%.7s' "$SHA")? (undo with: git tag -d $TAG)" Y; then
            if [ -n "$PR_NUM" ]; then
                ok "stopped before the tag. PR #$PR_NUM is already merged."
            else
                ok "stopped. Nothing was created."
            fi
            exit 0
        fi
        run git tag -a "$TAG" -F "$MSG" "$SHA" || die "could not create the tag $TAG"
        [ "$DRY" -eq 1 ] || ok "created $TAG locally. The tag has not been pushed."
    fi
fi

# ---- step 12: push ----------------------------------------------------------
if [ -z "$(remote_tag_sha "$TAG")" ]; then
    step "Push the tag"
    # confirm_danger never answers itself: -y and a missing terminal both mean
    # no. That is the property this step wants, because a pushed tag cannot be
    # taken back - so an unattended run has to say --allow-push.
    if [ "$DRY" -eq 1 ]; then
        printf '  [dry-run] git push origin refs/tags/%s\n' "$TAG"
    elif [ "$ALLOW_PUSH" -eq 1 ]; then
        info "pushing $TAG (--allow-push)"
        git push origin "refs/tags/$TAG" || die "could not push $TAG. The local tag is still here; re-run to try again."
        ok "pushed $TAG"
    elif confirm_danger \
            "  About to push $TAG to $SLUG. This is the point of no return:" \
            "  a pushed tag is what other repos pin, so it is never moved or" \
            "  deleted afterwards - a mistake is fixed with the next release."; then
        git push origin "refs/tags/$TAG" || die "could not push $TAG. The local tag is still here; re-run to try again."
        ok "pushed $TAG"
    else
        warn "not pushed. $TAG exists here only."
        info "Finish it later with:   ./create_release.sh --version $TAG"
        info "Or abandon it with:     git tag -d $TAG"
        exit 0
    fi
else
    step "Push the tag"
    ok "$TAG is already on origin"
fi

# ---- step 13: the GitHub release -------------------------------------------
if [ "$TAG_ONLY" -eq 1 ]; then
    step "Done"
    ok "$TAG is tagged and pushed (--tag-only, so no GitHub release)"
    setup_log "RELEASE $SLUG $TAG $(printf '%.7s' "$SHA") tag-only"
    exit 0
fi

step "GitHub release"
if release_exists "$TAG"; then
    ok "the release for $TAG already exists: $(gh release view "$TAG" --repo "$SLUG" --json url --jq .url 2>/dev/null)"
else
    GH_ARGS=(release create "$TAG" --repo "$SLUG" --verify-tag --title "$TAG" --notes-file "$NOTES")
    [ "$RELEASE_DRAFT" -eq 1 ]      && GH_ARGS+=(--draft)
    [ "$RELEASE_PRERELEASE" -eq 1 ] && GH_ARGS+=(--prerelease)
    if confirm "Create the GitHub release for $TAG?$( [ "$RELEASE_DRAFT" -eq 1 ] && printf ' (as a draft)')" Y; then
        if [ "$DRY" -eq 1 ]; then
            printf '  [dry-run] gh %s\n' "${GH_ARGS[*]}"
        else
            gh "${GH_ARGS[@]}" || die "the tag $TAG is pushed, but the release was not created.
       Nothing is lost: re-run ./create_release.sh and it will create only the
       release, or do it by hand:
         gh ${GH_ARGS[*]}"
            ok "released $TAG"
        fi
    else
        warn "the release was not created, but $TAG is on origin."
        info "Finish it later with: ./create_release.sh --version $TAG"
        exit 0
    fi
fi

# ---- step 14: done ----------------------------------------------------------
step "Done"
if [ "$DRY" -eq 1 ]; then
    ok "dry run finished. Nothing was tagged, pushed or published."
    exit 0
fi
setup_log "RELEASE $SLUG $TAG $(printf '%.7s' "$SHA")"
ok "$SLUG $TAG is tagged, pushed and released"
printf '\n%s\n' "Other repos pin this release with:"
printf '  cd <that repo> && pin-env-repo.sh add --release %s --commit\n' "$TAG"
printf '  pin-env-repo.sh verify            # the audit, for their CI\n'
printf '\nSee docs/release.md.\n'
