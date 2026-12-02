# Releases and pinning

[← README](../README.md)

This repo is consumed in three ways: cloned by `bootstrap.sh`, forked
([Forks](fork.md)), or kept as a **git submodule** by another repo that layers
its own machine config on top. The third way needs a version to hold still,
which is what a release is for.

A release here is **one annotated tag plus one GitHub release**. There is no
`VERSION` file, no `CHANGELOG` and no bump commit: git tags are the only
version source of truth, so cutting a release changes no tracked file and
there is nothing that can drift out of step with the tag.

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

That runs every gate and prints the version it would cut, the notes it
generated and the exact `git tag`, `git push` and `gh release create` commands.
It writes one file and touches nothing else (see
[Where the state lives](#where-the-state-lives)). Then:

```bash
./create_release.sh
```

It asks three times — before the tag, before the push, and before the release —
and each answer defaults to carrying on except the push.

The version comes from the pull requests merged since the last tag: a title or
label saying `BREAKING` or `feat!:` is a major, `feat`/`add`/`new` or a
`feature`/`enhancement` label is a minor, anything else is a patch. With no
tags at all it uses `first_version` from `release.yaml`, so the first release is
a deliberate choice rather than whatever the bump rules make of an empty
history. Override it any time with `--version v1.4.0`.

The notes are the same grouped draft `gu release` shows — Breaking, Features,
Fixes, Other — and become both the tag message and the release body.

### The gates, and why each is there

They all run before anything is created. The worktree gate goes first and stops
the run on its own — everything after it is about a specific commit, and there
is no commit to speak of until the tree is clean and in sync. The rest collect
their findings and the script reports them together, so one run tells you
everything else that is wrong.

| Gate | What it requires | Why |
|---|---|---|
| worktree | On `main`, clean, no operation in progress, exactly `origin/main` | A tag must name a commit everyone else can fetch. The script never stashes for you |
| scan | `bin/env-scan` clean | This repo is public. **There is no flag that skips this one** ([Privacy](privacy.md)) |
| lint | `bash -n` and `shellcheck --severity=error` over `scripts/shell-files.sh` | Cheap, and it catches a break in the working tree that a CI run from an hour ago never saw |
| gate guards | `check-helper-drift.sh` and `test-shell-files.sh` | The guards on the two gates above: without them a lint gate can go green while checking nothing |
| ci | A completed, successful run of `release.workflow` for **the exact commit being tagged** | CI is the test gate. It runs the suite on Linux *and* macOS, and a CI verdict binds the commit; a local run only binds your working tree on one OS |
| readme | `gu readme` over `<last tag>..origin/main` | The README rule in the `gu-*` conventions. **Advisory**: it reports and asks, and a docs heuristic can never block a release |

`--local-tests` adds the whole of `tests/` on top. It is off by default because
CI already ran it on both platforms for this commit, and running it here is
slower and strictly weaker.

Each escape hatch names what it skips — `--skip-ci`, `--skip-lint`,
`--skip-readme` — so there is no blanket `--force`. `--skip-ci` prints the SHA
that is going out ungated.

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

The one exception is the generated notes, at
`<git-common-dir>/env-release/notes-<tag>.md` — inside `.git` on purpose. It
cannot be committed by accident, the scan can never see it, and a re-run after
a half-finished release finds the same notes instead of asking GitHub again.
Its presence is also what tells the script that *this machine* started a
release that did not finish: a tag on origin with no GitHub release is
otherwise just a tag somebody made — a `--tag-only` release, or one from before
this script existed — and publishing a release for it would be inventing one.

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
| CI | No run for this commit, still running, or red | nothing | wait, or fix CI. The run URL is in the message |
| CI | A run exists but the list has not caught up | nothing | wait a minute and run again. `gh run list` is served from an index that lags a just-finished run by a minute or two, so the gate asks the commit's check suites before it will say CI has not run. `--skip-ci` is the wrong answer here: the tests did run |
| README | Never fails | nothing | answer `n` and fix the docs, or `y` to carry on |
| Version | A malformed `--version`, or one that is not newer than the last release | nothing | pass a different `--version` |
| Notes | Empty notes, or you declined them | the notes file | edit it, re-run with `--notes-file <path>` |
| Tag | `git tag` failed, or you declined | a local annotated tag | `git tag -d <tag>` undoes it completely — nothing has left the machine |
| **Push** | You declined, or `-y` without `--allow-push` | the local tag; origin unchanged | run again and it resumes **at the push**. To abandon: `git tag -d <tag>` |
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
