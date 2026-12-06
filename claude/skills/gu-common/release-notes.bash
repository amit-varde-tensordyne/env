# shellcheck shell=bash
# =============================================================================
# File:        claude/skills/gu-common/release-notes.bash
# =============================================================================
#
# DESCRIPTION: The one answer to "what version and notes do these rows imply?"
#   Sourced by cmd/release.sh and by create_release.sh. It lives inside
#   gu-common, not lib/, because ~/.claude/skills/gu-common is a link and a
#   path that climbs out of that link does not land in this checkout.
#   create_release.sh reaches it by the checkout path; `gu release` reaches
#   it as a sibling of cmd/.
#
#   Rows are "number|title|labels", one per line, the same record both callers
#   already build. A number of "-" is a commit subject with no pull request.
#
#   The first release is first_version, not a bump applied to 0.0.0. A later
#   release strips tag_prefix and bumps. Both come from the repo's
#   release.yaml when it has one, so a suggestion and the notes on the tag
#   cannot pick different prefixes.
#
# FUNCTIONS:
#   release_notes_bump ROWS          -> major, minor, or patch
#   release_notes_render ROWS        -> the Breaking / Features / Fixes / Other
#                                       notes
#   release_notes_next LAST PREFIX FIRST ROWS
#                                    -> "VERSION REASON", or return 1 when LAST
#                                       is not PREFIX + X.Y.Z
#   release_notes_settings TOP       -> "PREFIX FIRST". release.yaml in TOP
#                                       when this checkout can read it, else
#                                       "v 0.1.0"
#
# =============================================================================

# release_notes_bump ROWS -> major, minor, or patch. Patch unless a row says
# otherwise. The two patterns are the whole rule: a breaking marker wins, then
# a feature marker, and everything else is a patch.
release_notes_bump() {
    local prs="$1" bump=patch
    printf '%s\n' "$prs" | grep -qiE '\|[a-z]+(\([^)]*\))?!:|BREAKING|\|.*breaking' && bump=major
    [ "$bump" = patch ] && printf '%s\n' "$prs" | grep -qiE '^[^|]*\|(feat|add|new)|\|.*(feature|enhancement)' && bump=minor
    printf '%s\n' "$bump"
}

# release_notes_render ROWS -> the notes body. Empty input prints nothing.
release_notes_render() {
    printf '%s\n' "$1" | awk -F'|' '
      { t=$2; n=($1=="-")?"":" (#"$1")"; s=tolower($2); lb=tolower($3)
        if (lb ~ /breaking/ || s ~ /^[a-z]+(\([^)]*\))?!:|breaking/) b=b"- "t n"\n";
        else if (lb ~ /feature|enhancement/ || s ~ /^(feat|add|new|introduce)/) f=f"- "t n"\n";
        else if (lb ~ /bug/ || s ~ /^(fix|revert)/) x=x"- "t n"\n"; else o=o"- "t n"\n" }
      END { if(b)printf "## Breaking\n%s",b; if(f)printf "## Features\n%s",f; if(x)printf "## Fixes\n%s",x; if(o)printf "## Other\n%s",o }'
}

# release_notes_next LAST PREFIX FIRST ROWS -> "VERSION REASON".
# No last tag: FIRST, and the reason is "first release". The bump is not
# applied to an empty history. Return 1 when LAST is not PREFIX followed by
# X.Y.Z; the caller says what to do about that.
release_notes_next() {
    local last="$1" prefix="$2" first="$3" rows="$4" bump v M m p
    bump="$(release_notes_bump "$rows")"
    if [ -z "$last" ]; then
        printf '%s %s\n' "$first" "first release"
        return 0
    fi
    v="${last#"$prefix"}"
    case "$v" in
        [0-9]*.[0-9]*.[0-9]*) ;;
        *) return 1 ;;
    esac
    M="${v%%.*}"; p="${v##*.}"; m="${v#*.}"; m="${m%%.*}"
    case "$M$m$p" in *[!0-9]*|"") return 1 ;; esac
    case "$bump" in
        major) M=$((M + 1)); m=0; p=0 ;;
        minor) m=$((m + 1)); p=0 ;;
        *)     p=$((p + 1)) ;;
    esac
    printf '%s.%s.%s %s\n' "$M" "$m" "$p" "$bump"
}

# release_notes_settings TOP -> "PREFIX FIRST".
# Reads TOP/release.yaml through this checkout's release-conf when both exist.
# A repo with no release.yaml keeps the historical default, prefix v and
# first version 0.1.0, which is what `gu release` answered before it shared
# this module.
release_notes_settings() {
    local top="$1" here root
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)" || return 1
    root="$(cd "$here/../../.." && pwd)" || return 1
    if [ -f "$top/release.yaml" ] && [ -f "$root/lib/release-conf.bash" ]; then
        # shellcheck source=../../../lib/release-conf.bash
        source "$root/lib/release-conf.bash"
        printf '%s %s\n' "$(release_conf_require tag_prefix "$top/release.yaml")" \
                         "$(release_conf_require first_version "$top/release.yaml")"
        return 0
    fi
    printf '%s %s\n' v 0.1.0
}
