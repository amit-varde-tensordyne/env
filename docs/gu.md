# gu and its aliases

[← README](../README.md)

`gu` (git utils, named like `bu` for bash utils and `fu` for file utils) is the
command-line half of the `/gu-*` Claude Code skills. The skills
decide what to ask and recommend; `gu` gathers the facts (git and GitHub
state, in one call) and does the safe mechanical steps. You can run it yourself
from any shell. `bin/gu` puts it on your `PATH`, and the aliases below make
it shorter to type.

```text
gu <command> [args]          the command itself
gu-<command> [args]          one command, e.g. gu-ws, gu-ctx, gu-pr 12
gu-<skill> [args]            what the /gu-<skill> skill looks at first, e.g. gu-status, gu-merge
gu-<skill>-all [args]        the same, over every repo under $WORK, e.g. gu-status-all
wt <subcommand> / wt-*       worktrees (see Worktree flow)
```

`gu help` lists every command with its options.

## Scope and options

Every command that can cover more than one repo reads its scope the same way, so a name tells
you what it covers:

| Form | Repos |
|---|---|
| `gu <command>` | the repo containing the working directory |
| `gu <command> <repo>...` | those repos (a folder name under `$WORK`, or a path) |
| `gu <command> --all-repos` | every repo under `$WORK` |

The flag is spelled in full because `--all` was already taken, and still means something
different per command: every submodule in `ws`, every branch kind in `br --list`, resolved
threads too in `threads`, Cursor's worktrees too in `worktree --reset`.

Every option is a `--long-flag`, and so is every verb: `gu br --switch main`, `gu fork --pull`,
`gu worktree --cleanup`, `gu lock --status`, `gu prs --mine`. The positional verbs (`gu br list`,
`wt list`, `gu fork status`) still work and always will, so nothing you have typed before breaks.
`gu prs` is the one place where a verb could not become its own name: `repo` would collide with
`--repo owner/name`, so that one is `--here`.

There are two short flags in the whole kit. `-r` is `--recursive` (`gu update -r <depth>`, how many
levels of submodules to update; `gu lock`/`gu unlock` take it too), and `--recursive` is the spelling
used everywhere else. `-f` is `--force-defaults`: "don't ask me" - take the recommended default for
every decision, and the git-level force where a command has one. **Every** command accepts `-f`,
including the read-only ones that have nothing to force, so no invocation ever errors on it; `gu` strips
it and exports `GU_FORCE=1`, and `GU_FORCE=1` in your environment is the same as passing it. It answers
questions, not refusals: a locked repo, an operation in progress, a protected branch, a secret finding,
a README gap, an unpushed submodule and a conflict all still stop, and it never invents a commit message
or a branch name.

## Output

- **On a terminal:** tables are aligned and colored in Google's palette. Green is
  good (`merged`, `pass`, `CURRENT`), red needs attention (`LOCKED`, `fail`,
  `missing`), yellow is a warning (`behind`, `pending`, `upstream-gone`), and
  blue marks names and open PRs.
- **Piped or captured** (`| less`, scripts, the skills): plain `|` rows and
  `key: value` lines, so other tools can read them.
- **Controls:**
  - `NO_COLOR=1` or `GU_COLOR=never` turns color off; `GU_COLOR=always`
    forces it on, even through a pipe.
  - `GU_STATUS=1` adds `git status` for the repos a command touched. It's off by default.
- **Repo arguments:** a folder name under `$WORK` (`my-repo-1`), a path, or
  nothing for the repo you're in. `--all-repos` is every repo under `$WORK`
  (see Scope and options).

## Commands

| Command | Alias | What it shows or does |
|---|---|---|
| `gu ws [repo...] [--all-repos] [--fetch] [--all] [--plan]` | `gu-ws`, `gu-status-all` | One row per repo: branch, upstream, behind/ahead, default branch, dirty and untracked counts, stash, operation in progress, last commit and notes (`LOCKED`, `no-upstream`, submodule drift). `--plan` adds the bucket `/gu-update` uses |
| `gu ctx [repo] [--no-fetch] [--no-gh]` | `gu-ctx` | Everything about one repo: identity, branch and sync, worktree name, changed files, unpushed commits, submodules, its PR, branch protection, guides, templates, CI, commit style |
| `gu prs [--mine\|--review\|--here]` | `gu-prs` | PR lists: yours (default), waiting for your review, or (`--here`) this repo's open PRs with CI, review and mergeability. `--here` rather than `--repo`, which stays the GitHub `owner/name` selector |
| `gu pr [number\|branch\|url]` | `gu-pr` | One PR: state, CI (failing and pending names), review, mergeability, behind, unresolved threads, allowed merge methods |
| `gu ci [pr\|--run ID\|--branch B]` | `gu-ci` | Failing CI: the first errors from GitHub Actions logs, links for other CI, and whether the same check is flaky on the default branch |
| `gu threads [number] [--all]` | `gu-threads` | Unresolved review threads: thread id, comment id, path:line, author, text |
| `gu br [--list\|--switch\|--create\|--delete] [repo] [--repo R]` | `gu-br` | Branches. `list` is the inventory below; `switch <b>` moves HEAD (carrying uncommitted changes, and creating a local tracking branch for a remote-only one); `create <b> [--from REF]` cuts from `origin/<default>` without pushing; `delete <b>... [--remote --yes] [--force]` deletes only what is provably merged and keeps the rest |
| `gu branches [repo] [--base B] [--all]` | `gu-branches` | The same command as `gu br list`, under its older name: merged, squashed, gone, unpushed and remote-only branches, with ahead/behind, last commit and PR. `--all` adds a `where` column and the branches the kinds skip |
| `gu lock [repo...] [--all-repos] [--status] [--level git\|files\|full]` | `gu-lock`, `gu-lock-all` | Lock repos against accidental commits, branch switches, pulls and pushes (fetch still works). `--status` is the `locks` report |
| `gu unlock [repo...] [--all-repos]` | `gu-unlock`, `gu-unlock-all` | Undo `lock` exactly |
| `gu locks [repo...] [--all-repos]` | `gu-locks`, `gu-locks-all` | Which repos and submodules are locked, since when and why. The same report as `gu lock --status` |
| `gu push [repo] [--message TEXT]... [--branch NAME] [--path P]... [--staged-only] [--sync rebase\|merge\|none] [--to-default] [--no-fetch] [--dry-run]` | (none; `gu-push` is a command of its own) | Commit the working tree and push it to a safe branch. Fast-forwards a branch that is behind before committing, creates `--branch` from HEAD carrying the work, stages only tracked changes unless a path is named, and refuses rather than guesses: the default or a protected branch, a locked repo, an operation in progress, `upstream GONE`, a secret in the staged diff, a README gap on the default branch, a submodule whose gitlink this commit would record with unpushed commits, and a diverged branch without `--sync` (or `-f`). `--dry-run` prints the plan and changes nothing. Exit: 0 done, 1 bad usage, 2 refused, 4 needs you (sandbox or auth), 5 conflict |
| `gu readme [range] [--staged] [repo]` | `gu-readme` | README/docs check for a change: `MISSING` (new names not documented), `STALE` (removed names still mentioned), `BROKEN` links |
| `gu release [repo] [--target B]` | `gu-release` | Last tag, what merged since, grouped release notes and the suggested next version. Advisory `WARN <name>: <why>` lines, read from `origin/<target>`: `default-branch` (the target is not `main`/`master`, or `origin/HEAD` is a `feature/*`, `claude/*` or `fix/*` branch) `no-ci` (no `.github/workflows/*.yml` or `*.yaml`), `version-mismatch` (the version files disagree) and `version-not-bumped` (none says the suggested version). `version-files: path=value ...` lists what it read: `pyproject.toml` `[project].version`, `__version__` in `src/*/__init__.py` or `*/__init__.py`, `package.json` `"version"`, `Cargo.toml` `[package].version` and `VERSION`, parsed with grep, sed and awk only so it runs where python is 3.6. They never stop the command |
| `gu auth` | `gu-auth` | gh and git authentication: accounts, token state, scopes, credential helper, with a diagnosis |
| `gu worktree [--list\|--add\|--move\|--remove\|--cleanup\|--reset]` | `gu-worktree`, `wt` | Worktrees in `<repo>/.claude/worktrees`. `--list`, `--cleanup` and `--reset` take the scope above (`--all-repos`); `--add`, `--move` and `--remove` name one repo or path. See [Worktree flow](worktree-flow.md) |
| `gu fork [--status\|--wire\|--pull\|--land\|--send\|--forks\|--take] [repo]` | `gu-fork` | A fork and its original: what each lacks, the `upstream` remote, sync and send branches in worktrees, fast-forward landing. See [Forks](fork.md) |
| `gu update [--ff\|--default\|--stash-pull] [repo] [--recursive\|-r <depth>]` | (none) | One safe update step. After a fast-forward it updates `<depth>` levels of submodules: `0` none (the default), `1` the repo's own, `2` those plus theirs, `-1` every level (also `--depth=<n>`). Anything left over - below the depth, dirty, unpushed, conflicted, uninitialized - is never touched and always named. `gu-update` (a command of its own) runs the whole update; use that instead |

## Aliases by skill

Each `/gu-<skill>` skill in Claude Code has a shell alias of the same name, where
one command is what that skill looks at first. Run it to see what the skill would
start from.

| Skill | Shell alias | Runs |
|---|---|---|
| `/gu-status` | `gu-status` | `gu ws` (this repo) |
| `/gu-status-all` | `gu-status-all` | `gu ws --all-repos` |
| `/gu-update`, `/gu-update-all` | `gu-update`, `gu-update-all` | the `gu-update` command (not an alias of `gu`) |
| `/gu-push` | `gu-push` | the `gu-push` command (not an alias of `gu`) |
| `/gu-pr-status` | `gu-pr-status` | `gu prs --here` |
| `/gu-pr-status-all` | `gu-pr-status-all` | `gu prs --mine` |
| `/gu-pr-review` | `gu-pr-review` | `gu prs --review` |
| `/gu-merge` | `gu-merge` | `gu prs --here` |
| `/gu-actions` | `gu-actions` | `gu ci` |
| `/gu-br` | `gu-br` | `gu br` (= `gu br --list`) |
| `/gu-repo` | `gu-repo` | `gu ctx` |
| `/gu-lock`, `/gu-unlock` | `gu-lock`, `gu-unlock` | `gu lock`, `gu unlock` |
| `/gu-lock-all`, `/gu-unlock-all` | `gu-lock-all`, `gu-unlock-all` | the same, `--all-repos` |
| `/gu-release` | `gu-release` | `gu release` |
| `/gu-auth` | `gu-auth` | `gu auth` |
| `/gu-worktree` | `gu-worktree` (or `wt`) | `gu worktree` |
| `/gu-worktree-all` | `gu-worktree-all` | `gu worktree --list --all-repos --fetch --gh` |
| `/gu-fork-sync` | `gu-fork-sync` | `gu fork --status` |

`/gu-pr-create`, `/gu-pr-feedback` and `/gu-issues` have no alias: they mostly
run `git` and `gh` actions. Their facts come from `gu-ctx`, `gu-pr` and
`gu-threads`. `/gu-push` has `bin/gu-push`, a command of its own like
`gu-update` (one confirmation, or none with `-f`), rather than an alias.
Neither `/gu-br-all`, `/gu-push-all` nor `/gu-fork-sync-all` has one:
each loops a single-repo command and decides per repo, which is the skill's job.

## Examples

```bash
gu-status
```

```bash
gu-ctx my-repo-1
```

```bash
gu-pr-status
```

```bash
gu-pr 12
```

```bash
gu-ci 12
```

```bash
gu-lock my-repo-2 --reason "tapeout freeze"
```

```bash
gu-status-all
```

```bash
gu-br --switch main
```

```bash
gu-push -n
```

```bash
gu-push -f -m "fix the login timeout"
```

## Notes

- Commands that ask GitHub (`prs`, `pr`, `ci`, `threads`, and the PR columns of
  `br`/`branches` and `worktree`) need `gh` signed in. `gu-auth` explains what's wrong
  when they fail.
- Inside Claude Code's sandbox, `gh` needs
  `sandbox.enableWeakerNetworkIsolation` (set in `claude/settings.json`), and
  writes to other repos' `.git` are blocked. `gu` then prints the exact
  command for you to run with `!`.
- `--repo` means two things, on purpose. In `gu br` it is a **local** repo (a folder name
  under `$WORK`, or a path), like the positional argument every command takes. In `gu pr`,
  `gu prs`, `gu ci` and `gu threads` it is a GitHub `owner/name`, because those pass it
  straight to `gh`, whose own flag is spelled the same. `gu br` refuses an `owner/name` (and
  `-R`) with that difference spelled out rather than guessing which you meant. This is why
  `gu prs`' third mode is `--here` and not `--repo`, and why the scope flag is `--all-repos`.
- Aliases load in interactive shells only. From scripts, call `gu <command>`.
