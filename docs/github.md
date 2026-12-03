# GitHub repo settings

Branch protection and pull request templates as files in the repo, applied by
two scripts. Governance you can review, reproduce on a fork, and audit — rather
than a page in the GitHub UI that nobody can diff.

| Path | What it is |
|---|---|
| `gh/branchset_rules.yaml` | The rulesets: what is protected and how |
| `gh/pr_templates.yaml` | Where each pull request template is installed |
| `gh/pull_request_template.md` | The default template, used for every PR |
| `gh/pull_request_feature_template.md` | The feature template |
| `gh/pull_request_bugs_template.md` | The bug-fix template |
| `tools/gh_ruleset.sh` | Applies the rulesets to a repo |
| `tools/gh_pr_template.sh` | Installs the templates into a repo |
| `lib/gh-conf.bash` | The one reader for both `gh/*.yaml` |
| `lib/yaml-subset.bash` | The one yaml parser, shared with `release.yaml` |

Neither script installs anything on this machine. They live in `tools/` beside
the installers but they are **not** `install_<name>.sh` per-tool installers:
`tools/install.sh` neither knows nor runs them, and they are not in
`INSTALL_ORDER`.

## Rulesets

Rulesets replace legacy branch protection. They are layered — one repo can
carry several at once, targeting branches, tags and pushes — and each is
applied by name.

```bash
./tools/gh_ruleset.sh --list
```

```bash
./tools/gh_ruleset.sh --enable-all --dry-run
```

```bash
./tools/gh_ruleset.sh --enable default_branch release_tags
```

| Flag | Action |
|---|---|
| `--repo TARGET` | The repo to act on: `owner/name`, a GitHub URL, or a local path. Default: the repo holding `$PWD` |
| `--enable NAME…` | Create or update these rulesets from the config |
| `--enable-all` | Every ruleset in the config |
| `--disable NAME…` | Delete these rulesets from the repo |
| `--disable-all` | Delete every ruleset the config names |
| `--list` | The config's rulesets, and whether each is on the repo |
| `--show NAME` | Print the JSON payload for one ruleset; contacts nobody |
| `--conf FILE` | Config to read (default: `gh/branchset_rules.yaml`) |
| `-n`, `--dry-run` | Print the method, endpoint and JSON; change nothing |
| `-y`, `--yes` | Accept every prompt |
| `-h`, `--help` | This, from the script's own header |

Exit codes: `0` done, nothing to do or declined; `1` a ruleset could not be
applied, or the config could not be read; `2` bad usage, or a ruleset name that
is not in the config.

### Only what you name

`--enable` creates or updates the rulesets you name and `--disable` deletes
them. A ruleset on the repo that the config does **not** mention is left
exactly as it is — `--list` reports it, and nothing here deletes it. There is
no mode that reconciles a repo down to the file, because that would remove what
someone added in the UI for a reason the file cannot know.

### What ships

| Ruleset | Target | Enforcement | What it does |
|---|---|---|---|
| `default_branch` | `~DEFAULT_BRANCH` | active | No deletion, no force push, a pull request with all four `ci` jobs green, stale approvals dismissed, conversations resolved. **Zero approvals required** — see below |
| `release_tags` | `refs/tags/v*` | active | A published tag cannot be moved or deleted |
| `naming_conventions` | `refs/heads/**` | **commented out** | Would report (not block) a branch name with no prefix, and a commit subject that is neither a conventional commit nor a merge. Not shipped — see below |
| `repo_hygiene` | push | **commented out** | Would block files over 25 MB, `.exe`/`.dmg`/`.zip`/`.jar`, and direct pushes to `.github/workflows/**`. Not shipped — see below |

### Required status checks name JOBS, not the workflow

`status_checks` lists the names of **check runs**, and a workflow's check runs
are named after its **jobs** — never after the workflow. `ci.yml` is
`name: ci`, but it produces four checks:

```
secret and PII scan
shell syntax and shellcheck
tests (ubuntu-latest)
tests (macos-latest)
```

Configuring `ci` there is satisfiable by nothing: the pull request sits at
`BLOCKED` with every job green and no way forward. That is not hypothetical —
it is how this was found, on the pull request that introduced these rulesets.

Do **not** confuse this with `release.workflow: ci` in
[`release.yaml`](../release.yaml), which is correct as written:
`create_release.sh` looks the workflow up through the Actions API, which does
key on the workflow's name. Two different lookups, two different names.

Because the matrix is expanded into the names, changing the `os` list or
renaming a job breaks the rule until `status_checks` follows.
`tests/test-yaml-subset.sh` expands `ci.yml`'s job names and compares, so the
drift fails in CI instead of on an unmergeable pull request.

### Why `default_branch` requires zero approvals

The `pull_request` rule is on: every change to the trunk goes through a pull
request, with every `ci` job green, stale approvals dismissed on a new push, and threads
resolved. The PR is the audit record. What is deliberately *not* required is an
approving review.

This repo has one maintainer, and **GitHub does not let an author approve their
own pull request**. `pr_required_approvals: 1` on a solo repo therefore buys no
review at all — it blocks the only maintainer from merging to their own trunk.
The usual fix is to add that maintainer to `bypass_actors`, which trades a rule
that was never enforceable for a permanent hole in the fence, and a bypass
actor is exactly what [Bypass actors start shut](#bypass-actors-start-shut)
exists to avoid.

Raise it to `1` on the day a second maintainer can approve, and not before. An
organization fork with reviewers should do exactly that.

`naming_conventions` ships as `evaluate` on purpose: it records what it *would*
have blocked without blocking anything. Read the rule insights in the GitHub UI
for a few days, then change `enforcement` to `active`. A naming regex turned on
blind is the one that stops a release at the worst moment.

### The two naming patterns, and why they read as they do

`branch_name_pattern` is `^[a-z][a-z0-9._-]*/.+` — *any* lower-case prefix,
then something after the slash. Deliberately not a list of prefixes: branches
here are named by whatever made them (`claude/*` from Claude Code, `send/*`
from [`/gu-fork-sync`](claude-skills.md), `cursor/*` from Cursor), and an
enumerated list breaks the day a new tool appears. What the rule actually
catches is the bare, prefixless branch name.

`commit_message_pattern` requires a conventional-commits subject **or** a
`Merge …` one. Two things to know:

- It is a **change of convention, not a description of history.** 3 of the
  first 60 commits on `main` match it; the rest are imperative sentence case. A
  ruleset only evaluates commits being pushed, so nothing in the past is
  affected — but this is the rule with the most to report before it is safe to
  move off `evaluate`.
- The `Merge …` arm is load-bearing. Pull requests here land as merge commits,
  and `Merge pull request #18 from owner/branch` can never match a conventional
  prefix, so without it the rule would flag every merge GitHub itself creates.

`tests/test-yaml-subset.sh` pins the shapes both patterns must accept — a
Claude Code branch, a Cursor branch, a fork-sync branch, a PR merge commit —
and the shapes they must reject. A pattern that fights the tooling is a rule
that gets switched off, so it is checked rather than reasoned about.

Worktrees need no pattern of their own. A worktree lives in
`.claude/worktrees/<name>` ([Worktree flow](worktree-flow.md)) but its *branch*
is whatever `gu worktree add -b` was given — in practice `claude/*` — so the
branch rule above already covers it, and no ruleset can see a directory path.

`release_tags` matters more than it looks: another repo pins this one as a
submodule at a release tag ([Releases](release.md)), so moving a published tag
breaks every consumer, and that is also the shape a supply-chain attack takes.

### Not every rule works on every repo

Push rulesets — the three `repo_hygiene` keys — are **organization-owned
repositories only**. On a user-owned repo the API refuses them, whatever their
`enforcement` is set to: the refusal happens when the ruleset is created, so
`enforcement: disabled` does not make a push ruleset installable here.

`amit-varde/env` is user-owned, so **`repo_hygiene` ships commented out** in
[`gh/branchset_rules.yaml`](../gh/branchset_rules.yaml) rather than active. The
alternative — shipping it active and letting it fail — would mean every
`--enable-all` on this repo ends in a reported failure and a non-zero exit,
which teaches the reader to ignore the exit code of a governance tool. The
block is kept in full as comments because the intent is part of the policy; an
organization fork uncomments it and runs:

```bash
tools/gh_ruleset.sh --repo <org>/<name> --enable repo_hygiene
```

`tests/test-gh-ruleset.sh` pins both halves of this: the push target is still
covered through a fixture, and a check fails if a push ruleset is ever
uncommented back into the shipped config.

**Metadata pattern rules are refused on this repo too**, and that was verified
against the live API rather than assumed. `--enable naming_conventions` on
`amit-varde/env` returns:

```
422 Validation Failed: Invalid rule 'branch_name_pattern'
```

It is the rule family, not our regexes and not `evaluate` mode:
`commit_message_pattern` on its own is refused, and so is `branch_name_pattern`
with `enforcement: active`. Metadata rules need an organization or a paid plan.
So `naming_conventions` ships commented out for the same reason as
`repo_hygiene`, and `tests/test-yaml-subset.sh` still pins both patterns by
stripping the comment prefix back into a config — which also proves the
commented block has not rotted.

Where a rule is refused for any of these reasons, the script reports GitHub's
own refusal with the ruleset name and carries on with the rest; it does not
hide the refusal or stop the run. The run exits 1, and names what landed and
what did not.

### Bypass actors start shut

Every ruleset ships with an empty `bypass_actors`. A bypass list is the hole in
the fence. To open one, add a list item `actor_type:actor_id:bypass_mode`:

```yaml
  bypass_actors:
    - RepositoryRole:5:always
    - Integration:12345:pull_request
```

`actor_type` is `RepositoryRole`, `OrganizationAdmin`, `Team` or `Integration`;
`bypass_mode` is `always` or `pull_request`. An app's numeric id comes from:

```bash
gh api repos/OWNER/REPO/installations --jq '.installations[].app_id'
```

Keep the list minimal — repository admins for emergencies, and a release bot
whose own commits the rules would otherwise block.

### Adding a rule

Rule key names **are** GitHub's own rule `type` values, so the mapping is one
to one and invents no vocabulary. Nested API parameters are flattened with a
prefix, because the config subset is two key levels: `pr_*` become the
`pull_request` rule's parameters, `status_checks*` the
`required_status_checks` rule's. The full key list is in
`gh/branchset_rules.yaml`'s own header, and `--show` prints exactly what a
given config produces.

An **unknown key is an error**, not a key that is ignored. A ruleset that
silently dropped `delteion: true` would leave a branch that only looks
protected, which is the whole failure this machinery exists to prevent. The
same goes for a boolean that is not `true` or `false`, a target that is not
`branch`/`tag`/`push`, and a ruleset whose every rule is off.

## Pull request templates

GitHub has two template mechanisms and this uses both:

- `.github/pull_request_template.md` — the **default**, filled in for every
  pull request with no action from the author
- `.github/PULL_REQUEST_TEMPLATE/*.md` — a **chooser**, reached by appending
  `?template=feature.md` to the compare URL

A chooser directory alone means no template is ever applied automatically,
which in practice means no template at all. So `default` goes to the file and
the rest go to the directory.

```bash
./tools/gh_pr_template.sh --list
```

```bash
./tools/gh_pr_template.sh --dry-run
```

```bash
./tools/gh_pr_template.sh --repo ~/work/some-repo
```

| Flag | Action |
|---|---|
| `--repo DIR` | A path inside the repo to install into. Default: the repo holding `$PWD` |
| `--template NAME` | Only this template. Repeatable. Default: all of them |
| `--list` | What would be installed where, and what is already there |
| `--branch NAME` | Branch to commit on |
| `--no-commit` | Write the files and stop (implies `--no-push`) |
| `--no-push` | Commit, but do not push |
| `--conf FILE` | Config to read (default: `gh/pr_templates.yaml`) |
| `-n`, `--dry-run` | Say what would change; change nothing |
| `-y`, `--yes` | Accept every prompt |
| `-h`, `--help` | This, from the script's own header |

Exit codes: `0` done, nothing to change or declined; `1` a refusal or a failed
step; `2` bad usage, or a template name that is not in the config.

It writes the files, commits them on a branch and pushes that branch. Opening
the pull request is left to [`/gu-pr-create`](claude-skills.md), which already
owns that step.

The branch is the current one when that is not the repo's default branch;
otherwise `branch_prefix` from the config, with `-2`, `-3` … if the name is
taken. It **never** commits to the default branch — these files land through a
reviewed pull request like any other change, which is rather the point.

Add a template by dropping the file in `gh/` and adding a section to
`gh/pr_templates.yaml`. The script carries no list of its own.

## The config format

Both `gh/*.yaml` files are **parsed, not sourced**, so they cannot run
commands. The parser is `lib/yaml-subset.bash`, shared with `release.yaml`'s
reader, and it accepts a deliberately small subset:

```yaml
name:                     # opens a ruleset or a template
  key: value              # one of its settings, two spaces in
  listkey:                # opens a list
    - item                # four spaces in, in file order
```

A value may be bare, `'single-quoted'` or `"double-quoted"`, and on a bare
value ` #` starts a trailing comment. **Quote every pattern** — a bare value
treats ` #` as a comment, and a value opening with `[ { & * | >` is refused as
yaml syntax, so a regex wants single quotes.

Never accepted: tabs, a third level of nesting, anchors, flow collections
(`{} []`), block scalars, duplicate keys, a reopened section, and empty values.
`key:` opens a section or a list and `key: ""` is refused, because once the
quotes come off the two are the same line.

Every line outside the subset is an **error naming the file and the line**,
never a line that is skipped.

### Why there is a parser at all

This repo's prerequisites are `git`, `curl`, `gh` and `sqlite3`. There is no
`yq`, and adding one would mean a `tools/install_yq.sh` for macOS plus four
Linux package managers plus an install step in both CI legs, in a repo whose
whole value is "clone it onto any machine and it works". `jq` is absent for the
same reason — JSON is read back with `gh --jq`. So the configs are restricted to
a subset `awk` can read exactly, and the subset is enforced rather than
assumed.

`lib/release-conf.bash` calls the parser with lists off, which is the subset
`release.yaml` has always had; `lib/gh-conf.bash` calls it with lists on.
`tests/test-yaml-subset.sh` checks both halves, and the lists-off half is the
regression guard that extracting the parser did not widen `release.yaml`'s
subset by accident.

## The repo slug is not in these files

`env.conf` is this repo's one source of truth for it (`ENV_REPO`), the same rule
`release.yaml` follows. `tools/gh_ruleset.sh` takes its target from `--repo` or
from the repo holding `$PWD`. A slug in a config file would be a second copy to
disagree with the first — and a governance change applied to the wrong repo.

## How these fail, and how you recover

**`gh_ruleset.sh`.** Each ruleset is applied on its own. One that GitHub refuses
is reported with the endpoint and GitHub's own message, and the remaining
rulesets still run; the closing summary names what landed and what did not, and
the exit status is `1`. There is no local state and nothing to roll back: a
ruleset either exists on GitHub or it does not. Applying by name is
create-or-update, so an **interrupted run is finished by repeating it**, and
repeating a finished run changes nothing.

**`gh_pr_template.sh`.** It refuses before touching anything if the target has
uncommitted changes in the paths it would write, or is mid-merge or mid-rebase.
Unrelated uncommitted work is not its business and does not stop it. An existing
template is backed up beside itself as `<file>.bak-<timestamp>` first, so the
previous text is never lost. A template whose content already matches is left
alone, so a second run after a failed push commits nothing new and just pushes.
It never uses `--force`, `--no-verify` or `--amend`: the pre-commit hook runs,
and an existing commit is never rewritten.

## First time on a repo

1. Read what you are about to apply:

```bash
./tools/gh_ruleset.sh --repo OWNER/NAME --enable-all --dry-run
```

2. Check your token can do it. Rulesets need admin rights on the repo:

```bash
gh auth refresh -s repo
```

3. Apply, then confirm from GitHub's side rather than from the script's output:

```bash
./tools/gh_ruleset.sh --repo OWNER/NAME --enable-all
```

```bash
gh api repos/OWNER/NAME/rulesets --jq '.[].name'
```

4. Install the templates, then open the pull request with `/gu-pr-create`:

```bash
./tools/gh_pr_template.sh --repo /path/to/that/repo
```

Try it against a throwaway repo first. A wrong ruleset on a public repo is
visible to everyone and annoying to undo — and `--disable-all` is the way back.
