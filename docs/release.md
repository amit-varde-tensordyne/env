# Releases and pinning

[← README](../README.md)

This repo is consumed in three ways: cloned by `bootstrap.sh`, forked
([Forks](fork.md)), or kept as a **git submodule** by another repo that layers
its own machine config on top. The third way needs a version to hold still,
which is what a release is for.

A release here is **one annotated tag plus one GitHub release**. Other repos
pin the tag. Cutting a release also opens one pull request, `Release vX.Y.Z`,
whose only change is [`CHANGELOG.md`](../CHANGELOG.md): the pull requests in
this release, each with its title, number, link, merge date and the
description copied from the pull request. The script waits until the required
checks have finished, merges that pull request, and tags the merge commit.
There is no `VERSION` file. The tag is still the version a pin checks.

| I want to | Run |
|---|---|
| Cut a release | `./create_release.sh` (from `main`, clean, in sync) |
| See what it would do, change nothing | `./create_release.sh -n` |
| Pin this repo into another repo | `pin-env-repo.sh add --latest --commit` |
| Check a pin is what it claims | `pin-env-repo.sh verify` |

Settings for both live in [`release.yaml`](../release.yaml). The repo slug and
the release branch do not: they are `ENV_REPO` and `ENV_BRANCH` in
[`env.conf`](../env.conf), which is this repo's one source of truth for both.

---

## Cutting a release

```bash
./create_release.sh -n
```

That runs every gate and prints the version it would cut, the changelog, the
notes, and the exact `git`, `gh pr` and `gh release create` commands. It writes
the notes under `.git` and does not commit, push, or open the pull request
(see [Where the state lives](#where-the-state-lives)). Then:

```bash
./create_release.sh
```

It asks before the pull request, before the merge, before the tag, before the
tag push, and before the GitHub release. Each answer defaults to carrying on
except the tag push.

The version comes from the pull requests in this release. Pass them with
`--pr 12, 34` (spaces and `#` are fine). With no `--pr`, the set is every
pull request merged after the newest merged pull request titled
`Release vX.Y.Z`. That pull request is not included. When the repo has never
had one, the set is what it used to be: pull requests merged since the last
tag, or all of them when there is no tag. A title or label saying `BREAKING`
or `feat!:` is a major, `feat`/`add`/`new` or a `feature`/`enhancement` label
is a minor, anything else is a patch. With no previous release it uses
`first_version` from `release.yaml`. Override the version with
`--version v1.4.0`.

`CHANGELOG.md` gets one section per release. Under Features (and under
Breaking, Fixes and Other) each pull request is one line — title, `#number`,
link, merge date — and the description under it, copied from the pull
request's `What this changes`, `Summary`, `The feature` or `The bug` section.
The tag message and the GitHub release body stay the grouped notes.

`-y` answers the pull request, the merge, the tag and the GitHub release with
yes. The tag push still stops unless `--allow-push` is given too. After the
pull request is open the script polls until every required check has finished.
A check that is still running does not hit a timeout. A failed check leaves
the pull request open; a re-run waits on that same pull request instead of
opening another.

### The gates, and why each is there

They all run before anything is created. The worktree gate goes first and stops
the run on its own — everything after it is about a specific commit, and there
is no commit to speak of until the tree is clean and in sync. The rest collect
their findings and the script reports them together, so one run tells you
everything else that is wrong.

| Gate | What it requires | Why |
|---|---|---|
| worktree | On `main`, clean, no operation in progress, exactly `origin/main` | A tag must name a commit everyone else can fetch. The script never stashes your changes |
| scan | `bin/env-scan` clean | This repo is public. **There is no flag that skips this one** ([Privacy](privacy.md)) |
| lint | `bash -n` and `shellcheck --severity=error` over `scripts/shell-files.sh` | Cheap, and it catches a break in the working tree that a CI run from an hour ago never saw |
| gate guards | `check-helper-drift.sh` and `test-shell-files.sh` | The guards on the two gates above: without them a lint gate can go green while checking nothing |
| ci | A completed, successful run of `release.workflow` for **the exact commit being tagged** — any of its runs, where it has several. A run that is queued or still going is **waited out**, for up to `release.ci_wait_seconds` (30 minutes) | CI is the test gate. It runs the suite on Linux *and* macOS, and a CI verdict binds the commit; a local run only binds your working tree on one OS |
| readme | `gu readme` over `<last tag>..origin/main` | The README rule in the `gu-*` conventions. **Advisory**: it reports and asks, and a docs heuristic can never block a release |

Untracked `.agents/` and `skills-lock.json` are the exception. They are a local
AI Hero install, not part of the commit being tagged, so the script moves them
aside for the worktree gate and puts them back before the release pull request.
It also puts them back if the run stops earlier. Any other change still has to
be committed or set aside by you.

`--local-tests` adds the whole of `tests/` on top. It is off by default because
CI already ran it on both platforms for this commit, and running it here is
slower and strictly weaker.

Each escape hatch names what it skips — `--skip-ci`, `--skip-lint`,
`--skip-readme` — so there is no blanket `--force`. `--skip-ci` prints the SHA
that is going out ungated.

### Waiting for CI

CI is the one gate you cannot fix, only outlast: this repo's runs take about
twenty minutes, most of it the macOS leg sitting in a runner queue. So the `ci`
gate **waits**, by default, for `release.ci_wait_seconds` (30 minutes), asking
GitHub every `release.ci_poll_seconds` and printing a line a minute so a long
wait never looks hung. Cutting a release a minute after a merge now works: the
local gates run once, and the script holds until the verdict arrives.

**The wait is not a skip.** It waits only while a run is *unfinished*. A red
run, and a commit CI has never seen, are refused on the first look, as they
always were — time cannot change either answer. `--skip-ci` remains the only
way past the gate, and it still prints the SHA going out ungated.

### More than one run for the commit

A commit can carry several runs of one workflow: a re-run, or a
`workflow_dispatch` fired on top of the run the push made. The gate asks
whether **this commit** passed, so among its runs it prefers, in order:

1. a **green** one — it answers the question whatever landed afterwards: same
   commit, same tree, and the suite already said yes
2. one **still going** — worth waiting for
3. a **red** one

So a cancelled dispatch after a green push run no longer refuses a commit the
suite has passed. Nothing is hidden: when a commit has more than one run, the
gate prints every one of them, newest first, above its verdict.

| You want | Pass |
|---|---|
| a longer or shorter wait, once | `--wait-ci=SECONDS` |
| the configured wait, where the repo has set the budget to 0 | `--wait-ci` |
| no wait: refuse at once while CI is going | `--no-wait-ci` |
| no wait, for every run in this repo | `release.ci_wait_seconds: 0` |

`./create_release.sh --list-gates` prints the budget this invocation will use.
`--wait-ci` together with `--skip-ci` is bad usage (exit 2): one waits for the
verdict, the other does not ask for it.

The wait applies to `-n/--dry-run` too — the gate only reads — and to `-y`,
with no tty, and in CI. **If you wrap this script in a job with a timeout of
its own, that job can now block for up to the budget before the same exit 1 it
used to give in seconds.** Pass `--no-wait-ci`, or set the budget to 0.

### Unattended runs

`-y` answers every prompt with its default **except the push**, which stops and
prints the command to resume with. That is deliberate: a pushed tag is what
other repos pin, so it is never moved or deleted afterwards, and a run with
nobody watching has to say so explicitly:

```bash
./create_release.sh -y --allow-push
```

---

## Where the state lives

Everything is in git and on GitHub. There is no state file to corrupt, and
nothing to clean up after a failure.

The generated notes, at `<git-common-dir>/env-release/notes-<tag>.md`, are
inside `.git` on purpose. They cannot be committed by accident, the scan can
never see them, and a re-run after a half-finished release finds the same notes
instead of asking GitHub again. `pr-num-<tag>` in that same directory is the
number of the release pull request this machine opened. An open pull request,
or a merged one that was never tagged, is resumed from that file: a re-run
does not open a second pull request.

So if that file is gone, or the tag was pushed from another machine, a plain
re-run will not pick the release up. Name it and it will:

```bash
./create_release.sh --version v0.1.0
```

That rebuilds the notes over what the tag describes and creates only the
release; it never re-tags.

## Failure and recovery

A re-run is idempotent: it works out which steps already happened and offers to
finish only the rest.

| Phase | How it fails | What it leaves behind | How to recover |
|---|---|---|---|
| Preflight | Missing `git`/`gh`, unreadable config; a bad flag exits 2 | nothing | fix it, run again |
| Resume check | Refuses an inconsistent tag/release state | nothing | follow the one-line fix it prints |
| Worktree | Wrong branch, dirty, untracked files, operation in progress, out of sync | a `git fetch` ran; nothing else | commit or set aside your changes, `gu update`, run again |
| Scan | Any finding | nothing | remove it, or mark a false positive with an `env-scan:ignore` comment, commit, let CI run |
| Lint | A parse or shellcheck error, each file named | nothing | fix it. `--skip-lint` is honest only on a machine without `shellcheck` |
| Gate guards | A guard failed | each test cleans up its own temp dir | fix it |
| CI | No run for this commit, or no green one among its runs | nothing | fix CI, or push the commit. Neither is waited out: the run URL and a `gh run view --log-failed` are in the message |
| CI | Still running when the budget ran out | nothing | run it again when CI is green — the message carries `gh run watch`. Or raise `release.ci_wait_seconds` / pass `--wait-ci=SECONDS` |
| CI | You pressed Ctrl-C during the wait | nothing | run it again. The wait happens before anything is created, so an interrupted wait leaves no tag, no notes and nothing on GitHub |
| CI | A run exists but the list has not caught up | nothing | nothing: it is waited out like any unfinished run. `gh run list` is served from an index that lags a just-finished run by a minute or two, so the gate asks the commit's check suites, and an unfinished suite means CI is under way. With `--no-wait-ci` it refuses instead — and `--skip-ci` is the wrong answer here either way: the tests did run |
| README | Never fails | nothing | answer `n` and fix the docs, or `y` to carry on |
| Version | A malformed `--version`, or one that is not newer than the last release | nothing | pass a different `--version` |
| Notes | Empty notes, or you declined them | the notes file | edit it, re-run with `--notes-file <path>` |
| Pull request | You declined, or `gh pr create` failed | a local `release/vX.Y.Z` branch, maybe pushed | run again. If the branch is already pushed it opens the pull request and does not commit a second changelog |
| Checks | A required check failed, or you stopped the wait | the pull request stays open | fix the check, or just run again. It waits on that same pull request. The wait has no timeout while a check is still running |
| Merge | `gh pr merge` failed, or you declined | the pull request stays open | run again and it merges, then tags |
| Tag | `git tag` failed, or you declined | the pull request is already merged; a local tag if `git tag` succeeded | `git tag -d <tag>` drops a local tag. The changelog on the default branch stays; the next step is still the tag |
| **Push** | You declined, or `-y` without `--allow-push` | the local tag. The release pull request is already merged, so the default branch moved | run again and it resumes **at the tag push**. To abandon the tag: `git tag -d <tag>` |
| Release | `gh release create` failed | the tag is on origin, no release | run again and it creates **only the release**. The exact `gh` command is in the message. If the notes file is gone, say `--version <tag>` |
| Done | – | tag and release published, one line in `~/.setup-env.log` | a mistake after this point is fixed with the **next patch release** |

Two things the script will never do, whatever you pass it:

- **Move or delete a tag that is on origin.** Anyone who pinned it would get a
  different release under the same name. If the local and the remote tag
  disagree it stops and prints the one safe local fix.
- **Force anything.** No `--force`, `--admin`, `--no-verify`, `reset --hard`,
  `tag -f` or `push -f`. `tests/test-create-release.sh` greps for them.

---

## Pinning this repo into another repo

From inside the other repo:

```bash
pin-env-repo.sh add --latest --commit
```

That adds this repo as a submodule, parks it on the newest release tag, stages
the gitlink and — with `--commit` — commits it. Without `--commit` it stops at
the staged index and prints the commit to make. `--release v0.2.0` pins an
exact version, and `--path NAME` puts it somewhere other than `env`.

```bash
pin-env-repo.sh                 # what is pinned here
pin-env-repo.sh list --fetch    # the releases available, pinned one marked
pin-env-repo.sh move --release v0.2.0
```

`move` refuses a submodule with local changes or with commits that are on no
remote, rather than stranding that work. It never discards anything.

`env-doctor` recognises a submodule checkout and says to update it from the
superproject ([Setup](setup.md#checking-a-machine)).

### Why there is no pin file

Git already records the pin in two places that cannot disagree with reality:
`.gitmodules` holds the path and url, and the committed tree holds the gitlink
(mode `160000`). A third copy holding the tag *name* could drift from the
gitlink — and then `verify` would be checking a file against itself instead of
auditing the pin. The tag name is derived instead: from the submodule when it
is checked out, from the remote when it is not.

`release.yaml`'s `pin.path` is a default for the command line, not a record of
anything.

### Auditing a pin

```bash
pin-env-repo.sh verify
```

It prints `ok` / `warn` / `FAIL` lines like `env-doctor` and exits 1 on any
`FAIL`, so it belongs in the consuming repo's own CI:

```yaml
      - uses: actions/checkout@v4
        with:
          submodules: false
      - name: the env pin is a real release
        run: bash env/bin/pin-env-repo.sh verify
```

`submodules: false` is deliberate — `verify` works with the submodule
uninitialized, reading the tags from the remote, which is both faster and a
stronger check: it never trusts the checkout. It fails when

- the committed gitlink is not the commit of any release tag,
- that tag is **lightweight** rather than annotated (a lightweight tag can be
  moved with no trace, so it is not a release),
- or the submodule is checked out at something other than the gitlink.

A repo that deliberately pins a plain commit rather than a release passes
`--allow-untagged`, which turns the first of those into a warning.

Nothing in `pin-env-repo.sh` needs the GitHub CLI: releases are read as tags
with `git ls-remote`, so a consumer needs nothing but git. It also runs
straight out of the submodule, which is the state a colleague who only cloned
your repo is in:

```bash
bash env/bin/pin-env-repo.sh verify
```

---

## Notes on the names

`create_release.sh` is the one underscore-named script outside `tools/`;
everything else in `bin/`, `scripts/`, `tests/` and the repo root is
hyphen-cased. It is spelled that way on purpose, to match the release script in
the author's other repos — so please do not "fix" it, because the name is
documented here and in `README.md`.
