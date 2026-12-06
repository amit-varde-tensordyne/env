#!/usr/bin/env bash
# =============================================================================
# File:        tools/install_aihero_scripts.sh
# =============================================================================
#
# DESCRIPTION: Install five AI Hero skills into any git repo.
#   The skills are improve-codebase-architecture, diagnosing-bugs, triage,
#   wizard and implement-spec, from mattpocock/skills (aihero.dev). `npx skills`
#   writes them into the target repo as project files: `.agents/skills/<name>/`
#   and `skills-lock.json`. It does not install them on this machine.
#
#   NOT an INSTALL_ORDER tool installer, despite living in tools/. It installs
#   nothing into $HOME. `tools/install.sh` neither knows nor runs it; the
#   per-tool installers are the tools/install_<name>.sh files (docs/setup.md).
#
#   Only these five skills are touched. A skill of the same name that the
#   lock records from somewhere else, or a skill folder with no lock entry,
#   is left exactly as it is. Other skills in the repo are left alone too:
#   nothing here passes `--all` to `npx skills`.
#
# ARGUMENTS:
#   REPO    The git repo to act on: a path, or the repo holding $PWD when
#           omitted. A path inside a repo is resolved to that repo's root.
#           The words install, update, reinstall and uninstall are modes,
#           not paths; pass a directory with that name via --repo.
#
# OPTIONS:
#       --repo PATH     The repo to act on (instead of the positional path)
#       --update        Refresh the five that are already from this source,
#                       and install any of them that are missing
#       --reinstall     Remove the five that are from this source, then
#                       install all five again
#       --uninstall     Remove the five that are from this source
#       --mode MODE     install (default), update, reinstall or uninstall
#       --agent NAME    Agent to link (repeatable). Replaces the default,
#                       which is claude-code and cursor. `*` means every agent
#                       the skills CLI knows
#       --list          Each of the five skills and its state; change nothing
#       --dry-run, -n   Print the npx command; change nothing and do not
#                       require Node
#   -y, --yes           Accepted, so a caller that passes it to every tool
#                       script is not rejected. This script does not prompt
#   -h, --help          Show this help
#
# ENVIRONMENT:
#   None. Node.js 22.20 or newer must be on PATH for a run that is not
#   --dry-run or --list (`npx skills` refuses an older Node).
#
# EXIT CODES:
#   0 - Done, or nothing to do
#   1 - The repo could not be used, Node is missing or too old, a skill is
#       in the way, or npx skills failed
#   2 - Bad usage
#
# USAGE:
#   ./tools/install_aihero_scripts.sh ~/work/some-repo
#   ./tools/install_aihero_scripts.sh ~/work/some-repo --update
#   ./tools/install_aihero_scripts.sh update ~/work/some-repo
#   ./tools/install_aihero_scripts.sh --reinstall --repo ~/work/some-repo
#   ./tools/install_aihero_scripts.sh ~/work/some-repo --uninstall --dry-run
#   ./tools/install_aihero_scripts.sh --list
#
# OTHER:
#   How it fails. One mode per run. A path that is not a git repo is refused
#   before npx is called. A same-named skill from another source is left in
#   place. Reinstall refuses the whole run before it removes anything, so it
#   cannot delete half the set and then stop on the one it must not replace.
#   Install, update and uninstall still act on the skills this source owns,
#   and exit 1 because the set is incomplete. npx's own failure is passed
#   through and the rest of the run does not continue.
#
#   How it recovers. Install is create-if-missing: a second run leaves what
#   is already there. An interrupted update or reinstall is finished by
#   repeating it. Uninstall of a skill that is already gone is a no-op.
#
#   What it leaves behind. In the target repo: `.agents/skills/` for the
#   skills this run installed, links in the agent directories `npx skills`
#   writes, and `skills-lock.json`. Nothing is written outside that repo
#   except the npx cache Node keeps for the `skills` package.
# =============================================================================
set -uo pipefail

_SELF="${BASH_SOURCE[0]:-$0}"
_SELF="$(realpath "$_SELF" 2>/dev/null || printf '%s' "$_SELF")"
ENV_DIR="$(cd "$(dirname "$_SELF")/.." && pwd)" || { printf 'ERROR: cannot locate the checkout holding this script\n' >&2; exit 1; }
[ -f "$ENV_DIR/lib/common.bash" ] || { printf 'ERROR: %s/lib/common.bash not found; run this from an env checkout\n' "$ENV_DIR" >&2; exit 1; }
# shellcheck source=../lib/common.bash
source "$ENV_DIR/lib/common.bash"

usage_err() { err "$*"; printf 'Try: %s --help\n' "$(basename "$_SELF")" >&2; exit 2; }

# The five pages under https://www.aihero.dev/skills-<name>, published from
# github.com/mattpocock/skills. Order is fixed so a dry-run is diffable.
SOURCE="mattpocock/skills"
SKILLS=(
  improve-codebase-architecture
  diagnosing-bugs
  triage
  wizard
  implement-spec
)

MODE=install
mode_set=0
DRY=0
list_only=0
TARGET_ARG=""
target_agents=()
agents_given=0
TARGET=""
fail=0

set_mode() {
  if [ "$mode_set" -eq 1 ] && [ "$MODE" != "$1" ]; then
    usage_err "one mode per run (got $MODE and $1)"
  fi
  MODE="$1"
  mode_set=1
}

while [ $# -gt 0 ]; do
  case "$1" in
    install|update|reinstall|uninstall) set_mode "$1" ;;
    --update) set_mode update ;;
    --reinstall) set_mode reinstall ;;
    --uninstall) set_mode uninstall ;;
    --mode)
      shift
      [ $# -eq 0 ] && usage_err "missing mode after --mode"
      case "$1" in
        install|update|reinstall|uninstall) set_mode "$1" ;;
        *) usage_err "--mode must be install, update, reinstall or uninstall (got '$1')" ;;
      esac
      ;;
    --repo)
      shift
      [ $# -eq 0 ] && usage_err "missing path after --repo"
      [ -n "$TARGET_ARG" ] && usage_err "one repo (got --repo as well as $TARGET_ARG)"
      TARGET_ARG="$1"
      ;;
    --agent)
      shift
      [ $# -eq 0 ] && usage_err "missing name after --agent"
      [ -z "$1" ] && usage_err "empty agent name"
      if [ "$agents_given" -eq 0 ]; then
        target_agents=()
        agents_given=1
      fi
      target_agents+=("$1")
      ;;
    --list) list_only=1 ;;
    --dry-run|-n) DRY=1 ;;
    -y|--yes) ;;
    -h|--help) show_help "$_SELF"; exit 0 ;;
    --) shift; break ;;
    -*) usage_err "unknown option: $1" ;;
    *)
      [ -n "$TARGET_ARG" ] && usage_err "one repo (got $1 as well as $TARGET_ARG)"
      TARGET_ARG="$1"
      ;;
  esac
  shift
done

if [ $# -gt 0 ]; then
  [ -n "$TARGET_ARG" ] && usage_err "one repo (got $1 as well as $TARGET_ARG)"
  TARGET_ARG="$1"
  shift
  [ $# -eq 0 ] || usage_err "one repo (got $1 as well)"
fi

if [ "$list_only" -eq 1 ] && [ "$mode_set" -eq 1 ]; then
  usage_err "--list prints state; it does not take a mode"
fi

if [ "$agents_given" -eq 0 ]; then
  target_agents=(claude-code cursor)
fi

# resolve_target: a path, or the repo holding $PWD. Always the git root, so a
# skill never lands in a subdirectory of the repo.
resolve_target() {
  local dir="$1" top
  if [ -z "$dir" ]; then
    dir="$(pwd)"
  fi
  [ -d "$dir" ] || die "not a directory: $dir"
  # pwd -P, and the same for the git root: on macOS /var is /private/var, and
  # the two spellings of one directory must not look like a subdirectory.
  dir="$(cd "$dir" && pwd -P)" || die "cannot enter: $dir"
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || die "not a git repo: $dir"
  top="$(cd "$top" && pwd -P)" || die "cannot enter: $top"
  if [ "$top" != "$dir" ]; then
    echo "using the repo root $top"
  fi
  TARGET="$top"
}

# lock_source NAME: the skills-lock.json source for NAME, or nothing.
lock_source() {
  local name="$1" lock="$TARGET/skills-lock.json"
  [ -f "$lock" ] || return 0
  [ -r "$lock" ] || die "cannot read $lock"
  awk -v name="$name" '
    $0 ~ "^    \"" name "\":" { found = 1; next }
    found && $0 ~ "^    \"" { exit }
    found && /"source"[[:space:]]*:/ {
      if (match($0, /"source"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
        s = substr($0, RSTART, RLENGTH)
        sub(/.*"source"[[:space:]]*:[[:space:]]*"/, "", s)
        sub(/"$/, "", s)
        print s
      }
      exit
    }
  ' "$lock"
}

# skill_state NAME -> missing | present | foreign | unlocked
# present: this source, and SKILL.md is on disk.
# foreign: a lock entry from somewhere else.
# unlocked: a folder (or a lock entry with no source) this script did not install.
skill_state() {
  local name="$1" dir src
  dir="$TARGET/.agents/skills/$name"
  src="$(lock_source "$name")"
  if [ -n "$src" ] && [ "$src" != "$SOURCE" ]; then
    printf '%s\n' foreign
    return
  fi
  if [ ! -e "$dir" ]; then
    printf '%s\n' missing
    return
  fi
  if [ -f "$dir/SKILL.md" ] && [ "$src" = "$SOURCE" ]; then
    printf '%s\n' present
    return
  fi
  printf '%s\n' unlocked
}

need_node() {
  local v maj rest min
  command -v node >/dev/null 2>&1 || die "node is required (Node.js 22.20 or newer). See tools/install_nvm.sh"
  command -v npx >/dev/null 2>&1 || die "npx is required (it ships with Node.js)"
  v="$(node -p 'process.versions.node')" || die "could not read the node version"
  maj="${v%%.*}"
  rest="${v#*.}"
  min="${rest%%.*}"
  case "$maj$min" in
    *[!0-9]*) die "could not parse the node version: $v" ;;
  esac
  if [ "$maj" -lt 22 ] || { [ "$maj" -eq 22 ] && [ "$min" -lt 20 ]; }; then
    die "node $v is too old for npx skills; need 22.20 or newer"
  fi
}

# run_skills ARGS...: npx skills in the target repo. Dry-run prints one line.
run_skills() {
  if [ "$DRY" -eq 1 ]; then
    printf '[dry-run]'
    printf ' %q' npx --yes skills@latest "$@"
    printf '\n'
    return 0
  fi
  ( cd "$TARGET" && npx --yes skills@latest "$@" )
}

# add_names NAME...: npx skills add, no presence check. `cmd` is local to this
# function; the agent loop stays here so it appends to that array.
add_names() {
  local name a
  local cmd=()
  [ $# -gt 0 ] || return 0
  cmd=(add "$SOURCE")
  for name in "$@"; do
    cmd+=(--skill "$name")
  done
  cmd+=(-y)
  for a in "${target_agents[@]}"; do
    cmd+=(--agent "$a")
  done
  echo "installing: $*"
  run_skills "${cmd[@]}"
}

# Names in play for this run, split by state. Results are global arrays so
# bash 3.2 does not have to return them.
split_skills() {
  local name state
  present_names=()
  missing_names=()
  blocked_names=()
  for name in "${SKILLS[@]}"; do
    state="$(skill_state "$name")"
    case "$state" in
      present) present_names+=("$name") ;;
      missing) missing_names+=("$name") ;;
      foreign|unlocked) blocked_names+=("$name") ;;
      *) die "unknown state for $name: $state" ;;
    esac
  done
}

# report_blocked: a same-named skill from somewhere else is never overwritten.
# Returns 1 after recording the failure. Callers that must not remove anything
# (reinstall) stop on that; install, update and uninstall still do the rest.
report_blocked() {
  local name
  [ "${#blocked_names[@]}" -eq 0 ] && return 0
  for name in "${blocked_names[@]}"; do
    err "$name is already in $TARGET from another source; leaving it"
  done
  fail=1
  return 1
}

do_list() {
  local name
  printf '%-34s %s\n' SKILL STATE
  for name in "${SKILLS[@]}"; do
    printf '%-34s %s\n' "$name" "$(skill_state "$name")"
  done
}

do_install_missing() {
  if [ "${#missing_names[@]}" -eq 0 ]; then
    return 0
  fi
  add_names "${missing_names[@]}"
}

do_install() {
  local rc=0
  if [ "${#present_names[@]}" -gt 0 ]; then
    echo "already installed: ${present_names[*]}"
  fi
  if [ "${#missing_names[@]}" -eq 0 ]; then
    [ "${#present_names[@]}" -eq 0 ] && echo "nothing to install"
  else
    do_install_missing || return 1
  fi
  report_blocked || rc=1
  return "$rc"
}

do_update() {
  local rc=0
  local cmd=()
  if [ "${#missing_names[@]}" -gt 0 ]; then
    echo "missing, installing first: ${missing_names[*]}"
    do_install_missing || return 1
  fi
  if [ "${#present_names[@]}" -eq 0 ]; then
    [ "${#missing_names[@]}" -eq 0 ] && echo "nothing to update"
  else
    cmd=(update -p -y --source "$SOURCE")
    cmd+=("${present_names[@]}")
    echo "updating: ${present_names[*]}"
    run_skills "${cmd[@]}" || return 1
  fi
  report_blocked || rc=1
  return "$rc"
}

do_remove() {
  local cmd=()
  [ "${#present_names[@]}" -gt 0 ] || return 0
  cmd=(remove -y)
  cmd+=("${present_names[@]}")
  echo "removing: ${present_names[*]}"
  run_skills "${cmd[@]}"
}

do_uninstall() {
  local rc=0
  if [ "${#present_names[@]}" -eq 0 ] && [ "${#blocked_names[@]}" -eq 0 ]; then
    echo "nothing to uninstall"
    return 0
  fi
  if [ "${#present_names[@]}" -gt 0 ]; then
    do_remove || return 1
  fi
  report_blocked || rc=1
  return "$rc"
}

do_reinstall() {
  # Stop before remove. Adding the blocked name back would overwrite a skill
  # this script does not own, and removing the others first would leave the
  # set half gone.
  report_blocked || return 1
  if [ "${#present_names[@]}" -gt 0 ]; then
    do_remove || return 1
  fi
  add_names "${SKILLS[@]}"
}

resolve_target "$TARGET_ARG"

if [ "$list_only" -eq 1 ]; then
  do_list
  exit 0
fi

if [ "$DRY" -eq 0 ]; then
  need_node
fi

split_skills
case "$MODE" in
  install) do_install || fail=1 ;;
  update) do_update || fail=1 ;;
  reinstall) do_reinstall || fail=1 ;;
  uninstall) do_uninstall || fail=1 ;;
  *) usage_err "unknown mode: $MODE" ;;
esac
exit "$fail"
