# shellcheck shell=bash
# =============================================================================
# File:        lib/release-conf.bash
# =============================================================================
#
# DESCRIPTION: The one reader for release.yaml.
#   Sourced by create_release.sh and bin/pin-env-repo.sh, after
#   lib/common.bash (it calls die from there). Keep the parsing here and
#   nowhere else: two readers of one config file is two answers to the same
#   question.
#
#   Why a parser at all. This repo's prerequisites are git, curl, gh and
#   sqlite3 - there is no yq, and adding one would mean a tools/install_yq.sh
#   for macOS plus four Linux package managers and an install step in both CI
#   legs, in a repo whose whole value is "clone it onto any machine and it
#   works". So release.yaml is restricted to a subset awk can read exactly,
#   and the subset is enforced rather than assumed. See release.yaml for it.
#
#   Strict on purpose, unlike env_conf_get in lib/common.bash. That one
#   returns empty for a key it cannot find, which is right for optional shell
#   settings; here, a release that read "draft" from a typo is the exact
#   failure this file exists to prevent. Every unparseable line, duplicate
#   key, missing required key and non-boolean boolean stops the caller.
#
#   Holds no state: the file is re-parsed per call, which validates all of it
#   every time and leaves nothing to go stale. It is 50 lines of config.
#
#   Not named init-*, so env.sh's module loop does not source it into shells.
#
# FUNCTIONS:
#   release_conf_file                 Path of the release.yaml being read
#   release_conf_flat [FILE]          Every setting as "dotted.key<TAB>value"
#   release_conf_get KEY [FILE]       The value, or empty when the key is absent
#   release_conf_require KEY [FILE]   The value, or die when absent or empty
#   release_conf_bool KEY [FILE]      Exit 0 for true, 1 for false, die otherwise
#   release_conf_keys PREFIX [FILE]   Child key names under PREFIX, one per line
#
#   KEY is the dotted path: "tag_prefix", "release.draft", "pin.path".
#
# ENVIRONMENT:
#   RELEASE_CONF   Path of the release.yaml to read. Default: the one beside
#                  this library's checkout. Deliberately not $BU, which is a
#                  login-shell variable that can point at a different checkout
#                  entirely - the same reason dotfile_conf_file pins its own.
#
# EXIT CODES:
#   Never exits on its own; calls die (exit 1) on a bad file, a bad key or a
#   bad value, so the caller stops at the first problem rather than running a
#   release off a config it could not read.
#
# =============================================================================

if ! declare -F die >/dev/null 2>&1; then
    printf 'ERROR: lib/release-conf.bash must be sourced after lib/common.bash\n' >&2
    return 1 2>/dev/null || exit 1
fi

release_conf_file() {
    if [ -n "${RELEASE_CONF:-}" ]; then printf '%s' "$RELEASE_CONF"; return 0; fi
    local d
    d="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)" || return 0
    printf '%s' "$d/release.yaml"
}

# release_conf_flat [FILE] -> one "dotted.key<TAB>value" line per setting.
# The whole file is validated on every call, so a caller that reads one key
# still fails on a typo three sections below it.
release_conf_flat() {
    local f="${1:-}"
    [ -n "$f" ] || f="$(release_conf_file)"
    [ -f "$f" ] || die "release config not found: $f"
    _release_conf_parse "$f" || die "$f is not readable as release config"
}

# The parser. Prints "key<TAB>value" lines, or names the offending line on
# stderr and exits 3. One awk program, so the accepted subset is defined in
# one place and cannot drift between a reader and a validator.
_release_conf_parse() {
    awk -v file="$1" '
        BEGIN { SQ = sprintf("%c", 39) }       # a single quote, unwritable inside this program
        function fail(msg) {
            printf("%s:%d: %s\n", file, FNR, msg) > "/dev/stderr"
            bad = 1
            exit 3
        }
        # scalar VALUE -> the value, with quotes and any trailing comment
        # removed. Sets QUOTED so the caller can tell an explicitly empty
        # value ("key: \"\"", which is refused) from a key that opens a
        # section ("key:" with nothing after the colon at all).
        function scalar(s) {
            QUOTED = 0
            sub(/^[[:space:]]+/, "", s)
            if (substr(s, 1, 1) == "\"") {
                QUOTED = 1
                s = substr(s, 2)
                if (index(s, "\"") == 0) fail("unterminated double quote")
                return substr(s, 1, index(s, "\"") - 1)
            }
            if (substr(s, 1, 1) == SQ) {
                QUOTED = 1
                s = substr(s, 2)
                if (index(s, SQ) == 0) fail("unterminated single quote")
                return substr(s, 1, index(s, SQ) - 1)
            }
            if (match(s, /[[:space:]]#/)) s = substr(s, 1, RSTART - 1)
            sub(/[[:space:]]+$/, "", s)
            # A list item ("  - name") has no colon and is caught by the rule
            # below, so a leading "-" here is only ever a negative number.
            if (s ~ /^[[{&*|>]/) fail("anchors, flow collections and block scalars are not supported here")
            return s
        }
        index($0, "\t") > 0 { fail("tab character; indent with two spaces") }
        /^[[:space:]]*$/    { next }
        /^[[:space:]]*#/    { next }
        {
            indent = match($0, /[^ ]/) - 1
            if (indent != 0 && indent != 2) fail("indent must be 0 or 2 spaces, not " indent)
            body = substr($0, indent + 1)

            colon = index(body, ":")
            if (colon == 0) fail("no \":\" - every line is \"key: value\" or \"key:\"")
            key = substr(body, 1, colon - 1)
            if (key !~ /^[A-Za-z_][A-Za-z0-9_-]*$/) fail("not a key name: \"" key "\"")
            val = scalar(substr(body, colon + 1))

            if (val == "" && QUOTED) fail("\"" key "\" has an empty value; give it a value or remove the key")
            if (val == "") {
                if (indent != 0) fail("\"" key "\" has no value, and only a left-margin key opens a section")
                if (key in opened) fail("section \"" key "\" is already open above")
                opened[key] = 1
                section = key
                next
            }
            if (indent == 0) {
                full = key
                section = ""
            } else {
                if (section == "") fail("\"" key "\" is indented but no section is open above it")
                full = section "." key
            }
            if (full in seen) fail("duplicate key \"" full "\"")
            seen[full] = 1
            printf("%s\t%s\n", full, val)
        }
        END { if (bad) exit 3 }
    ' "$1"
}

# release_conf_get KEY [FILE] -> the value, or nothing when the key is absent.
# The flattened file is captured first rather than piped: die inside a pipeline
# would only kill the subshell, and a config error has to stop the caller.
release_conf_get() {
    local key="${1:-}" f="${2:-}" flat
    [ -n "$key" ] || die "release_conf_get needs a key"
    flat="$(release_conf_flat "$f")" || exit 1
    printf '%s\n' "$flat" | awk -F'\t' -v k="$key" '$1 == k { print $2 }'
}

release_conf_require() {
    local key="${1:-}" f="${2:-}" v where
    v="$(release_conf_get "$key" "$f")" || exit 1
    if [ -z "$v" ]; then
        where="$f"
        [ -n "$where" ] || where="$(release_conf_file)"
        die "$where has no value for \"$key\""
    fi
    printf '%s' "$v"
}

# release_conf_bool KEY -> 0 for true, 1 for false. Anything else is a typo,
# and a typo must never read as "off".
release_conf_bool() {
    local key="${1:-}" f="${2:-}" v
    v="$(release_conf_require "$key" "$f")" || exit 1
    case "$v" in
        true)  return 0 ;;
        false) return 1 ;;
        *) die "\"$key\" must be true or false, not \"$v\"" ;;
    esac
}

# release_conf_keys PREFIX -> the child key names under PREFIX, one per line,
# in file order, so a caller never carries its own list of what a section holds.
release_conf_keys() {
    local prefix="${1:-}" f="${2:-}" flat
    [ -n "$prefix" ] || die "release_conf_keys needs a prefix"
    flat="$(release_conf_flat "$f")" || exit 1
    printf '%s\n' "$flat" | awk -F'\t' -v p="$prefix." '
        index($1, p) == 1 {
            rest = substr($1, length(p) + 1)
            if (index(rest, ".") == 0) print rest
        }'
}
