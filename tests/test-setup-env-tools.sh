#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# File: env/tests/test-setup-env-tools.sh
# Description: The tool manifest, change log, env-toolcheck, the tools menu, and
#              --tools / --tools-mode selection.
# -----------------------------------------------------------------------------
# Runs in a throwaway HOME. PATH has only a fake gh (version 2.63.0) and the system
# dirs, so the results do not depend on what this machine has installed. The log and
# manifest go to the temporary directory (SETUP_ENV_LOG, SETUP_ENV_MANIFEST). Nothing
# is installed: gh is already "present", so its installer only reports that.
#
# Nothing here installs, updates or reinstalls anything for real. The menu and
# the mode checks run tools/install.sh with --dry-run, and the one check that
# runs for real (a reinstall without --allow-destructive) is the one that must
# NOT touch anything - it asserts the directory is still there afterwards.
# The menu needs a terminal, so those checks are driven by expect and are
# skipped with a note when expect is not installed.
#
# Usage: tests/test-setup-env-tools.sh
# Exit:  0 all checks passed, 1 a check failed
# -----------------------------------------------------------------------------
# shellcheck disable=SC2034  # variables are read by the check conditions, which check() evals
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The scripts under test resolve the repo from $BU. env.sh exports BU into
# every configured shell, so without this a developer running the tests from
# their own shell would silently test a DIFFERENT checkout. Pin it.
export BU="$REPO"

# TMPDIR ends with a slash on macOS, which would put "//" inside every path
# built from it. bootstrap.sh and setup-env.sh normalise the paths they print,
# so a "//" here compares a raw path against a normalised one and fails.
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/setup-env-tools-test.XXXXXX")" || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" SETUP_ENV_LOG="$T/setup-env.log" SETUP_ENV_MANIFEST="$T/setup-env.manifest"
mkdir -p "$HOME" "$T/fakebin"
printf '#!/bin/sh\necho "gh version 2.63.0 (2024-01-01)"\n' > "$T/fakebin/gh"
chmod +x "$T/fakebin/gh"
CLEAN_PATH="$T/fakebin:/usr/bin:/bin"
TC="$REPO/bin/env-toolcheck.sh"

pass=0
fail=0
# check NAME CONDITION: CONDITION is shell code that must succeed (it can use $out, $rc)
check() {
  if eval "$2"; then echo "  ok   $1"; pass=$((pass + 1))
  else echo "  FAIL $1"; fail=$((fail + 1)); fi
}
# contains TEXT NEEDLE: true when TEXT has NEEDLE
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

echo "manifest and toolcheck"
out="$(PATH="$CLEAN_PATH" "$TC" 2>&1)"; rc=$?
check "no manifest: toolcheck exits 1 and says how to build it" '[ "$rc" -eq 1 ] && contains "$out" "--reset"'

out="$(PATH="$CLEAN_PATH" "$TC" --reset 2>&1)"; rc=$?
check "--reset writes the manifest and the check then passes" '[ "$rc" -eq 0 ] && [ -f "$SETUP_ENV_MANIFEST" ]'

lines="$(grep -v '^#' "$SETUP_ENV_MANIFEST" | grep -c .)"
bad="$(grep -v '^#' "$SETUP_ENV_MANIFEST" | grep -cvE '^[a-z0-9_]+:[^:]*:[YN]$')"
check "one line per tool, as tool:version:Y|N ($lines lines)" '[ "$bad" -eq 0 ] && [ "$lines" -ge 10 ]'
check "gh is recorded as installed with its version" 'grep -qx "gh:2.63.0:Y" "$SETUP_ENV_MANIFEST"'

# A tool the manifest records as installed but that is gone: drift, exit 1.
printf 'zzfake:1.0:Y\n' >> "$SETUP_ENV_MANIFEST"
out="$(PATH="$CLEAN_PATH" "$TC" 2>&1)"; rc=$?
check "a tool recorded as installed but missing is DRIFT (exit 1)" '[ "$rc" -eq 1 ] && contains "$out" "DRIFT: recorded as installed, now missing"'
out="$(PATH="$CLEAN_PATH" "$TC" -q 2>&1)"
check "-q shows only the drift lines" 'contains "$out" "zzfake" && ! contains "$out" "gh "'

# A tool that is installed but recorded as missing: also drift.
sed -i.bak '/^gh:/d' "$SETUP_ENV_MANIFEST" && printf 'gh::N\n' >> "$SETUP_ENV_MANIFEST"
out="$(PATH="$CLEAN_PATH" "$TC" 2>&1)"; rc=$?
check "a tool recorded as missing but installed is DRIFT" '[ "$rc" -eq 1 ] && contains "$out" "now installed"'

PATH="$CLEAN_PATH" "$TC" --reset >/dev/null 2>&1
PATH="$CLEAN_PATH" "$TC" >/dev/null 2>&1; rc=$?
check "--reset then clears the drift" '[ "$rc" -eq 0 ]'

echo "change log"
check "--reset is logged with the date" 'grep -q "^[0-9-]* [0-9:]* TOOLCHECK --reset" "$SETUP_ENV_LOG"'

echo "setup-env.sh tool selection"
help="$(bash "$REPO/setup-env.sh" --help 2>&1)"
check "--help documents --tools" 'contains "$help" "--tools LIST"'
check "--help documents --tools-mode" 'contains "$help" "--tools-mode MODE"'
check "--help documents --allow-destructive" 'contains "$help" "--allow-destructive"'

out="$(PATH="$CLEAN_PATH" bash "$REPO/setup-env.sh" --only tools --tools nosuchtool -y -d "$REPO" </dev/null 2>&1)"
check "--tools with an unknown name installs nothing and says so" 'contains "$out" "Unknown tool '\''nosuchtool'\''"'

out="$(PATH="$CLEAN_PATH" bash "$REPO/setup-env.sh" --only tools --tools gh -y -d "$REPO" </dev/null 2>&1)"; rc=$?
check "--tools gh runs only gh (already present, so no change)" '[ "$rc" -eq 0 ] && contains "$out" "already installed: gh"'
check "the run logs the choice, the mode, and that gh was already present" 'grep -q "TOOLS chosen (mode=install destructive=0): gh" "$SETUP_ENV_LOG" && grep -q "RUN gh (already present, version=2.63.0)" "$SETUP_ENV_LOG"'
check "the run logs its start and end" 'grep -q "SETUP start: " "$SETUP_ENV_LOG" && grep -q "SETUP done" "$SETUP_ENV_LOG"'
check "a setup run rewrites the manifest" 'grep -qx "gh:2.63.0:Y" "$SETUP_ENV_MANIFEST"'

out="$(PATH="$CLEAN_PATH" bash "$REPO/setup-env.sh" --only tools -y -d "$REPO" </dev/null 2>&1)"; rc=$?
check "-y without --tools installs nothing" '[ "$rc" -eq 0 ] && contains "$out" "No tools chosen"'

echo "setup-env.sh --tools keywords and --tools-mode"
out="$(PATH="$CLEAN_PATH" bash "$REPO/setup-env.sh" --only tools --tools-mode bogus -y -d "$REPO" </dev/null 2>&1)"; rc=$?
check "--tools-mode rejects anything but the three modes" '[ "$rc" -ne 0 ] && contains "$out" "must be install, update or reinstall"'

# resolve_tools_sel is tested as a function: calling it through setup-env.sh
# would really install whatever came back, which no test may do.
sel="$(PATH="$CLEAN_PATH" bash -c '
  set -uo pipefail
  ASSUME_YES=1; HAVE_TTY=0
  . "'"$REPO"'/lib/common.bash"
  . "'"$REPO"'/tools/detect.sh"
  echo "all:$(resolve_tools_sel all)"
  echo "installed:$(resolve_tools_sel installed)"
  echo "missing:$(resolve_tools_sel missing)"
  echo "mixed:$(resolve_tools_sel "gh installed")"
  resolve_tools_sel nosuchtool >/dev/null 2>&1 || echo "rejected:yes"
' 2>/dev/null)"
check "--tools all expands to every tool"        'contains "$sel" "all: homebrew sqlite3" && contains "$sel" "claude"'
check "--tools installed finds the present ones" 'contains "$sel" "installed:" && contains "$sel" " gh"'
check "--tools missing leaves the present ones out" '! echo "$sel" | grep "^missing:" | grep -q " gh "'
check "a keyword and a name can be mixed"        'contains "$sel" "mixed: gh"'
check "an unknown name in --tools is rejected"   'contains "$sel" "rejected:yes"'

# python has no update path on purpose: pyenv keeps versions side by side. The
# fake shim is only there to make detect.sh see python as installed, so the
# update mode really reaches its installer instead of being demoted to install.
mkdir -p "$HOME/.pyenv/shims"
printf '#!/bin/sh\necho "Python 3.11.8"\n' > "$HOME/.pyenv/shims/python"
chmod +x "$HOME/.pyenv/shims/python"
out="$(PATH="$CLEAN_PATH" bash "$REPO/setup-env.sh" --only tools --tools python --tools-mode update -y -d "$REPO" </dev/null 2>&1)"; rc=$?
check "a tool with no update path is skipped, not failed" '[ "$rc" -eq 0 ] && contains "$out" "no update path for python"'
check "the skip names the commands to do it by hand" 'contains "$out" "pyenv install"'
check "the mode reaches install.sh and the skip is logged" 'grep -q "TOOLS chosen (mode=update destructive=0): python" "$SETUP_ENV_LOG" && grep -q "SKIPPED python (no update path)" "$SETUP_ENV_LOG"'
check "a skip is not logged as a failure" '! grep -q "FAILED python" "$SETUP_ENV_LOG"'

echo "the destructive gate"
# oh_my_zsh is the cheapest of the five to set up here. Without
# --allow-destructive its installer must exit before it touches the folder.
mkdir -p "$HOME/.oh-my-zsh/custom"
echo mine > "$HOME/.oh-my-zsh/custom/marker"
out="$(PATH="$CLEAN_PATH" bash "$REPO/setup-env.sh" --only tools --tools oh_my_zsh --tools-mode reinstall -y -d "$REPO" </dev/null 2>&1)"; rc=$?
check "a reinstall without --allow-destructive is skipped" '[ "$rc" -eq 0 ] && contains "$out" "needs --allow-destructive"'
check "and the folder is untouched"            '[ "$(cat "$HOME/.oh-my-zsh/custom/marker")" = mine ]'
check "nothing was moved aside"                '! grep -q "BACKUP-MOVED" "$SETUP_ENV_LOG"'
check "the skip is logged, not a failure"      'grep -q "SKIPPED oh_my_zsh (no reinstall path)" "$SETUP_ENV_LOG" && ! grep -q "FAILED oh_my_zsh" "$SETUP_ENV_LOG"' 

# With the flag, and a dry run, the whole sequence must be printed and still
# change nothing.
out="$(PATH="$CLEAN_PATH" bash "$REPO/tools/install.sh" --tool oh_my_zsh --mode reinstall --allow-destructive --dry-run -y 2>&1)"; rc=$?
check "--allow-destructive --dry-run prints the move" '[ "$rc" -eq 0 ] && contains "$out" "[dry-run] mv $HOME/.oh-my-zsh"'
check "and prints the restore of custom/"             'contains "$out" "custom/"'
check "and still moves nothing"                       '[ "$(cat "$HOME/.oh-my-zsh/custom/marker")" = mine ]'

echo "tools/install.sh selectors and modes"
out="$(PATH="$CLEAN_PATH" bash "$REPO/tools/install.sh" --list 2>&1)"
check "--list shows the version of a present tool" 'contains "$out" "present (2.63.0)"'

out="$(PATH="$CLEAN_PATH" bash "$REPO/tools/install.sh" --mode bogus 2>&1)"; rc=$?
check "--mode rejects anything but the three modes" '[ "$rc" -eq 2 ] && contains "$out" "must be install, update or reinstall"'

out="$(PATH="$CLEAN_PATH" bash "$REPO/tools/install.sh" --installed --mode update --dry-run -y 2>&1)"; rc=$?
check "--installed --mode update runs gh in update mode" '[ "$rc" -eq 0 ] && contains "$out" "==> gh (update)"'

out="$(PATH="$CLEAN_PATH" bash "$REPO/tools/install.sh" --missing --mode update --dry-run -y 2>&1)"; rc=$?
check "a missing tool is installed even when the mode says update" '[ "$rc" -eq 0 ] && contains "$out" "but it is missing: installing it instead"'

# An unknown flag must not be swallowed as a Python version number.
out="$(PATH="$CLEAN_PATH" bash "$REPO/tools/install_python.sh" --nosuchflag 2>&1)"; rc=$?
check "install_python.sh rejects an unknown flag" '[ "$rc" -eq 2 ] && contains "$out" "unknown option: --nosuchflag"'

echo "the menu (needs expect)"
if ! command -v expect >/dev/null 2>&1; then
  echo "  skip expect is not installed; the menu checks need a terminal"
else
  cat > "$T/menu.exp" <<'EXP'
set timeout 30
spawn env TERM=dumb PATH=[lindex $argv 2] bash [lindex $argv 0]/tools/install.sh --dry-run
expect {
  -re {Pick \[0\]: } { send "[lindex $argv 1]\r" }
  timeout { puts "TIMEOUT waiting for the menu"; exit 9 }
}
expect {
  -re {yes/no \[no\]: } { send "no\r"; exp_continue }
  eof {}
  timeout { puts "TIMEOUT after the answer"; exit 9 }
}
catch wait result
exit [lindex $result 3]
EXP
  # menu ANSWER: the menu's output for that answer
  menu() { expect "$T/menu.exp" "$REPO" "$1" "$CLEAN_PATH" 2>&1; }

  out="$(menu 0)"; rc=$?
  check "the four options are listed one per line" '[ "$rc" -eq 0 ] \
     && contains "$out" "install missing only" && contains "$out" "update all installed tools" \
     && contains "$out" "reinstall all tools" && contains "$out" "none (also"'
  check "0 does nothing" 'contains "$out" "Nothing to do."'

  out="$(menu u)"; rc=$?
  check "u updates the installed tools" '[ "$rc" -eq 0 ] && contains "$out" "==> gh (update)"'

  out="$(menu m)"; rc=$?
  check "m leaves the installed ones out" '[ "$rc" -eq 0 ] && ! contains "$out" "==> gh"'

  out="$(menu a)"; rc=$?
  check "a asks again, in red, before anything moves" '[ "$rc" -eq 0 ] \
     && contains "$out" "A reinstall rebuilds these from scratch" && contains "$out" "Type yes to go ahead"'
  check "saying no to that leaves the five alone" 'contains "$out" "needs --allow-destructive"'

  out="$(menu "u 3")"; rc=$?
  check "a letter cannot be mixed with a list" 'contains "$out" "whole answers"'

  out="$(menu nosuchtool)"; rc=$?
  check "an unknown name is rejected" 'contains "$out" "Unknown tool: nosuchtool"'

  out="$(menu 99)"; rc=$?
  check "a number out of range is rejected" 'contains "$out" "No tool number 99"'
fi

echo ""
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
