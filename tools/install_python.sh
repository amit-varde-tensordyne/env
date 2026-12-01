#!/usr/bin/env bash
# Install one or more Python versions via pyenv and upgrade pip on the global one.
# Safe to re-run; skips versions already installed.
#
# Usage:
#   ./tools/install_python.sh [--dry-run] [--update|--reinstall] [--global VER] [VER ...]
# Defaults match this Mac's current set: 3.10.16 3.11.8 3.13.11 (global 3.11.8).
#
# --update has no meaning here: a Python version is pinned, not upgraded in
# place. Moving to a newer one is a deliberate choice, so the script says how
# instead of guessing. --reinstall rebuilds the versions it manages; the
# packages in them are saved to a file first but not reinstalled.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"

DEFAULT_VERSIONS="3.10.16 3.11.8 3.13.11"
GLOBAL_DEFAULT="3.11.8"
global="$GLOBAL_DEFAULT"
versions=""
prev=""
for a in "$@"; do
  if [ "$prev" = "--global" ]; then
    global="$a"
    prev=""
    continue
  fi
  case "$a" in
    --dry-run|--update|--reinstall|--allow-destructive) ;;
    --global) prev="--global" ;;
    --global=*) global="${a#--global=}" ;;
    # An unknown flag must not be mistaken for a version number: that used to
    # make "install_python.sh --whatever" try to build Python "--whatever".
    --*) echo "unknown option: $a" >&2; exit 2 ;;
    *) versions="$versions $a" ;;
  esac
done
[ -z "$prev" ] || { echo "--global requires a version" >&2; exit 1; }
[ -n "$versions" ] || versions="$DEFAULT_VERSIONS"

if [ "$MODE" = update ]; then
  # Deliberately no path: pyenv keeps each version side by side, so "update"
  # would mean building a different version and moving global onto it - a
  # choice, not a maintenance step. Say how, and let the user decide.
  # Checked before ensure_pyenv: it needs nothing from pyenv, and "no update
  # path" is the useful answer even on a machine where pyenv is not on PATH.
  no_mode_path \
    "pyenv install 3.13.11          # or whichever version you want" \
    "pyenv global 3.13.11           # make it the default" \
    "edit DEFAULT_VERSIONS in tools/install_python.sh to keep it"
fi

ensure_pyenv || exit 1

fail=0

if [ "$MODE" = reinstall ]; then
  # Rebuilding a version throws away everything pip put in it. The package list
  # is saved per version so it can be put back by hand; reinstalling it here
  # would resolve to today's versions and quietly change what the user had.
  need_destructive \
    "rebuild python$versions and lose the packages installed in them" \
    "pip freeze > ~/my-packages.txt   # per version, while it still exists" \
    "pyenv uninstall -f <version>" \
    "pyenv install <version>" \
    "pip install -r ~/my-packages.txt"
  : "${STAMP:=$(date +%Y%m%d-%H%M%S)}"
  for ver in $versions; do
    pyenv versions --bare 2>/dev/null | grep -qx "$ver" || continue
    froze="$HOME/.setup-env.pip-freeze-$ver.bak-$STAMP"
    echo "saving the package list of python $ver to $froze"
    if [ "$DRY" -eq 1 ]; then
      echo "[dry-run] PYENV_VERSION=$ver pyenv exec pip freeze > $froze"
    else
      PYENV_VERSION="$ver" pyenv exec pip freeze > "$froze" 2>/dev/null \
        || echo "WARNING: could not read the package list of $ver; rebuilding it anyway." >&2
    fi
    echo "removing python $ver"
    run pyenv uninstall -f "$ver" || { echo "failed to remove: python $ver" >&2; fail=1; }
  done
fi

for ver in $versions; do
  if pyenv versions --bare 2>/dev/null | grep -qx "$ver"; then
    echo "already installed: python $ver"
    continue
  fi
  echo "installing python $ver"
  if [ "$DRY" -eq 1 ]; then
    echo "[dry-run] pyenv install $ver"
  else
    pyenv install -s "$ver" || { echo "failed: python $ver" >&2; fail=1; }
  fi
done

if [ "$MODE" = reinstall ] && [ "$DRY" -eq 0 ]; then
  echo ""
  echo "Package lists were saved to $HOME/.setup-env.pip-freeze-<version>.bak-$STAMP"
  echo "  Put the ones you want back with:  pip install -r <that file>"
fi

echo "setting global python: $global"
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] pyenv global $global"
else
  if pyenv versions --bare 2>/dev/null | grep -qx "$global"; then
    pyenv global "$global"
  else
    echo "global version not installed: $global" >&2
    fail=1
  fi
fi

# Keep pip current on the active interpreter (same as pydev-install).
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] python -m pip install --upgrade pip"
elif command -v python >/dev/null 2>&1; then
  echo "upgrading pip"
  python -m pip install --upgrade pip || fail=1
else
  echo "python not on PATH after pyenv init; skip pip upgrade" >&2
fi

if [ "$DRY" -eq 0 ] && command -v python >/dev/null 2>&1; then
  echo "python: $(command -v python) ($(python --version 2>&1))"
  command -v pip >/dev/null 2>&1 && echo "pip: $(command -v pip) ($(pip --version 2>&1))"
fi
exit $fail
