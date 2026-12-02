---
name: gu-update-all
description: /gu-update across every repo under ~/work - fetch all, fast-forward the repos that are behind and not ahead in one confirmed batch, then walk through dirty, diverged, detached or conflicting ones one at a time. Never forces, resets or discards local edits. Use for "/gu-update-all", "update all my repos", "pull everything", "sync all repos".
argument-hint: "[--recursive <depth>] [--dry-run]"
---

# Update every repo

Run the /gu-update skill over every repo under `$WORK`: read `~/.claude/skills/gu-update/SKILL.md` and
follow it, adding `--all-repos` to the `gu ws --fetch --plan` call. Pass `--dry-run` and the
submodule depth (`--recursive <depth>` / `-r <depth>` / `--depth=<depth>`) through if given.
Everything else - the buckets, the one batch confirmation (submodule depth asked with it, once for
the whole sweep), the per-repo walk-through - is unchanged.
