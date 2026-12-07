# Changelog

## v0.2.0

### Features
- feat: add a reusable Claude pull request review workflow #29 https://github.com/amit-varde/env/pull/29 2026-12-07
- feat: open a release pull request before tagging #27 https://github.com/amit-varde/env/pull/27 2026-12-06
    - `create_release.sh` writes `CHANGELOG.md` and opens one pull request titled `Release vX.Y.Z` before it tags.
    - `--pr 12, 34` chooses the included pull requests. With no `--pr`, the set is everything merged after the last release pull request.
    - The script waits until the four required checks finish, merges that pull request, and tags the merge commit. A re-run finishes the same pull request instead of opening another.
- feat: add gu push, and a kit-wide -f that takes the defaults #24 https://github.com/amit-varde/env/pull/24 2026-12-05
    `gu push` — commit the working tree and push it to a safe branch, from a shell, a
    script or CI. Before this, `/gu-push` was the only skill in the kit doing its own
    git work: the steps lived as prose in `SKILL.md` and were reachable from nowhere
    else. `bin/gu-push` is its interactive side (plan → one question → act), and
    `gu push -f` does the whole thing with no questions.
    Second, `-f` (`--force-defaults`) — "don't ask me" — on **every** `gu` command.

### Fixes
- fix: the release query indexed the pull request number #28 https://github.com/amit-varde/env/pull/28 2026-12-07
    `./create_release.sh` can read the pull requests it is about to release, and an untracked local AI Hero install (`.agents/` and `skills-lock.json`) no longer fails the worktree gate. Those two paths are moved aside for the gate and put back before the release pull request, and also if the run stops earlier.
- fix: remove adopt-keys, export public keys through the one exporter #23 https://github.com/amit-varde/env/pull/23 2026-12-04
    Follow-on to #22. Stacked on `fix/ssh-pub-keys`, so until #22 merges this PR
    shows its commits too; afterwards only the one commit here remains.
- fix: export ssh public keys to ssh/pubkeys/<user>.<host>.<label>.pub #22 https://github.com/amit-varde/env/pull/22 2026-12-04
    Exported SSH public keys lived in **two** places with two naming schemes, and only one of
    them was ever read:
    | Before | Written by | Tracked? | Read by |
    |---|---|---|---|
    | `.ssh/keys/<label>-<alg>.pub` | `scripts/export-ssh-pub.sh` | committed | `ssh_authorize_keys`, `install-ssh-keys.sh` |
    | `ssh/<name>.pub` | `env-ssh.sh adopt-keys` | git-ignored | **nothing** |
    So a key adopted with `/env-ssh adopt-keys` was exported and still never reached
    `~/.ssh/authorized_keys`. And `.ssh/keys/amit-varde-rsa.pub` named the key's *algorithm*,
    which says nothing about which machine holds the matching private half.
- Fix the CI gate's blind spot and the lint-gate check's hidden dependency #15 https://github.com/amit-varde/env/pull/15 2026-12-03

### Other
- docs: add the changelog the release page links to #30 https://github.com/amit-varde/env/pull/30 2026-12-07
    `CHANGELOG.md` exists, with the `# Changelog` heading `create_release.sh` inserts each release under. The link in `docs/release.md` resolves.
- install-aihero-skills #26 https://github.com/amit-varde/env/pull/26 2026-12-06
    - Add `tools/install_aihero_scripts.sh` to install, update, reinstall, or uninstall five AI Hero skills in another git repo.
    - Keep it out of `INSTALL_ORDER`, so `tools/install.sh` does not run it on this machine.
    - Cover the modes in CI with a fake `npx`, and document the script in the setup guide and the README.
- aihero-based-repo-arch-review #25 https://github.com/amit-varde/env/pull/25 2026-12-06
    - Share one release-notes module and one release-tag module, so `gu release`, `create_release.sh`, and `pin-env-repo.sh` stop carrying their own copies of bump, grouping, tag peel, and version filter.
    - Let the update plan decide the bucket and the submodule depth, and parse submodule paths that contain spaces.
    - Lock required status checks against the ruleset payload GitHub receives, and share one answer for whether a path is the main checkout.
    - Make CI and the release lint gate both call `scripts/shell-files.sh --lint`, so the shellcheck flags live in one place.
- Make repository governance a file in the repo: rulesets and PR templates #21 https://github.com/amit-varde/env/pull/21 2026-12-03
    Repository governance stops being hand-configured in the GitHub UI and becomes
    version-controlled config: `gh/branchset_rules.yaml` plus `tools/gh_ruleset.sh`
    apply branch and tag rulesets to any repo, and `tools/gh_pr_template.sh`
    installs the pull request templates the same way.
- Wait out a CI run that has not finished, instead of refusing #20 https://github.com/amit-varde/env/pull/20 2026-12-03
- Label every repo the same way, and say plainly that gu works outside $WORK #19 https://github.com/amit-varde/env/pull/19 2026-12-03
- Make the tests gate name the check that failed, and test that gate #18 https://github.com/amit-varde/env/pull/18 2026-12-03
- Make a failing release-test check say why, not just which #17 https://github.com/amit-varde/env/pull/17 2026-12-03
- Point host-level links at the main checkout, not a temporary worktree #16 https://github.com/amit-varde/env/pull/16 2026-12-03

