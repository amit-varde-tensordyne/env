#!/usr/bin/env bash
# =============================================================================
# File:        tools/install.sh
# =============================================================================
#
# DESCRIPTION: Install dev tools from tools/install_<name>.sh (macOS and Linux)
#   Orchestrates the per-tool installers in dependency order. Safe to re-run;
#   each installer skips what is already present.
#
#   With no arguments it shows the same menu as setup-env.sh step 10: the tool
#   list with its state, then m (install missing), u (update installed),
#   a (reinstall all) or 0 (none). Needs a TTY; otherwise use the options below.
#
#   MODES. install puts a tool there and leaves an installed one alone; update
#   moves an installed one to a newer version; reinstall rebuilds it. A tool
#   with no path for the mode it was given is reported as skipped at the end,
#   with the commands to do it by hand - it is never a failure.
#
# OPTIONS:
#   --list       Show each tool, platform, and whether it is installed; exit
#   --all        Every tool in INSTALL_ORDER (lib.sh)
#   --missing    Only the tools that are not installed
#   --installed  Only the tools that are installed
#   --tool NAME  One tool (repeat for several; order follows INSTALL_ORDER)
#   --mode MODE  install (default), update, or reinstall
#   --allow-destructive
#                Let a reinstall move ~/.pyenv, ~/.nvm or ~/.oh-my-zsh aside and
#                rebuild them, and reinstall Homebrew itself. Without it those
#                five are skipped. Interactive runs ask for this in bold red;
#                a script has to pass it, so nothing is assumed into it.
#   --dry-run    Print what each installer would do; change nothing
#   -y, --yes    Skip confirmation prompts (non-interactive installs)
#   -h, --help   Show this help
#
# EXIT CODES:
#   0 - Success, list-only, skipped, user declined, or nothing to do
#   1 - An installer failed
#   2 - Bad usage or unknown tool name
#
# USAGE:
#   ./tools/install.sh
#   ./tools/install.sh --list
#   ./tools/install.sh --all
#   ./tools/install.sh --tool gh --tool pyenv
#   ./tools/install.sh --installed --mode update        # update what is there
#   ./tools/install.sh --all --mode reinstall --dry-run # review a reinstall
#   ./tools/install.sh --dry-run --all
#   env-install              # same script (via alias), interactive
#   env-install all          # --all
#   env-install update       # --installed --mode update
#   env-install gh python    # --tool gh --tool python
#
# =============================================================================
set -uo pipefail

: "${BU:=$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.bash
source "$BU/lib/common.bash"
handle_help "$@"

ASSUME_YES=0
HAVE_TTY=0
if [ -r /dev/tty ] && { : </dev/tty; } 2>/dev/null; then HAVE_TTY=1; fi

# shellcheck source=detect.sh
# detect.sh sources lib.sh (INSTALL_ORDER) and defines tool_present, tool_version
# and manifest_write.
. "$DIR/detect.sh"

tool_in_order() {
  local want="$1" t
  for t in "${INSTALL_ORDER[@]}"; do
    [ "$t" = "$want" ] && return 0
  done
  return 1
}

print_tool_list() {
  printf '%-12s %-10s %s\n' TOOL PLATFORM STATE
  local t plat state
  for t in "${INSTALL_ORDER[@]}"; do
    plat=all
    case "$MAC_ONLY_TOOLS" in *" $t "*) plat="macOS only" ;; esac
    if tool_present "$t"; then state="present ($(tool_version "$t"))"; else
      state=missing
      if [ "$plat" != all ] && [ "$OS_NAME" != mac ]; then state="missing (manual on this OS)"; fi
    fi
    printf '%-12s %-10s %s\n' "$t" "$plat" "$state"
  done
}

# Build selected[] in INSTALL_ORDER from a space-separated want-list.
select_in_order() {
  selected=()
  local want="$1" t
  for t in "${INSTALL_ORDER[@]}"; do
    case " $want " in *" $t "*) selected+=("$t") ;; esac
  done
}

confirm_install() {
  local label="$MODE: $1"
  if [ "$DRY" -eq 1 ] || [ "$ASSUME_YES" -eq 1 ]; then return 0; fi
  if [ "$HAVE_TTY" -eq 0 ]; then
    warn "No TTY; refusing to install without --yes."
    return 1
  fi
  confirm "Proceed with: $label?" N
}

# run_installers TOOL...: run each installer in MODE, in the order given.
#
# A tool that is NOT present is always installed, whatever MODE says: there is
# nothing to update or rebuild yet. So an installer only ever sees --update or
# --reinstall for a tool that is really there, and none of them has to handle
# the other case.
#
# Exit 3 from an installer means "I have no path for this mode" (tools/lib.sh
# no_mode_path / need_destructive). That is a skip, not a failure: it is
# collected and printed at the end, and the run still succeeds.
run_installers() {
  local t script fail=0 before bver mode arg
  local -a skipped=()
  if [ "$#" -eq 0 ]; then
    info "No tools selected."
    return 0
  fi
  for t in "$@"; do
    script="$DIR/install_${t}.sh"
    mode="$MODE"
    before=N; bver=""
    if tool_present "$t"; then before=Y; bver="$(tool_version "$t")"; else mode=install; fi
    if [ "$mode" = install ] && [ "$MODE" != install ]; then
      echo "==> $t ($MODE, but it is missing: installing it instead)"
    elif [ "$mode" = install ]; then
      echo "==> $t"
    else
      echo "==> $t ($mode)"
    fi
    if [ ! -f "$script" ]; then
      err "no installer: $script"
      fail=1
      continue
    fi
    arg=""
    case "$mode" in update) arg=--update ;; reinstall) arg=--reinstall ;; esac
    local -a sargs=()
    [ -n "$arg" ] && sargs+=("$arg")
    [ "$ALLOW_DESTRUCTIVE" -eq 1 ] && sargs+=(--allow-destructive)
    [ "$DRY" -eq 1 ] && sargs+=(--dry-run)
    "$script" ${sargs[@]+"${sargs[@]}"}
    case "$?" in
      0) ;;
      3) skipped+=("$t")
         [ "$DRY" -eq 0 ] && setup_log "SKIPPED $t (no $mode path)"
         continue ;;
      *) err "failed: $t"; [ "$DRY" -eq 0 ] && setup_log "FAILED $t (installer exit non-zero)"; fail=1; continue ;;
    esac
    [ "$DRY" -eq 1 ] && continue
    # Log what changed, so $HOME/.setup-env.log shows which tools moved when.
    if tool_present "$t"; then
      case "$mode" in
        install)   if [ "$before" = N ]; then setup_log "INSTALLED $t version=$(tool_version "$t")"
                   else setup_log "RUN $t (already present, version=$(tool_version "$t")); installer left it as is"; fi ;;
        update)    setup_log "UPDATED $t version=$(tool_version "$t") (was $bver)" ;;
        reinstall) setup_log "REINSTALLED $t version=$(tool_version "$t") (was $bver)" ;;
      esac
    else
      setup_log "NOT-INSTALLED $t (installer ran, tool still missing; skipped on this OS or needs a manual step)"
    fi
  done
  if [ "$DRY" -eq 0 ]; then manifest_write && setup_log "MANIFEST written: $(manifest_path)"; fi
  if [ "${#skipped[@]}" -gt 0 ]; then
    echo
    echo "Skipped - no $MODE path (${#skipped[@]}): ${skipped[*]}"
    echo "  Each one printed the commands to do it by hand, above."
  fi
  if [ $fail -eq 0 ] && [ "$DRY" -eq 0 ]; then
    ok "Finished (installed, already present, skipped, or not needed on this OS)."
  elif [ $fail -ne 0 ]; then
    warn "Finished with errors. Re-run after fixing failed steps."
  fi
  return $fail
}

# interactive_install: the shared menu (pick_tools in lib/common.bash), the same
# one setup-env.sh step 10 shows, so there is one prompt and one parser for both
# front doors. pick_tools answers "<mode>[ +destructive] <name>...".
interactive_install() {
  info "Dev tools (tools/)"
  if [ "$HAVE_TTY" -eq 0 ] && [ "$ASSUME_YES" -eq 0 ]; then
    print_tool_list
    echo
    info "No TTY. Use --list, --all, --missing, --installed or --tool NAME"
    info "(add --mode update or reinstall, and --yes to run without prompts)."
    return 0
  fi
  local sel
  sel="$(pick_tools)" || return 2
  MODE="${sel%% *}"
  case "$sel" in *" "*) sel="${sel#* }" ;; *) sel="" ;; esac
  case "$sel" in "+destructive"*) ALLOW_DESTRUCTIVE=1; sel="${sel#+destructive}" ;; esac
  [ -z "${sel// /}" ] && { info "Nothing to do."; return 0; }
  select_in_order "$sel"
  confirm_install "${selected[*]}" || return 0
  run_installers "${selected[@]}"
}

pick=""
want_tools=""
list_only=0
DRY=0
MODE=install
ALLOW_DESTRUCTIVE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --list) list_only=1 ;;
    --all) pick=all ;;
    --missing) pick=missing ;;
    --installed) pick=installed ;;
    --tool)
      shift
      [ $# -eq 0 ] && { err "Missing name after --tool"; exit 2; }
      if ! tool_in_order "$1"; then err "Unknown tool: $1 (see --list)"; exit 2; fi
      want_tools="$want_tools $1"
      pick=tool
      ;;
    --mode)
      shift
      [ $# -eq 0 ] && { err "Missing mode after --mode"; exit 2; }
      case "$1" in install|update|reinstall) MODE="$1" ;;
        *) err "--mode must be install, update or reinstall (got '$1')"; exit 2 ;;
      esac
      ;;
    --allow-destructive) ALLOW_DESTRUCTIVE=1 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) show_help; exit 0 ;;
    *)
      err "Unknown option or argument: $1"
      err "Use --list, --all, --missing, --installed, --tool NAME, --mode MODE, --dry-run, or -y"
      exit 2
      ;;
  esac
  shift
done

if [ "$list_only" -eq 1 ]; then
  print_tool_list
  exit 0
fi

if [ -z "$pick" ]; then
  interactive_install
  exit $?
fi

# --all / --missing / --installed resolve against this machine right now.
case "$pick" in
  all)       want_tools="${INSTALL_ORDER[*]}" ;;
  missing)   want_tools=""; for t in "${INSTALL_ORDER[@]}"; do tool_present "$t" || want_tools="$want_tools $t"; done ;;
  installed) want_tools=""; for t in "${INSTALL_ORDER[@]}"; do tool_present "$t" && want_tools="$want_tools $t"; done ;;
esac

select_in_order "$want_tools"
if [ "${#selected[@]}" -eq 0 ]; then
  info "Nothing to do: no tool matches --$pick."
  exit 0
fi

# A reinstall that would move ~/.pyenv and friends aside asks once, in bold red,
# when there is someone to ask. Under -y or without a terminal it does not ask
# and does not do it: --allow-destructive is the only way in, so a cron job
# cannot stumble into it.
if [ "$MODE" = reinstall ] && [ "$ALLOW_DESTRUCTIVE" -eq 0 ] && [ "$DRY" -eq 0 ] \
   && [ "$HAVE_TTY" -eq 1 ] && [ "$ASSUME_YES" -eq 0 ]; then
  case " ${selected[*]} " in
    *" homebrew "*|*" pyenv "*|*" python "*|*" nvm "*|*" oh_my_zsh "*)
      if confirm_destructive; then ALLOW_DESTRUCTIVE=1
      else warn "Leaving${DESTRUCTIVE_TOOLS% } alone; they are listed as skipped at the end."; fi ;;
  esac
fi

confirm_install "${selected[*]}" || exit 0
run_installers "${selected[@]}"
exit $?
