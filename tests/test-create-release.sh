#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-create-release.sh
# Description: create_release.sh refuses what it should, works out the version,
#              and finishes a half-done release instead of starting another.
# -----------------------------------------------------------------------------
# A pushed tag cannot be taken back: other repos pin it (bin/pin-env-repo.sh),
# so the release flow is only as good as the things it refuses. Every refusal
# here is checked twice - that it says so, and that neither the checkout nor
# the remote changed - and the resume paths are checked by actually leaving a
# release half-finished and running the script again.
#
# Origin is a local bare repo, so the pushes and tag pushes are real without
# touching the network, and gh is a fake on PATH that logs every call. The
# fake filters CI runs by workflow and commit the way `gh run list --jq` does,
# so "green, but for a different commit" is a case this can actually test.
#
# Runs in a throwaway HOME. The gates that are slow and already covered
# elsewhere (shellcheck over the whole tree, `gu readme`) are skipped except
# in the one check that is about them.
#
# KNOWN FLAKE, unexplained: on a macos-latest runner this has once reported
# 11 failures - the tail of the version section and most of the resume
# section - on a tree byte-identical to one that passed on the same runner
# image, while ubuntu passed and 19 consecutive local runs passed. Both
# clusters begin with a refusal, so a gate refused rather than the logic
# under test being wrong, and $FAST leaves the scan and the gate-guard tests
# running on every one of ~45 invocations. check() therefore prints the run's
# own output on failure: that output names the gate and the reason, and
# without it a CI-only failure says nothing. Do not "fix" this by skipping
# the tests gate - there is no honest reason for a release to skip its
# guards, and a gate you can turn off is not a gate.
#
# Usage: tests/test-create-release.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2016,SC2034  # check() evals the single-quoted conditions, which read these variables
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/create-release-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

export HOME="$T/home"
export GIT_CONFIG_NOSYSTEM=1
export GIT_TERMINAL_PROMPT=0
export SETUP_ENV_LOG="$T/setup-env.log"
mkdir -p "$HOME"
git config --global user.name  "env tests"
git config --global user.email "tests@env.invalid"   # env-scan:ignore - .invalid is reserved and unroutable
git config --global init.defaultBranch main
git config --global advice.detachedHead false

pass=0
fail=0
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else
    echo "  FAIL $1"; fail=$((fail + 1))
    # A bare FAIL name is not diagnosable. Every condition here reads $out,
    # the captured output of the run under test, and that output is the only
    # record of WHICH gate refused and why - so a failure that reproduces
    # only in CI used to cost a full round trip to learn nothing. Print it.
    if [ -n "${out:-}" ]; then
      echo "       --- the run said (rc=${rc:-n/a}), last 40 lines ---"
      printf '%s\n' "$out" | tail -40 | sed 's/^/       | /'
      echo "       --- end ---"
    fi
  fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# ---- the fake gh ------------------------------------------------------------
# It answers the four things create_release.sh asks of gh, logs every call to
# $T/gh.calls, and reads its answers from files the checks rewrite:
#   $T/gh/runs      workflow<TAB>sha<TAB>status<TAB>conclusion<TAB>url
#   $T/gh/runs.next one scripted transition: after a `run list` is answered it
#                   replaces $T/gh/runs, so a test can say "this run is going,
#                   and green the next time you look" and watch the gate wait
#   $T/gh/prs       number|title|labels    (what `gh pr list --jq` prints)
#   $T/gh/releases  one tag per line
#   $T/gh/fail      non-empty: `release create` fails
mkdir -p "$T/bin" "$T/gh"
: > "$T/gh/runs"; : > "$T/gh/prs"; : > "$T/gh/releases"; : > "$T/gh/fail"; : > "$T/gh/suites"; : > "$T/gh.calls"
cat > "$T/bin/gh" <<'GH_EOF'
#!/usr/bin/env bash
set -uo pipefail
printf '%s\n' "$*" >> "$GH_HOME/../gh.calls"
D="$GH_HOME"
case "${1:-}" in
  auth) exit 0 ;;
  run)
    # Filter the way `--jq 'select(.workflowName == .. and .headSha == ..)'` does
    jq_arg=""
    for a in "$@"; do case "$a" in *workflowName*) jq_arg="$a" ;; esac; done
    wf="$(printf '%s' "$jq_arg"  | sed -n 's/.*workflowName == "\([^"]*\)".*/\1/p')"
    sha="$(printf '%s' "$jq_arg" | sed -n 's/.*headSha == "\([^"]*\)".*/\1/p')"
    # The last column is the run id, which the real `gh` has as databaseId.
    # "-" for an empty conclusion, exactly as the gate's jq asks for it: a run
    # still going has none, and an empty field cannot survive a read whose IFS
    # is TAB. The fake has to be wrong in the same way the real one is not.
    awk -F'\t' -v w="$wf" -v s="$sha" \
        '$1 == w && $2 == s { printf("%s\t%s\t%s\t%s\n", $3, ($4 == "" ? "-" : $4), $5, 90000 + NR) }' "$D/runs"
    # The one scripted transition. It fires AFTER the answer, so the first look
    # sees $D/runs and every later one sees what the test queued.
    [ -f "$D/runs.next" ] && mv -f "$D/runs.next" "$D/runs"
    ;;
  api)
    # Only the one endpoint gate_ci asks for: the check suites of a commit.
    # It exists because `gh run list` is served from an index that lags behind
    # a just-finished run, while this is keyed to the commit. $D/suites holds
    # one status per line, so a test can say "CI has completed for this commit"
    # independently of what $D/runs admits to.
    case "${2:-}" in
      */commits/*/check-suites)
        # Two numbers, completed and total: a suite that has NOT finished is a
        # commit whose CI is under way, which the gate waits out, and the count
        # of completed suites alone could not tell that from a commit CI has
        # never seen, which it refuses at once.
        awk 'BEGIN { d = 0; n = 0 }
             NF { n++; if ($1 == "completed") d++ }
             END { printf("%s\t%s\n", d, n) }' "$D/suites" ;;
      *) exit 1 ;;
    esac
    ;;
  pr)
    pr_num() {
      local a
      for a in "$@"; do
        case "$a" in ''|*[!0-9]*) ;; *) printf '%s' "$a"; return ;; esac
      done
    }
    case "${2:-}" in
      list)
        case " $* " in
          *" --state open "*|*" --state=open "*) cat "$D/open" ;;
          *) cat "$D/prs" ;;
        esac
        ;;
      view)
        case " $* " in
          *statusCheckRollup*)
            if [ -s "$D/checks" ]; then cat "$D/checks"; else
              printf '%s\n' \
                "secret and PII scan	COMPLETED	SUCCESS" \
                "shell syntax and shellcheck	COMPLETED	SUCCESS" \
                "tests (ubuntu-latest)	COMPLETED	SUCCESS" \
                "tests (macos-latest)	COMPLETED	SUCCESS"
            fi
            if [ -f "$D/checks.next" ]; then mv -f "$D/checks.next" "$D/checks"; fi
            ;;
          *)
            n="$(pr_num "$@")"
            [ -n "$n" ] || exit 1
            awk -F'|' -v n="$n" -v d="$D/body" '
              function esc(p,    line, out, nr) {
                out = ""; nr = 0
                while ((getline line < p) > 0) {
                  if (nr++) out = out "\\n"
                  out = out line
                }
                close(p)
                return out
              }
              $1 == n {
                b = esc(d "/" n)
                us = sprintf("%c", 31)
                if (NF >= 5)
                  printf "%s%s%s%s%s%s%s%shttps://example.invalid/pull/%s%s2026-01-02T00:00:00Z%s%s%s%s\n", $1, us, $2, us, $4, us, $5, us, $1, us, us, "", us, b
                else
                  printf "%s%s%s%sMERGED%smain%shttps://example.invalid/pull/%s%s2026-01-02T00:00:00Z%s%s%s%s\n", $1, us, $2, us, us, us, $1, us, us, $3, us, b
                found = 1
                exit
              }
              END { if (!found) exit 1 }
            ' "$D/created" "$D/prs"
            ;;
        esac
        ;;
      create)
        n=1
        [ -s "$D/created" ] && n="$(awk 'END { print NR + 1 }' "$D/created")"
        n=$((100 + n))
        title="Release"; head=""; prev=""
        for a in "$@"; do
          [ "$prev" = "--title" ] && title="$a"
          [ "$prev" = "--head" ] && head="$a"
          prev="$a"
        done
        printf '%s|%s|%s|OPEN|main\n' "$n" "$title" "$head" >> "$D/created"
        printf '%s|%s|%s\n' "$n" "$title" "$head" >> "$D/open"
        printf 'https://example.invalid/pull/%s\n' "$n"
        ;;
      merge)
        n="$(pr_num "$@")"
        origin="${RELEASE_ORIGIN:-}"
        [ -n "$origin" ] || { echo "fake gh: RELEASE_ORIGIN is unset" >&2; exit 1; }
        wt="$(mktemp -d)"
        git clone -q "$origin" "$wt"
        git -C "$wt" checkout -q main
        branch="$(git -C "$wt" for-each-ref --format='%(refname:short)' 'refs/remotes/origin/release/*' | head -1)"
        [ -n "$branch" ] || { echo "fake gh: no release branch on origin" >&2; rm -rf "$wt"; exit 1; }
        GIT_EDITOR=true git -C "$wt" merge -q --no-ff "$branch" -m "Merge pull request #$n"
        git -C "$wt" push -q origin HEAD:main
        sha="$(git -C "$wt" rev-parse HEAD)"
        printf 'ci\t%s\tcompleted\tsuccess\thttps://example.invalid/run/merged\n' "$sha" >> "$D/runs"
        rm -rf "$wt"
        if [ -f "$D/open" ]; then
          awk -F'|' -v n="$n" '$1 != n' "$D/open" > "$D/open.tmp" && mv "$D/open.tmp" "$D/open"
        fi
        if [ -f "$D/created" ]; then
          awk -F'|' -v n="$n" 'BEGIN { OFS = "|" } $1 == n { $4 = "MERGED" } { print }' "$D/created" > "$D/created.tmp" && mv "$D/created.tmp" "$D/created"
        fi
        ;;
      *) cat "$D/prs" ;;
    esac
    ;;
  release)
    case "${2:-}" in
      view)   grep -qxF -- "${3:-}" "$D/releases" || exit 1
              case " $* " in *" --json "*) printf 'https://example.invalid/r/%s\n' "${3:-}" ;; esac ;;
      create) [ ! -s "$D/fail" ] || { echo "fake gh: release create refused" >&2; exit 1; }
              printf '%s\n' "${3:-}" >> "$D/releases"
              printf 'https://example.invalid/r/%s\n' "${3:-}" ;;
      *) exit 0 ;;
    esac
    ;;
  *) exit 0 ;;
esac
GH_EOF
chmod +x "$T/bin/gh"
export GH_HOME="$T/gh"
export RELEASE_ORIGIN="$T/origin.git"
export PATH="$T/bin:$PATH"

# ---- the fixture repo -------------------------------------------------------
# This checkout, tracked and untracked-but-not-ignored, committed into a repo
# with a local bare origin. The script under test is the copy in there, so
# `cd "$_REL_DIR"` lands in the fixture and not in the real repo.
PRISTINE="$T/pristine.git"
BARE="$T/origin.git"
git init -q --bare "$PRISTINE"
# SEED exists only to build the pristine origin below, and is not used again.
SEED="$T/seed"
mkdir -p "$SEED"
( cd "$REPO" && git ls-files -co --exclude-standard -z | xargs -0 tar -cf - ) \
    | tar -xf - -C "$SEED" || { echo "could not copy the checkout into the fixture" >&2; exit 1; }
(
  cd "$SEED" || exit 1
  git init -q .
  git add -A && git commit -q -m "the env repo"
  git remote add origin "$PRISTINE"
  git push -q origin main
) || { echo "could not build the fixture origin" >&2; exit 1; }

WORK=""
# fresh: a brand-new origin copied from the pristine one, and a clone of it on
# main, in sync, with origin/HEAD set so the script can work out the default
# branch. The origin is rebuilt every time on purpose: a tag pushed by one
# check would otherwise still be there for the next one, and most of these
# checks are about what the script does when a tag does or does not exist.
fresh() {
  rm -rf "$BARE" "$T/work" "$T/other"
  cp -R "$PRISTINE" "$BARE" || return 1
  git clone -q "$BARE" "$T/work" || return 1
  WORK="$T/work"
  git -C "$WORK" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  : > "$T/gh.calls"; : > "$T/gh/runs"; : > "$T/gh/releases"; : > "$T/gh/fail"; : > "$T/gh/suites"
  rm -f "$T/gh/runs.next"      # no scripted transition unless a check queues one
  : > "$T/gh/prs"      # reset like the rest: a section must say what merged
  : > "$T/gh/open"; : > "$T/gh/created"
  rm -rf "$T/gh/body"; mkdir -p "$T/gh/body"
  rm -f "$T/gh/checks.next"
  printf '%s\n' \
    "secret and PII scan	COMPLETED	SUCCESS" \
    "shell syntax and shellcheck	COMPLETED	SUCCESS" \
    "tests (ubuntu-latest)	COMPLETED	SUCCESS" \
    "tests (macos-latest)	COMPLETED	SUCCESS" > "$T/gh/checks"
}
# push_here: commit everything in the clone and push, so it stays in sync
push_here() { ( cd "$WORK" && git add -A && git commit -q -m "$1" && git push -q origin main ); }
# green: tell the fake that CI passed for whatever main is at now
green() {
  printf 'ci\t%s\tcompleted\tsuccess\thttps://example.invalid/run/1\n' \
      "$(git -C "$WORK" rev-parse HEAD)" > "$T/gh/runs"
}
rel() { ( cd "$WORK" && ./create_release.sh "$@" ) 2>&1; }
# rel_wait: the same run, but reading a release.yaml whose ci wait budget is
# seconds instead of half an hour. The waiting checks below are about the loop,
# not about the shipped budget, and a suite must not sleep for minutes.
#   $1 ci_wait_seconds, $2 ci_poll_seconds, then the flags
rel_wait() {
  local w="$1" p="$2"; shift 2
  sed -e "s/^  ci_wait_seconds: .*/  ci_wait_seconds: $w/" \
      -e "s/^  ci_poll_seconds: .*/  ci_poll_seconds: $p/" \
      "$WORK/release.yaml" > "$T/wait.yaml" || return 1
  ( cd "$WORK" && RELEASE_CONF="$T/wait.yaml" ./create_release.sh "$@" ) 2>&1
}
# The two gates this test is not about: shellcheck over ~180 files is slow and
# the lint job already runs it, and `gu readme` is a docs heuristic. --no-wait-ci
# keeps every check that hands the gate an unfinished run honest about what it
# is testing: the refusal, not the half-hour wait that now precedes it.
FAST="-y --skip-lint --skip-readme --no-wait-ci"
local_tags()  { git -C "$WORK" tag --list | tr '\n' ' '; }
remote_tags() { git ls-remote --tags "$BARE" | awk '{print $2}' | sed 's|refs/tags/||' | grep -v '\^{}' | tr '\n' ' '; }
called() { grep -q -- "$1" "$T/gh.calls"; }
call_count() { grep -c -- "$1" "$T/gh.calls" | tr -d ' '; }
# forget_calls: empty the gh log without rebuilding the fixture, so a check can
# count what ONE run asked of gh. A check that counts and forgets nothing
# counts every earlier run in the section too.
forget_calls() { : > "$T/gh.calls"; }

echo "the header prints as help"
fresh || exit 1
out="$(rel --help)"
check "-h is not empty and names the options" \
      'contains "$out" "OPTIONS:" && contains "$out" "--allow-push" && contains "$out" "EXIT CODES:"'
out="$(rel --list-gates)"
check "--list-gates names every gate"  'contains "$out" "scan" && contains "$out" "ci" && contains "$out" "readme"'
check "--list-gates says how long ci waits" 'contains "$out" "waits up to 30m"'
out="$(rel --list-gates --no-wait-ci)"
check "--no-wait-ci says so there"    'contains "$out" "does not wait"'
out="$(rel --wait-ci --skip-ci)"; rc=$?
check "--wait-ci with --skip-ci is bad usage (exit 2)" '[ "$rc" -eq 2 ] && contains "$out" "contradict"'
out="$(rel --wait-ci=abc)"; rc=$?
check "--wait-ci=abc is bad usage (exit 2)"  '[ "$rc" -eq 2 ]'
out="$(rel --wait-ci=0)"; rc=$?
check "--wait-ci=0 is bad usage (exit 2)"    '[ "$rc" -eq 2 ] && contains "$out" "--no-wait-ci"'
out="$(rel --list-config)"
check "--list-config prints release.yaml as parsed" 'contains "$out" "tag_prefix" && contains "$out" "release.workflow"'
out="$(rel --bogus-flag)"; rc=$?
check "an unknown flag is bad usage (exit 2)" '[ "$rc" -eq 2 ]'

echo "the worktree gate"
fresh || exit 1; green
git -C "$WORK" checkout -q -b side
out="$(rel $FAST)"; rc=$?
check "off the default branch: refused" '[ "$rc" -ne 0 ] && contains "$out" "cut from main"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'
git -C "$WORK" checkout -q main

fresh || exit 1; green
printf 'edit\n' >> "$WORK/README.md"
out="$(rel $FAST)"; rc=$?
check "a dirty tree: refused"           '[ "$rc" -ne 0 ] && contains "$out" "not clean"'
check "and the edit is still there"     'grep -q "^edit$" "$WORK/README.md"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ]'

fresh || exit 1; green
: > "$WORK/stray-file"
out="$(rel $FAST)"; rc=$?
check "an untracked file: refused"      '[ "$rc" -ne 0 ] && contains "$out" "not clean"'
rm -f "$WORK/stray-file"

fresh || exit 1; green
mkdir -p "$WORK/.agents/skills"
printf 'skill\n' > "$WORK/.agents/skills/SKILL.md"
printf '{}\n' > "$WORK/skills-lock.json"
printf '2|feat: a feature|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"; rc=$?
check "a local skill install does not fail the worktree gate" \
      '[ "$rc" -eq 0 ] && ! contains "$out" "not clean"'
check "and both paths are back afterwards" \
      '[ -f "$WORK/.agents/skills/SKILL.md" ] && [ -f "$WORK/skills-lock.json" ]'
check "and they were not committed" \
      '[ -z "$(git -C "$WORK" ls-files -- .agents skills-lock.json)" ]'

fresh || exit 1; green
mkdir -p "$WORK/.agents"
printf 'keep\n' > "$WORK/.agents/keep"
: > "$WORK/stray-file"
out="$(rel $FAST)"; rc=$?
check "another untracked file is still refused" \
      '[ "$rc" -ne 0 ] && contains "$out" "not clean" && contains "$out" "stray-file"'
check "and the skill install is back after the refusal" \
      '[ -f "$WORK/.agents/keep" ] && ! contains "$out" ".agents"'

fresh || exit 1
git clone -q "$BARE" "$T/other"
( cd "$T/other" && printf 'later\n' >> README.md && git commit -q -am "moved on" && git push -q origin main )
git -C "$WORK" fetch -q origin
out="$(rel $FAST)"; rc=$?
check "behind origin: refused"          '[ "$rc" -ne 0 ] && contains "$out" "is not origin/main"'
check "and it says which way"           'contains "$out" "behind 1"'

fresh || exit 1; green
( cd "$WORK" && printf 'mine\n' >> README.md && git commit -q -am "local only" )
out="$(rel $FAST)"; rc=$?
check "ahead of origin: refused"        '[ "$rc" -ne 0 ] && contains "$out" "is not origin/main"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ]'

echo "the secret scan has no off switch"
fresh || exit 1
# AWS's own published example key, the same one ci.yml uses to prove the
# pre-commit hook refuses a leak.
printf 'AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE\n' > "$WORK/leak.env.example"   # env-scan:ignore - the planted leak this check is about
push_here "plant a leak"
green
out="$(rel $FAST)"; rc=$?
check "a leak is refused"               '[ "$rc" -ne 0 ] && contains "$out" "must not be published"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'

echo "the CI gate binds the exact commit"
fresh || exit 1
: > "$T/gh/runs"
out="$(rel $FAST)"; rc=$?
check "no run for the commit: refused"  '[ "$rc" -ne 0 ] && contains "$out" "no \"ci\" run for"'
printf 'ci\t%s\tin_progress\t\thttps://example.invalid/run/2\n' "$(git -C "$WORK" rev-parse HEAD)" > "$T/gh/runs"
out="$(rel $FAST)"; rc=$?
check "a run still going: refused"      '[ "$rc" -ne 0 ] && contains "$out" "is in_progress"'
check "and it still gives the run url"  'contains "$out" "example.invalid/run/2"'
printf 'ci\t%s\tcompleted\tfailure\thttps://example.invalid/run/3\n' "$(git -C "$WORK" rev-parse HEAD)" > "$T/gh/runs"
out="$(rel $FAST)"; rc=$?
check "a red run: refused"              '[ "$rc" -ne 0 ] && contains "$out" "concluded failure"'
check "and it gives the run url"        'contains "$out" "example.invalid/run/3"'
printf 'ci\t%s\tcompleted\tsuccess\thttps://example.invalid/run/4\n' "0000000000000000000000000000000000000000" > "$T/gh/runs"
out="$(rel $FAST)"; rc=$?
check "green for another commit: refused" '[ "$rc" -ne 0 ] && contains "$out" "no \"ci\" run for"'

# "The list has no run" and "the list cannot see the run yet" are different
# facts about the world and have to read differently. This is the bug that
# refused a release with "push the commit and wait for it" about a commit that
# was already pushed and already tested: `gh run list --branch` is served from
# an index that lags, so the gate could not see a run that had finished minutes
# before. The commit's check suites are not behind that index, so they are what
# tells the two apart.
echo "a run the list cannot see yet is not the same as no run"
fresh || exit 1
: > "$T/gh/runs"                        # the list, still catching up
printf 'completed\n' > "$T/gh/suites"   # the commit itself has finished CI
out="$(rel $FAST)"; rc=$?
check "still refused"                   '[ "$rc" -ne 0 ]'
check "it names the lagging index"      'contains "$out" "run index is behind"'
check "it does not tell you to push"    '! contains "$out" "Push the commit"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'
: > "$T/gh/suites"                      # no CI for this commit at all
out="$(rel $FAST)"; rc=$?
check "with no check suite: push and wait" \
      '[ "$rc" -ne 0 ] && contains "$out" "Push the commit and wait"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ]'
green
out="$(rel $FAST -n)"; rc=$?
check "green for this commit: the gate passes" '[ "$rc" -eq 0 ] && contains "$out" "ci is green"'

# CI is the one gate nobody can fix on the spot: it is only outlasted. This
# repo's own runs take about twenty minutes, most of it the macOS leg queueing,
# so a release cut just after a merge used to refuse and charge the next attempt
# for the local gates again. The gate now waits that out -- but only while the
# run is UNFINISHED. The checks below pin both halves: what it waits for, and
# what it still refuses on the first look, because a wait that could outlast a
# red run would be --skip-ci wearing a different name.
echo "the CI gate waits for a run that has not finished"
fresh || exit 1
SHA_NOW="$(git -C "$WORK" rev-parse HEAD)"
pending_run() { printf 'ci\t%s\tin_progress\t\thttps://example.invalid/run/5\n' "$SHA_NOW" > "$T/gh/runs"; }
green_next()  { printf 'ci\t%s\tcompleted\tsuccess\thttps://example.invalid/run/5\n' "$SHA_NOW" > "$T/gh/runs.next"; }

pending_run; green_next; forget_calls
out="$(rel_wait 60 1 -y --skip-lint --skip-readme -n)"; rc=$?
check "by default it waits instead of refusing" '[ "$rc" -eq 0 ] && contains "$out" "ci is green"'
check "and it says what it is waiting for"      'contains "$out" "waiting for ci" && contains "$out" "in_progress"'
check "and it says how long it waited"          'contains "$out" "wait"'
check "and it asked GitHub more than once"      '[ "$(call_count "run list")" -ge 2 ]'

pending_run
out="$(rel_wait 2 1 -y --skip-lint --skip-readme -n)"; rc=$?
check "a run that never finishes: refused after the budget" \
      '[ "$rc" -ne 0 ] && contains "$out" "still in_progress after waiting"'
check "the timeout names the run"       'contains "$out" "example.invalid/run/5"'
check "and says how to watch it"        'contains "$out" "gh run watch"'
check "and says the budget is a knob"   'contains "$out" "ci_wait_seconds"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'

pending_run; forget_calls
out="$(rel_wait 0 1 -y --skip-lint --skip-readme -n)"; rc=$?
check "release.ci_wait_seconds: 0 does not wait" \
      '[ "$rc" -ne 0 ] && contains "$out" "is in_progress" && [ "$(call_count "run list")" -eq 1 ]'

pending_run; forget_calls
out="$(rel_wait 60 1 -y --skip-lint --skip-readme -n --no-wait-ci)"; rc=$?
check "--no-wait-ci does not wait either" \
      '[ "$rc" -ne 0 ] && contains "$out" "is in_progress" && [ "$(call_count "run list")" -eq 1 ]'

# A verdict is not something time can change, so neither of these may sleep.
printf 'ci\t%s\tcompleted\tfailure\thttps://example.invalid/run/6\n' "$SHA_NOW" > "$T/gh/runs"
rm -f "$T/gh/runs.next"; forget_calls
out="$(rel_wait 60 1 -y --skip-lint --skip-readme -n)"; rc=$?
check "a red run is refused at once, never waited out" \
      '[ "$rc" -ne 0 ] && contains "$out" "concluded failure" && [ "$(call_count "run list")" -eq 1 ]'
check "and it points at the failing jobs" 'contains "$out" "--log-failed"'

: > "$T/gh/runs"; : > "$T/gh/suites"; forget_calls
out="$(rel_wait 60 1 -y --skip-lint --skip-readme -n)"; rc=$?
check "a commit CI never saw is refused at once" \
      '[ "$rc" -ne 0 ] && contains "$out" "Push the commit and wait" && [ "$(call_count "run list")" -eq 1 ]'

# The lagging-index case, now waited out instead of sent away: the commit has a
# suite that has NOT finished, so CI is under way and the run will be listed.
: > "$T/gh/runs"
printf 'in_progress\n' > "$T/gh/suites"
green_next
out="$(rel_wait 60 1 -y --skip-lint --skip-readme -n)"; rc=$?
check "a run not in the list yet is waited for, not refused" \
      '[ "$rc" -eq 0 ] && contains "$out" "ci is green"'
check "and it never told you to push"   '! contains "$out" "Push the commit"'

# One commit can carry several runs of one workflow: a re-run, or a dispatch
# fired on top of the run the push made. Reading only the newest row refused a
# commit the suite had already passed, because a cancelled dispatch landed
# after a green push run. The question the gate asks is whether THIS commit
# passed, so a green run answers it whatever came after -- and the refusals
# below are what keeps that a preference between rows rather than a new way
# past the gate.
echo "a commit with more than one run"
fresh || exit 1
SHA_NOW="$(git -C "$WORK" rev-parse HEAD)"
# runs_for STATUS:CONCLUSION ... -- the runs of this commit, newest first, the
# order `gh run list` returns them in. An empty conclusion is a run still
# going, which is how the real thing reports one.
runs_for() {
  local a i=0 st co
  : > "$T/gh/runs"
  for a in "$@"; do
    i=$((i + 1)); st="${a%%:*}"; co="${a#*:}"
    printf 'ci\t%s\t%s\t%s\thttps://example.invalid/run/%s\n' "$SHA_NOW" "$st" "$co" "$i" >> "$T/gh/runs"
  done
}

runs_for completed:cancelled completed:success; forget_calls
out="$(rel $FAST -n)"; rc=$?
check "a cancelled run on top of a green one: the gate passes" \
      '[ "$rc" -eq 0 ] && contains "$out" "ci is green"'
check "and it names every run for the commit" \
      'contains "$out" "2 \"ci\" runs for this commit" && contains "$out" "cancelled, success"'
check "and it points at the green run, not the cancelled one" \
      'contains "$out" "example.invalid/run/2"'

runs_for in_progress: completed:success; forget_calls
out="$(rel $FAST -n)"; rc=$?
check "a re-run still going on top of a green one: passes, and does not wait" \
      '[ "$rc" -eq 0 ] && contains "$out" "ci is green" && [ "$(call_count "run list")" -eq 1 ]'

runs_for completed:success completed:failure; forget_calls
out="$(rel $FAST -n)"; rc=$?
check "a green re-run of a red run: passes" '[ "$rc" -eq 0 ] && contains "$out" "ci is green"'

runs_for completed:failure completed:cancelled; forget_calls
out="$(rel $FAST -n)"; rc=$?
check "no green run among several: still refused" \
      '[ "$rc" -ne 0 ] && contains "$out" "concluded failure"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'

runs_for in_progress: completed:failure; forget_calls
out="$(rel $FAST -n)"; rc=$?
check "a re-run of a red run, still going: the unfinished one is reported" \
      '[ "$rc" -ne 0 ] && contains "$out" "is in_progress"'



echo "the version comes from what merged"
fresh || exit 1; green
: > "$T/gh/prs"
printf '7|Add a thing|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "no tags yet: first_version from release.yaml" 'contains "$out" "version 0.1.0 (first release)"'
git -C "$WORK" tag -a v1.2.3 -m v1.2.3 && git -C "$WORK" push -q origin v1.2.3
printf '8|fix: a bug|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "a fix is a patch"                'contains "$out" "version 1.2.4 (patch)"'
printf '9|feat: a feature|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "a feature is a minor"            'contains "$out" "version 1.3.0 (minor)"'
printf '10|feat!: a break|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "a breaking change is a major"    'contains "$out" "version 2.0.0 (major)"'
printf '11|anything|breaking\n' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "a breaking label is a major too" 'contains "$out" "version 2.0.0 (major)"'
out="$(rel $FAST -n --version 1.2.0)"; rc=$?
check "a version that goes backwards is refused" '[ "$rc" -ne 0 ] && contains "$out" "not newer than"'
printf 'v1.2.3\n' > "$T/gh/releases"
out="$(rel $FAST --version v1.2.3)"; rc=$?
check "a version already released is a no-op"    '[ "$rc" -eq 0 ] && contains "$out" "already released"'
: > "$T/gh/releases"
out="$(rel $FAST -n --version nonsense)"; rc=$?
check "a malformed version is bad usage (exit 2)" '[ "$rc" -eq 2 ]'

echo "the notes are grouped"
printf '%s\n' '1|feat!: break it|' '2|feat: add it|' '3|fix: mend it|' '4|chore: tidy|' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "all four groups, in order"       '[ "$(printf "%s\n" "$out" | grep -oE "^## (Breaking|Features|Fixes|Other)$" | tr "\n" " ")" = "## Breaking ## Features ## Fixes ## Other " ]'
check "a pull request number is carried" 'contains "$out" "(#1)"'
: > "$T/gh/prs"
out="$(rel $FAST -n)"
check "with no pull requests it falls back to commit subjects" \
      'contains "$out" "falling back to commit subjects" && contains "$out" "## Other"'

echo "a dry run changes nothing"
fresh || exit 1; green
printf '2|feat: a feature|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"; rc=$?
check "exit 0"                          '[ "$rc" -eq 0 ]'
check "it prints the git tag it would make" 'contains "$out" "[dry-run] git tag -a"'
check "no tag here or on origin"        '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'
check "no release was created"          '! called "release create"'

echo "-y alone stops at the push; the tag is local and reversible"
fresh || exit 1; green
printf '2|feat: a feature|\n' > "$T/gh/prs"
out="$(rel $FAST)"; rc=$?
check "exit 0"                          '[ "$rc" -eq 0 ]'
check "the annotated tag exists here"   '[ "$(local_tags)" = "v0.1.0 " ] && [ "$(git -C "$WORK" cat-file -t refs/tags/v0.1.0)" = tag ]'
check "but not on origin"               '[ -z "$(remote_tags)" ]'
check "and no release"                  '! called "release create"'
check "it names the resume command"     'contains "$out" "./create_release.sh --version v0.1.0"'
check "and how to abandon it"           'contains "$out" "git tag -d v0.1.0"'
check "the notes are kept inside .git"  '[ -s "$WORK/.git/env-release/notes-v0.1.0.md" ]'

echo "re-running resumes at the push, and --allow-push finishes it"
out="$(rel $FAST)"; rc=$?
check "it notices the unfinished release" 'contains "$out" "stopped before the push"'
check "and still does not push without --allow-push" '[ -z "$(remote_tags)" ]'
out="$(rel $FAST --allow-push)"; rc=$?
check "exit 0"                          '[ "$rc" -eq 0 ]'
check "the tag is on origin"            '[ "$(remote_tags)" = "v0.1.0 " ]'
check "the release was created"         'called "release create v0.1.0"'
check "it tells consumers how to pin it" 'contains "$out" "pin-env-repo.sh add --release v0.1.0"'
check "and the release is in the change log" 'grep -q "RELEASE amit-varde/env v0.1.0" "$SETUP_ENV_LOG" || grep -q "RELEASE .* v0.1.0" "$SETUP_ENV_LOG"'

echo "a second run is a no-op, not a second release"
: > "$T/gh.calls"
out="$(rel $FAST --version v0.1.0)"; rc=$?
check "exit 0"                          '[ "$rc" -eq 0 ]'
check "it says it is already released"  'contains "$out" "already released"'
check "and created nothing"             '! called "release create"'

echo "the tag is pushed but the release failed: only the release step re-runs"
fresh || exit 1; green
printf '2|feat: a feature|\n' > "$T/gh/prs"
: > "$T/gh/releases"
echo fail > "$T/gh/fail"
out="$(rel $FAST --allow-push)"; rc=$?
check "the run fails at the release step" '[ "$rc" -ne 0 ] && contains "$out" "is pushed, but the release was not created"'
check "the tag is on origin all the same" '[ "$(remote_tags)" = "v0.1.0 " ]'
: > "$T/gh/fail"
: > "$T/gh.calls"
: > "$T/gh/runs"              # no CI answer at all: the gates must not run again
out="$(rel $FAST)"; rc=$?
check "the re-run finishes it"          '[ "$rc" -eq 0 ] && called "release create v0.1.0"'
check "it says what it is resuming"     'contains "$out" "stopped before publishing"'
check "the CI gate was not consulted"   '! called "run list"'
check "and nothing re-tagged"           '[ "$(remote_tags)" = "v0.1.0 " ]'

# The notes in .git are the only evidence that THIS machine left a release
# unfinished, so removing them removes the auto-resume signal: a tag on origin
# with no release is otherwise just a tag somebody made. Naming the version is
# then how you say so, and the notes are rebuilt over what the TAG describes
# rather than over everything merged up to the current tip.
: > "$T/gh/releases"
rm -f "$WORK/.git/env-release/notes-v0.1.0.md"
printf '2|feat: a feature|\n' > "$T/gh/prs"
: > "$T/gh.calls"
out="$(rel $FAST)"; rc=$?
check "with no notes there is nothing to resume automatically" \
      '[ "$rc" -ne 0 ] && ! contains "$out" "stopped before publishing"'
check "and no release was created behind your back" '! called "release create"'
: > "$T/gh.calls"
out="$(rel $FAST --version v0.1.0)"; rc=$?
check "naming the version resumes it and rebuilds the notes" \
      '[ "$rc" -eq 0 ] && [ -s "$WORK/.git/env-release/notes-v0.1.0.md" ]'
check "still only the release step"     'called "release create v0.1.0" && ! called "run list"'
check "and nothing re-tagged"           '[ "$(remote_tags)" = "v0.1.0 " ]'

echo "a published tag is never moved"
fresh || exit 1; green
# Origin gets a v0.1.0 of its own, at a commit this clone does not have, and
# the clone makes its own v0.1.0 at a different one. Pushed from a second
# clone, never from the pristine origin: that one is the template every other
# check is rebuilt from and nothing may write to it after the setup above.
git clone -q "$BARE" "$T/other"
(
  cd "$T/other" || exit 1
  printf 'x\n' >> README.md
  git commit -q -am "another commit"
  git tag -a v0.1.0 -m "origin's v0.1.0"
  git push -q origin v0.1.0
)
git -C "$WORK" tag -a v0.1.0 -m "a different v0.1.0"
out="$(rel $FAST --version v0.1.0)"; rc=$?
check "a local tag that disagrees with origin is refused" \
      '[ "$rc" -ne 0 ] && contains "$out" "A published tag is never moved"'
check "and it gives the one safe fix"   'contains "$out" "git tag -d v0.1.0 && git fetch --tags origin"'
check "the local tag was not touched"   '[ -n "$(git -C "$WORK" rev-parse -q --verify refs/tags/v0.1.0)" ]'

echo "a release whose tag was deleted is a question for a person"
fresh || exit 1; green
printf 'v0.9.0\n' > "$T/gh/releases"
out="$(rel $FAST --version v0.9.0)"; rc=$?
check "refused"                         '[ "$rc" -ne 0 ] && contains "$out" "no such tag on origin"'
check "and no tag was created to fit it" '[ -z "$(local_tags)" ]'
: > "$T/gh/releases"

echo "the tests gate names the check that failed"
# This gate is what keeps the lint gate honest, and it is the gate that
# actually refused a release in CI - so it needs a check of its own. The
# planted guard test prints its FAIL line and then 25 passing ones, so a
# `tail -20` of its output cannot show the failure: that is exactly how the
# real refusal arrived, as "a test failed" with twenty ok lines under it.
fresh || exit 1
cat > "$WORK/tests/check-helper-drift.sh" <<'DRIFT'
#!/usr/bin/env bash
# A guard test that fails on purpose. The filler pushes the FAIL line out of
# any tail window, so this proves the gate reports WHICH check failed.
set -uo pipefail
echo "  FAIL the planted check"
i=1
while [ "$i" -le 25 ]; do echo "  ok   filler $i"; i=$((i + 1)); done
echo "passed: 25   failed: 1"
exit 1
DRIFT
chmod +x "$WORK/tests/check-helper-drift.sh"
push_here "a guard test that fails on purpose"
green
out="$(rel $FAST)"; rc=$?
check "a failing guard test refuses the release" \
      '[ "$rc" -ne 0 ] && contains "$out" "check-helper-drift.sh failed"'
check "the error names the failing check, not just that one failed" \
      'contains "$out" "the planted check"'
check "and it says the gate refused"    'contains "$out" "fix it before tagging"'
check "and nothing was tagged"          '[ -z "$(local_tags)" ] && [ -z "$(remote_tags)" ]'

echo "the lint gate is real"
fresh || exit 1; green
printf '2|feat: a feature|\n' > "$T/gh/prs"
# Two things about this check, both learned from it failing on CI's macOS leg
# while passing on Ubuntu and on a developer's Mac.
#
# First, what gate_lint actually does without shellcheck: it refuses to run at
# all ("shellcheck is not installed"). shellcheck ships in the Ubuntu runner
# image and not in the macOS one, and the test job installs it for neither, so
# on macOS the gate never reached this file and the assertion below -- that the
# refusal NAMES the file -- could not hold. ci.yml now installs shellcheck in
# the test job too; this check still states both outcomes, so it stays honest
# on a machine that has no shellcheck instead of failing there.
#
# Second, the planted error has to be one EVERY bash refuses. The first version
# was `if [ -z "$x" ; then :; fi`, which bash 4+ rejects and the bash 3.2 that
# macOS ships parses quite happily, so `bash -n` alone would not have caught it
# there. An unterminated `if` is refused by bash 3.2, by bash 5 and by the
# linter alike, so whichever half of the gate does the work, it fails.
printf '#!/usr/bin/env bash\nif [ -z "$x" ]; then :\n' > "$WORK/scripts/broken-on-purpose.sh"
chmod +x "$WORK/scripts/broken-on-purpose.sh"
push_here "a file that cannot parse"
green
out="$(rel -y --skip-readme --skip-ci)"; rc=$?
if command -v shellcheck >/dev/null 2>&1; then
    check "a file bash cannot parse is refused" \
          '[ "$rc" -ne 0 ] && contains "$out" "broken-on-purpose.sh"'
else
    check "with no shellcheck, the lint gate refuses to run rather than half-run" \
          '[ "$rc" -ne 0 ] && contains "$out" "shellcheck is not installed"'
fi
check "and nothing was tagged"          '[ -z "$(local_tags)" ]'

echo "the pull request record query"
if ! command -v jq >/dev/null 2>&1; then
    echo "  skip  jq is not installed"
else
    sample='{"number":27,"title":"feat: open a release pull request","state":"MERGED","baseRefName":"main","url":"https://example.invalid/pull/27","mergedAt":"2026-01-02T00:00:00Z","labels":[{"name":"feature"}],"body":"hello\nworld"}'
    got="$(
        # shellcheck source=../lib/release-pr.bash
        source "$REPO/lib/release-pr.bash"
        printf '%s\n' "$sample" | jq -er "$(release_pr_record_jq)" 2>&1
    )"
    rc=$?
    out="$got"
    num="${got%%$'\037'*}"
    check "the record starts with the number, not an index of it" \
          '[ "$rc" -eq 0 ] && [ "$num" = 27 ]'
    check "and the title is read off the object" \
          'contains "$got" "feat: open a release pull request"'
fi

echo "the release pull request"
fresh || exit 1; green
mkdir -p "$T/gh/body"
printf '%s\n' '## Summary' '- Add the installer.' > "$T/gh/body/26"
printf '26|feat: install the skills|\n' > "$T/gh/prs"
out="$(rel $FAST -n)"; rc=$?
check "dry-run exits 0"                 '[ "$rc" -eq 0 ]'
check "the changelog names the pull request, its link and its date" \
      'contains "$out" "feat: install the skills #26 https://example.invalid/pull/26 2026-01-02"'
check "and copies the Summary"         'contains "$out" "Add the installer."'
check "under Features"                  'contains "$out" "### Features"'
check "dry-run does not open a pull request" '! called "pr create"'
check "and does not push a release branch" \
      '! git ls-remote --heads "$BARE" | grep -q "refs/heads/release/"'

fresh || exit 1; green
git -C "$WORK" tag -a v1.2.3 -m v1.2.3 && git -C "$WORK" push -q origin v1.2.3
printf '%s\n' '31|feat: later|' '8|fix: chosen|' > "$T/gh/prs"
out="$(rel $FAST -n --pr 8)"
check "--pr uses only the named pull request" 'contains "$out" "version 1.2.4 (patch)"'
out="$(rel $FAST -n --pr 99)"; rc=$?
check "an unknown pull request is refused" '[ "$rc" -ne 0 ] && contains "$out" "cannot read pull request #99"'
check "and nothing was tagged for it"    '[ "$(local_tags)" = "v1.2.3 " ]'

fresh || exit 1; green
git -C "$WORK" tag -a v1.2.3 -m v1.2.3 && git -C "$WORK" push -q origin v1.2.3
printf '%s\n' '31|fix: later|' '30|Release v1.2.3|' '9|feat: earlier|' > "$T/gh/prs"
out="$(rel $FAST -n)"
check "pull requests before the last release pull request are not in this one" \
      'contains "$out" "version 1.2.4 (patch)"'
printf '%s\n' '31|fix: later|' '30|Release v9.9.9|' > "$T/gh/prs"
out="$(rel $FAST -n)"; rc=$?
check "a release pull request that disagrees with the tag is refused" \
      '[ "$rc" -ne 0 ] && contains "$out" "name different versions"'

fresh || exit 1; green
printf '2|feat: a feature|\n' > "$T/gh/prs"
printf '%s\t%s\t%s\n' \
  "secret and PII scan" "COMPLETED" "SUCCESS" \
  "shell syntax and shellcheck" "COMPLETED" "SUCCESS" \
  "tests (ubuntu-latest)" "COMPLETED" "SUCCESS" \
  "tests (macos-latest)" "COMPLETED" "SUCCESS" > "$T/gh/checks.next"
printf '%s\t%s\t%s\n' \
  "secret and PII scan" "IN_PROGRESS" "-" \
  "shell syntax and shellcheck" "COMPLETED" "SUCCESS" \
  "tests (ubuntu-latest)" "COMPLETED" "SUCCESS" \
  "tests (macos-latest)" "COMPLETED" "SUCCESS" > "$T/gh/checks"
forget_calls
out="$(rel_wait 60 1 -y --skip-lint --skip-readme)"; rc=$?
check "it waits until the checks finish" \
      '[ "$rc" -eq 0 ] && contains "$out" "waiting for checks" && [ "$(call_count "statusCheckRollup")" -ge 2 ]'
check "and then merges"                 'called "pr merge"'
check "one pull request, titled Release v0.1.0" \
      'contains "$out" "PR #101: Release v0.1.0" && [ "$(call_count "pr create")" -eq 1 ]'
check "the merge commit carries the changelog" \
      'git -C "$WORK" grep -q "^## v0.1.0$" v0.1.0 -- CHANGELOG.md'

fresh || exit 1; green
printf '2|feat: a feature|\n' > "$T/gh/prs"
printf '%s\t%s\t%s\n' \
  "secret and PII scan" "COMPLETED" "FAILURE" \
  "shell syntax and shellcheck" "COMPLETED" "SUCCESS" \
  "tests (ubuntu-latest)" "COMPLETED" "SUCCESS" \
  "tests (macos-latest)" "COMPLETED" "SUCCESS" > "$T/gh/checks"
out="$(rel $FAST)"; rc=$?
check "a failed check stops the release" \
      '[ "$rc" -ne 0 ] && contains "$out" "concluded FAILURE"'
check "and does not merge or tag"      '! called "pr merge" && [ -z "$(local_tags)" ]'
forget_calls
printf '%s\t%s\t%s\n' \
  "secret and PII scan" "COMPLETED" "SUCCESS" \
  "shell syntax and shellcheck" "COMPLETED" "SUCCESS" \
  "tests (ubuntu-latest)" "COMPLETED" "SUCCESS" \
  "tests (macos-latest)" "COMPLETED" "SUCCESS" > "$T/gh/checks"
out="$(rel $FAST)"; rc=$?
check "a re-run merges the open pull request instead of opening another" \
      '[ "$rc" -eq 0 ] && ! called "pr create" && called "pr merge"'

echo "the script never forces anything"
# Comment lines are excluded: the header explains what the script will not do,
# and naming those flags there is the documentation, not a use of them.
code_of() { grep -vE '^[[:space:]]*#' "$1"; }
check "no --force, --admin, --no-verify, reset --hard, tag -f or push -f" \
      '! code_of "$REPO/create_release.sh" | grep -nE -- "--force|--admin|--no-verify|reset --hard|tag -f|push -f|push --delete"'

# The regression guard for the gate above. A fake gh answers whatever it is
# asked, so no amount of fixture can catch the gate asking GitHub a question
# whose answer is stale -- only the shape of the call can be checked here.
check "the CI lookup is not branch-filtered" \
      '[ "$(code_of "$REPO/create_release.sh" | grep -cE -- "run list.*--branch")" -eq 0 ]'
check "it matches the branch in the filter instead" \
      '[ "$(code_of "$REPO/create_release.sh" | grep -c -- "headBranch")" -gt 0 ]'
check "and it asks the commit when the list is empty" \
      '[ "$(code_of "$REPO/create_release.sh" | grep -c -- "check-suites")" -gt 0 ]'
check "and no flag can turn the secret scan off" \
      '! code_of "$REPO/create_release.sh" | grep -nE -- "--skip-scan|skip_scan|SKIP_SCAN"'

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
