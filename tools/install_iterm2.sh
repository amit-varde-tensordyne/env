#!/usr/bin/env bash
# Install iTerm2 and the zsh integration sourced by dotfiles/zshrc.
# Safe to re-run.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
mac_only "iTerm2 is a macOS app."
case "$MODE" in
  update)    update_cask iterm2 || exit $? ;;
  reinstall) reinstall_cask iterm2 || exit $? ;;
  *)         install_cask iterm2 "/Applications/iTerm.app" || exit $? ;;
esac

# The shell integration dotfiles/zshrc sources. install leaves an existing copy
# alone; update and reinstall fetch it again, since it ships with the app.
dest="$HOME/.iterm2_shell_integration.zsh"
if [ "$MODE" = install ] && [ -f "$dest" ]; then
  echo "already present: $dest"
  exit 0
fi
echo "fetching iTerm2 shell integration"
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] curl -fsSL https://iterm2.com/shell_integration/zsh -o $dest"
else
  curl -fsSL "https://iterm2.com/shell_integration/zsh" -o "$dest"
fi
