# Claude pull request review

[← README](../README.md)

Every repo that opts in gets an automatic Claude Code review on every push to
a pull request, plus `@claude` on demand. The logic lives here once, in
[`.github/workflows/claude-review.yml`](../.github/workflows/claude-review.yml),
a reusable workflow. Each repo carries a short caller, copied from
[`gh/workflows/claude.yml`](../gh/workflows/claude.yml) (or
[`gh/workflows/claude-no-respond.yml`](../gh/workflows/claude-no-respond.yml)
for roiq-app-demo) to its own `.github/workflows/claude.yml`.

| I want to | Do |
|---|---|
| Turn review on for a repo | Copy `gh/workflows/claude.yml` to the repo's `.github/workflows/claude.yml`, set the secret, open a PR |
| ... but never let Claude push to that repo | Copy `gh/workflows/claude-no-respond.yml` instead |
| Ask for another review sooner than the next push | Comment `@claude re-review` on the PR |
| Ask Claude to change something | Comment `@claude <what to do>` on the PR or an issue |
| Change the rubric for every repo | Edit the prompt in `claude-review.yml`, cut a release, move the pins |
| Add rules for one repo | Put them in that repo's `CLAUDE.md`, or in `extra_instructions` in its caller |
| Find a repo with no review coverage at all | `qf-dev-tools/bin/qf-claude-gap check` (QFormative only) |

---

## Why it lives here

This repo is public, and a reusable workflow in a public repo can be called
from any owner. One copy serves `QFormative`, `bazinga-labs` and `amit-varde`.
Two consequences:

- **Secrets are passed by name.** `secrets: inherit` does not cross owners, so
  the caller hands over `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN`
  explicitly. Decided 2026-12-06: `CLAUDE_CODE_OAUTH_TOKEN`, a subscription
  token from `claude setup-token`, not a metered API key. Set one of the two;
  the other stays empty.
- **Callers pin a tag.** A change here reaches a repo only when that repo's
  `@vX.Y.Z` moves. Cut the tag with `./create_release.sh` ([Releases](release.md)).

The workflow only runs when called (`workflow_call`), so this repo's own pull
requests do not trigger it until this repo has a caller of its own.

## What it does

| Job | Runs on | Can |
|---|---|---|
| `review` | PR opened, ready for review, reopened, or pushed to (every push, decided 2026-12-06) | Read the code, post inline comments and one summary comment |
| `respond` | A comment containing `@claude` from an owner, member or collaborator (`claude.yml` callers only — not roiq-app-demo) | Read, comment, and push commits to the PR branch |

`review` skips drafts, pull requests from forks and pull requests opened by
bots. A fork's pull request gets no secrets anyway, and its text is untrusted
input to a model that can comment on the repo. It checks out without
submodules: private submodules would need a token, and each one is reviewed
in its own repo.

`review` runs on every push to an open pull request, not only on open/reopen;
the reusable workflow's `concurrency` group cancels an older run on the same
PR when a new push starts one. On a repo with frequent small pushes this is
the main driver of review cost; `@claude re-review` is no longer the only way
to get a fresh review, just a way to get one between pushes.

Model: Sonnet, for every review (decided 2026-12-06, to keep a review on
every push affordable). A caller can pass a different `model` input, or `""`
for the action's own default.

The rubric is the one in
[`claude/skills/gu-pr-review/SKILL.md`](../claude/skills/gu-pr-review/SKILL.md):
correctness, security, data loss and concurrency, missing tests, API breaks,
clarity; no lint nits; every finding has a file and line, a failing scenario
and a fix. Change one, change the other.

## How it gates a merge

It does not fail a check. The gate is the `default_branch` ruleset's
`required_review_thread_resolution`: each inline comment opens a thread, and
the pull request cannot merge until every thread is resolved. The summary
comment is not a thread and blocks nothing.

## First time on a repo

1. Install the Claude GitHub App on the owner: <https://github.com/apps/claude>.
   With `id-token: write`, the action uses the App's token, so comments come
   from `claude[bot]`.
2. Set the secret, `CLAUDE_CODE_OAUTH_TOKEN`. An org (`QFormative`) sets it
   once as an organization secret; a personal account sets it per repo.
3. Copy `gh/workflows/claude.yml` (or `claude-no-respond.yml` for a repo that
   should never let Claude push, as roiq-app-demo does) and open a pull
   request. Expect the review on that first pull request to fail: the action
   exchanges its token through the Claude App only when the workflow file
   matches the one on the default branch, and on this pull request it does
   not exist there yet. Merge it; the next pull request is reviewed.

## Finding a repo with no coverage

`QFormative/qf-dev-tools`' weekly governance check runs
[`bin/qf-claude-gap`](https://github.com/QFormative/qf-dev-tools/blob/main/bin/qf-claude-gap),
which looks for `.github/workflows/claude.yml` on every active QFormative
repo's default branch and files a Linear issue, labeled `claude-yml-missing`
on the `ROI` team, for each one missing it — resolved automatically once the
file lands. It replaces the coverage [Cursor Bugbot's auto-enable](https://github.com/QFormative/qf-dev-tools/blob/main/docs/cursor_bugbot.md)
used to give for free. It only covers QFormative; `amit-varde` and
`bazinga-labs` repos are added to review by hand.
