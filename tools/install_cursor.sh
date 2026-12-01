#!/usr/bin/env bash
# Install Cursor. Safe to re-run.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
mac_only "Download Cursor from https://cursor.com/downloads (AppImage or .deb). Servers do not need it."
case "$MODE" in
  # Cursor updates itself; brew upgrade only moves the cask's own version.
  update)    update_cask cursor ;;
  reinstall) reinstall_cask cursor ;;
  *)         install_cask cursor "/Applications/Cursor.app" cursor ;;
esac
