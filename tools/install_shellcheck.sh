#!/usr/bin/env bash
# Install ShellCheck, the shell linter this repo's CI gate runs. Safe to re-run.
# macOS: Homebrew. Linux: apt/dnf/yum/pacman (needs root).
# The file list the gate lints lives in .github/workflows/ci.yml (docs/setup.md#ci).
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
case "$MODE" in
  update)    update_formula shellcheck shellcheck ;;
  reinstall) reinstall_formula shellcheck ;;
  *)         install_formula shellcheck shellcheck ;;
esac
