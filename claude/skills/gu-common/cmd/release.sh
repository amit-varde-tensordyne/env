# shellcheck shell=bash  # sourced by bin/gu, so no shebang of its own
#: release [repo] [--target BRANCH] - last tag, what merged since, grouped notes draft and the suggested next version
# shellcheck source=../release-notes.bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/../release-notes.bash"

# Advisory lines, printed as "WARN <name>: <why>". None of them stops `gu release`;
# the skill reads them and decides. They read origin/<target>, the commit a tag
# would land on, never the working tree.

# release_warn_default_branch TOP TARGET -> a WARN default-branch line, or nothing.
# A release belongs on main (or master). Fires when the target is anything else,
# or when origin/HEAD - the branch GitHub serves by default - is a working branch
# (feature/*, claude/*, fix/*), even if --target main was given.
release_warn_default_branch() {
  local top="$1" target="$2" head why=""
  head=$(G "$top" symbolic-ref --short refs/remotes/origin/HEAD | sed 's#^origin/##')
  [ -n "$head" ] || head=$(G "$top" ls-remote --symref origin HEAD | sed -n 's#^ref: refs/heads/\([^[:space:]]*\).*#\1#p')
  case "$target" in main|master) ;; *) why="the target is $target, not main or master" ;; esac
  case "$head" in feature/*|claude/*|fix/*)
    why="${why:+$why; }origin's default branch is $head, a working branch" ;;
  esac
  [ -z "$why" ] || echo "WARN default-branch: $why. Make main the repo's default branch before tagging"
}

# release_warn_no_ci TOP REF -> a WARN no-ci line when REF has no workflow file.
release_warn_no_ci() {
  G "$1" ls-tree --name-only "$2" .github/workflows/ | grep -qE '\.ya?ml$' \
    || echo "WARN no-ci: $2 has no .github/workflows/*.yml, so nothing checks the commit you would tag"
}

main() {
  local repo="" target="" a
  while [ $# -gt 0 ]; do case "$1" in --target) target="$2"; shift ;; *) repo="$1" ;; esac; shift; done
  local top; top=$(resolve_repo "$repo"); cd "$top" || exit 1
  [ -n "$target" ] || target=$(default_branch "$top")
  G "$top" fetch --quiet --tags origin 2>/dev/null
  local last; last=$(git describe --tags --abbrev=0 "origin/$target" 2>/dev/null)
  kv target "origin/$target @ $(git rev-parse --short "origin/$target")"
  kv last-tag "${last:-none}$( [ -n "$last" ] && echo " ($(git log -1 --format=%cs "$last"))")"
  kv recent-tags "$(git tag --sort=-creatordate | head -5 | tr '\n' ' ')"
  release_warn_default_branch "$top" "$target"
  release_warn_no_ci "$top" "origin/$target"
  local range="origin/$target"; [ -n "$last" ] && range="$last..origin/$target"
  local subjects; subjects=$(git log --format='%s' --no-merges "$range")
  kv commits-since "$(printf '%s\n' "$subjects" | grep -c .)"
  [ -n "$subjects" ] || { echo "nothing to release"; return; }

  local since=""; [ -n "$last" ] && since="merged:>=$(git log -1 --format=%cs "$last")"
  local prs; prs=$(ghq pr list --state merged --base "$target" --limit 200 ${since:+--search "$since"} \
      --json number,title,labels --jq '.[] | "\(.number)|\(.title)|\([.labels[].name]|join(","))"' 2>/dev/null)
  [ -n "$prs" ] || prs=$(printf '%s\n' "$subjects" | sed 's/^/-|/; s/$/|/')   # no gh: fall back to commit subjects
  local settings prefix first suggested ver reason bump
  settings="$(release_notes_settings "$top")"
  prefix="${settings%% *}"; first="${settings#* }"
  if suggested="$(release_notes_next "$last" "$prefix" "$first" "$prs")"; then
    ver="${suggested%% *}"
    reason="${suggested#* }"
    kv suggested "$prefix$ver ($reason)"
  else
    bump="$(release_notes_bump "$prs")"
    kv suggested "($bump) - last tag isn't ${prefix}X.Y.Z; ask"
  fi
  echo "--- notes draft"
  release_notes_render "$prs"
}
