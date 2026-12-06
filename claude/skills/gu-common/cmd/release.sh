# shellcheck shell=bash  # sourced by bin/gu, so no shebang of its own
#: release [repo] [--target BRANCH] - last tag, what merged since, grouped notes draft and the suggested next version
# shellcheck source=../release-notes.bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/../release-notes.bash"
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
