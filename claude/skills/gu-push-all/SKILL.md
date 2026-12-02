---
name: gu-push-all
description: /gu-push across every repo under ~/work - find the repos with uncommitted or unpushed work and take them one at a time, committing and pushing each to the right branch. Use for "/gu-push-all", "commit and push everything", "push all my repos", "what have I not pushed anywhere".
argument-hint: "[commit message]"
---

# Commit and push across every repo

Start read-only: `gu ws --all-repos`. The repos that need anything are the ones with `dirty`,
`untracked`, an `ahead` count, `no-upstream` or submodule `commits-on-no-remote`. Show that short
list first, with what each needs, and say which repos are already current.

Then run the /gu-push skill **per repo, one at a time**: read `~/.claude/skills/gu-push/SKILL.md` and
follow it with `gu ctx <repo>`. Pushing is outward-facing, so there is no batch yes: each repo gets
its own change list, message and confirmation. Submodules go before their parent.

Ask up front which repos to walk (multiSelect, most-changed first) rather than starting the loop.
Skip `LOCKED` repos and say so. If a repo stops the walk (conflict, protected branch, auth), report
it and carry on with the rest; list what was left at the end.
