#!/usr/bin/env bash
# Install Homebrew (macOS). Needs Xcode Command Line Tools and may prompt for a password.
# Safe to re-run. https://brew.sh
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
mac_only "Linux uses the system package manager (apt/dnf/yum/pacman); Homebrew is not used."

if command -v brew >/dev/null 2>&1 || [ -x /opt/homebrew/bin/brew ] || [ -x /usr/local/bin/brew ]; then
  ensure_brew || exit 1
  case "$MODE" in
    install)
      echo "already installed: homebrew ($(brew --version | head -n 1))"
      exit 0 ;;
    update)
      # brew update moves brew itself and its formula definitions. It does NOT
      # upgrade installed formulae: each tool's own --update does that, which
      # keeps one tool's upgrade from dragging in everything else.
      echo "updating homebrew"
      run brew update
      exit $? ;;
    reinstall)
      # Reinstalling brew means uninstalling it: every formula and cask on this
      # machine goes with it. The Brewfile is the only way back, so it is
      # written first and the run stops if that fails.
      bf="$HOME/.setup-env.Brewfile.bak-$(date +%Y%m%d-%H%M%S)"
      need_destructive \
        "uninstall Homebrew and every formula and cask with it" \
        "brew bundle dump --file=$HOME/.setup-env.Brewfile --force" \
        "/bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/uninstall.sh)\"" \
        "tools/install_homebrew.sh" \
        "brew bundle install --file=$HOME/.setup-env.Brewfile"
      echo "saving what is installed to $bf (the only way back)"
      run brew bundle dump --file="$bf" --force || {
        echo "Could not write $bf; refusing to uninstall Homebrew without it." >&2
        exit 1
      }
      echo "uninstalling homebrew (asks for your password)"
      if [ "$DRY" -eq 1 ]; then
        echo "[dry-run] NONINTERACTIVE=1 /bin/bash -c \"\$(curl -fsSL .../uninstall.sh)\""
      else
        NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/uninstall.sh)" || {
          echo "Uninstall failed; Homebrew is still here. Nothing else was changed." >&2
          exit 1
        }
      fi
      # Falls through to the install below, then says how to get the rest back.
      REINSTALL_BREWFILE="$bf" ;;
  esac
fi

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Xcode Command Line Tools are required. Install them, then re-run:"
  echo "  xcode-select --install"
  [ "$DRY" -eq 1 ] || exit 1
fi

echo "installing homebrew"
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] NONINTERACTIVE=1 /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
else
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || exit 1
fi

# Formulae and casks are NOT reinstalled here: that is hours of building, and it
# is the user's call when to start it.
if [ -n "${REINSTALL_BREWFILE:-}" ]; then
  echo ""
  echo "Homebrew is back, but empty. To put the formulae and casks back:"
  echo "    brew bundle install --file=$REINSTALL_BREWFILE"
fi
