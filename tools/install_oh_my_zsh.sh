#!/usr/bin/env bash
# Install oh-my-zsh into ~/.oh-my-zsh without changing the login shell or rc files.
# Safe to re-run. Needs zsh; without it (common on Linux servers) it is skipped.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"

dest="$HOME/.oh-my-zsh"
if [ -d "$dest" ]; then
  case "$MODE" in
    install)
      echo "already present: $dest"
      exit 0 ;;
    update)
      # oh-my-zsh is a git checkout, so a fast-forward is the whole update. No
      # rebase and no reset: a local commit in there is the user's, and losing
      # it quietly would be worse than not updating.
      if [ ! -d "$dest/.git" ]; then
        no_mode_path "ls $dest   # not a git checkout; reinstall it instead"
      fi
      echo "updating oh-my-zsh"
      run git -C "$dest" pull --ff-only
      exit $? ;;
    reinstall)
      # custom/ is the only part of ~/.oh-my-zsh that is the user's: themes,
      # plugins and anything they dropped in. It is copied back after the
      # rebuild. Everything else is a fresh clone.
      need_destructive \
        "move $dest aside and clone it again (custom/ is copied back)" \
        "mv $dest $dest.bak-\$(date +%Y%m%d-%H%M%S)" \
        "tools/install_oh_my_zsh.sh" \
        "cp -R <that backup>/custom/. $dest/custom/"
      move_aside "$dest" || exit 1
      OMZ_BACKUP="$MOVED_ASIDE"
      ;;
  esac
fi

if ! command -v zsh >/dev/null 2>&1; then
  echo "zsh is not installed; installing it first"
  install_formula zsh zsh || {
    echo "could not install zsh; install it with your package manager, then re-run" >&2
    exit 1
  }
fi

if ! command -v git >/dev/null 2>&1; then
  echo "git is required to install oh-my-zsh" >&2
  exit 1
fi

# ZSH is pinned to $dest on purpose. The oh-my-zsh installer installs into
# whatever $ZSH says, and every configured zsh exports it - so without this it
# would follow the caller's environment instead of this script, and a reinstall
# run from a shell whose $ZSH points elsewhere would rebuild the wrong folder
# (or refuse, because that other folder still exists).
echo "installing oh-my-zsh into $dest"
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] ZSH=$dest RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c \"\$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)\""
  [ -n "${OMZ_BACKUP:-}" ] && echo "[dry-run] cp -R <backup>/custom/. $dest/custom/"
  exit 0
fi

ZSH="$dest" RUNZSH=no CHSH=no KEEP_ZSHRC=yes \
  sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" || {
  if [ -n "${OMZ_BACKUP:-}" ]; then
    echo "Install failed. Your old oh-my-zsh is still at $OMZ_BACKUP." >&2
    echo "  To put it back:  rm -rf $dest && mv $OMZ_BACKUP $dest" >&2
  fi
  exit 1
}

# Put custom/ back after a reinstall. A failure here is not fatal: the backup
# still holds everything, so say where it is and carry on.
if [ -n "${OMZ_BACKUP:-}" ] && [ -d "$OMZ_BACKUP/custom" ]; then
  echo "restoring custom/ from $OMZ_BACKUP"
  cp -R "$OMZ_BACKUP/custom/." "$dest/custom/" \
    || echo "WARNING: could not restore custom/; it is still in $OMZ_BACKUP/custom" >&2
fi
