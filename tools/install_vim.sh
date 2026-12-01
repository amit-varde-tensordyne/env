#!/usr/bin/env bash
# Install vim. Safe to re-run. macOS: Homebrew. Linux: apt/dnf/yum/pacman (needs root).
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
case "$MODE" in
  update)    update_formula vim vim ;;
  reinstall) reinstall_formula vim ;;
  *)         install_formula vim vim ;;
esac
