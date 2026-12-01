#!/usr/bin/env bash
# Install Visual Studio Code (the `code` command). Safe to re-run.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
mac_only "Download VS Code from https://code.visualstudio.com/Download or use your package manager."
case "$MODE" in
  # VS Code updates itself; brew upgrade only moves the cask's own version.
  update)    update_cask visual-studio-code ;;
  reinstall) reinstall_cask visual-studio-code ;;
  *)         install_cask visual-studio-code "/Applications/Visual Studio Code.app" code ;;
esac
