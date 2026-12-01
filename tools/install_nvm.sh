#!/usr/bin/env bash
# Install nvm into ~/.nvm without editing shell rc files.
# Safe to re-run. Portable zshrc/bashrc already source nvm when present.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"

export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [ -s "$NVM_DIR/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "$NVM_DIR/nvm.sh"
  case "$MODE" in
    install)
      echo "already installed: nvm ($(nvm --version 2>/dev/null || echo present))"
      exit 0 ;;
    update)
      # nvm's own installer is also its updater: it replaces the scripts in
      # $NVM_DIR and leaves $NVM_DIR/versions (your Node builds) alone. So an
      # update is just the install below, which is where this falls through to.
      echo "updating nvm from $(nvm --version 2>/dev/null) to the pinned release"
      ;;
    reinstall)
      # $NVM_DIR goes, Node versions and their global packages with it. The
      # version list and the default alias are recorded and rebuilt; global npm
      # packages are only listed, because reinstalling them can pull in
      # different versions than the user had.
      need_destructive \
        "move $NVM_DIR aside and reinstall every Node version in it" \
        "nvm ls --no-colors > /tmp/my-nodes   # keep the list" \
        "npm ls -g --depth=0 > /tmp/my-npm-globals" \
        "mv $NVM_DIR $NVM_DIR.bak-\$(date +%Y%m%d-%H%M%S)" \
        "tools/install_nvm.sh" \
        "nvm install <each version from /tmp/my-nodes>"
      NODE_VERSIONS="$(nvm ls --no-colors 2>/dev/null | sed -n 's/.*\(v[0-9][0-9.]*\).*/\1/p' | sort -u | tr '\n' ' ')"
      NODE_DEFAULT="$(nvm alias default 2>/dev/null | sed -n 's/^default -> \([^ ]*\).*/\1/p')"
      NPM_GLOBALS="$(npm ls -g --depth=0 2>/dev/null | sed -n 's/^[^ ]* \(.*\)$/\1/p' | tr '\n' ' ')"
      echo "will reinstall these Node versions afterwards: ${NODE_VERSIONS:-none} (default: ${NODE_DEFAULT:-none})"
      move_aside "$NVM_DIR" || exit 1
      NVM_BACKUP="$MOVED_ASIDE"
      ;;
  esac
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "curl is required to install nvm" >&2
  exit 1
fi

# Pin a known nvm release; bump when you want a newer installer.
NVM_VERSION="${NVM_VERSION:-v0.40.3}"
case "$MODE" in
  install) echo "installing nvm $NVM_VERSION" ;;
  *)       echo "running the nvm $NVM_VERSION installer ($MODE)" ;;
esac
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] PROFILE=/dev/null bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh)\""
else
  PROFILE=/dev/null bash -c "$(curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh")"
fi

if [ "$DRY" -eq 1 ]; then
  [ -n "${NODE_VERSIONS:-}" ] && for v in $NODE_VERSIONS; do echo "[dry-run] nvm install $v"; done
  [ -n "${NODE_DEFAULT:-}" ] && echo "[dry-run] nvm alias default $NODE_DEFAULT"
  exit 0
fi

if [ ! -s "$NVM_DIR/nvm.sh" ]; then
  echo "nvm did not install." >&2
  if [ -n "${NVM_BACKUP:-}" ]; then
    echo "  Your old one is still at $NVM_BACKUP." >&2
    echo "  To put it back:  rm -rf $NVM_DIR && mv $NVM_BACKUP $NVM_DIR" >&2
  fi
  exit 1
fi

# shellcheck disable=SC1091
. "$NVM_DIR/nvm.sh"
echo "installed: nvm $(nvm --version 2>/dev/null)"

# Put the Node versions back after a reinstall. One failure does not stop the
# rest; what failed is listed with the command to retry it.
if [ -n "${NODE_VERSIONS:-}" ]; then
  failed=""
  for v in $NODE_VERSIONS; do
    echo "reinstalling node $v"
    nvm install "$v" || failed="$failed $v"
  done
  if [ -n "${NODE_DEFAULT:-}" ]; then
    nvm alias default "$NODE_DEFAULT" || echo "WARNING: could not set the default alias to $NODE_DEFAULT" >&2
  fi
  if [ -n "${NPM_GLOBALS:-}" ]; then
    echo ""
    echo "Global npm packages are NOT reinstalled (versions would drift). You had:"
    echo "    $NPM_GLOBALS"
    echo "  Install the ones you still want with:  npm install -g <name>"
  fi
  if [ -n "$failed" ]; then
    echo ""
    echo "These Node versions did not install:$failed"
    for v in $failed; do echo "    nvm install $v"; done
    echo "  The old tree is still at ${NVM_BACKUP:-the backup}."
    exit 1
  fi
else
  echo "Optional: nvm install --lts"
fi
