# Claude pull request review

[← README](../README.md)

Every repo that opts in gets an automatic Claude Code review on its pull
requests, plus `@claude` on demand. The logic lives here once, in
[`.github/workflows/claude-review.yml`](../.github/workflows/claude-review.yml),
a reusable workflow. Each repo carries a short caller,
[`gh/workflows/claude.yml`](../gh/workflows/claude.yml), copied to its own
`.github/workflows/claude.yml`.

| I want to | Do |
|---|---|
| Turn review on for a repo | Copy `gh/workflows/claude.yml` to the repo's `.github/workflows/claude.yml`, set the secret, open a PR |
| Ask for another review | Comment `@claude re-review` on the PR |
| Ask Claude to change something | Comment `@claude <what to do>` on the PR or an issue |
| Change the rubric for every repo | Edit the prompt in `claude-review.yml`, cut a release, move the pins |
| Add rules for one repo | Put them in that repo's `CLAUDE.md`, or in `extra_instructions` in its caller |

---

## Why it lives here

This repo is public, and a reusable workflow in a public repo can be called
from any owner. One copy serves `QFormative`, `bazinga-labs` and `amit-varde`.
Two consequences:

- **Secrets are passed by name.** `secrets: inherit` does not cross owners, so
  the caller hands over `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN`
  explicitly. Set one of them; the other stays empty.
- **Callers pin a tag.** A change here reaches a repo only when that repo's
  `@vX.Y.Z` moves. Cut the tag with `./create_release.sh` ([Releases](release.md)).

The workflow only runs when called (`workflow_call`), so this repo's own pull
requests do not trigger it until this repo has a caller of its own.

## What it does

| Job | Runs on | Can |
|---|---|---|
| `review` | PR opened, ready for review, reopened | Read the code, post inline comments and one summary comment |
| `respond` | A comment containing `@claude` from an owner, member or collaborator | Read, comment, and push commits to the PR branch |

`review` skips drafts, pull requests from forks and pull requests opened by
bots. A fork's pull request gets no secrets anyway, and its text is untrusted
input to a model that can comment on the repo. It checks out without
submodules: private submodules would need a token, and each one is reviewed
in its own repo.

New pushes to an open pull request do not re-run `review`. That keeps the
cost down on a repo with one committer who pushes often. Ask with
`@claude re-review`, or add `synchronize` to the caller's `types`.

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
2. Set the secret. An org (`QFormative`) sets it once as an organization
   secret; a personal account sets it per repo.
3. Copy the caller and open a pull request. Expect the review on that first
   pull request to fail: the action exchanges its token through the Claude
   App only when the workflow file matches the one on the default branch,
   and on this pull request it does not exist there yet. Merge it; the next
   pull request is reviewed.
