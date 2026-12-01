#!/usr/bin/env bash
# Install pyenv + pyenv-virtualenv (via https://pyenv.run). Safe to re-run.
# Does not edit shell rc files; the shell setup in this repo (lib/init-pyenv.bash) inits pyenv when present.
# macOS: build dependencies via brew. Linux: via apt/dnf/yum/pacman when root is
# available, otherwise it warns and carries on (pyenv itself installs in ~/.pyenv).
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"

export PYENV_ROOT="${PYENV_ROOT:-$HOME/.pyenv}"
if [ -x "$PYENV_ROOT/bin/pyenv" ] || command -v pyenv >/dev/null 2>&1; then
  ensure_pyenv || exit 1
  case "$MODE" in
    install)
      echo "already installed: pyenv ($(pyenv --version 2>/dev/null || echo present))"
      if [ -d "$PYENV_ROOT/plugins/pyenv-virtualenv" ]; then
        echo "already present: pyenv-virtualenv"
      else
        echo "NOTE: pyenv-virtualenv plugin missing under $PYENV_ROOT/plugins"
      fi
      exit 0 ;;
    update)
      # pyenv.run installs pyenv and its plugins as git checkouts, so a
      # fast-forward of each one is the whole update. The built Pythons under
      # $PYENV_ROOT/versions are not touched. --ff-only on purpose: a local
      # commit in there is the user's and must not be thrown away quietly.
      if [ ! -d "$PYENV_ROOT/.git" ]; then
        no_mode_path "ls $PYENV_ROOT   # not a git checkout; reinstall it instead"
      fi
      rc=0
      echo "updating pyenv"
      run git -C "$PYENV_ROOT" pull --ff-only || rc=1
      for plug in "$PYENV_ROOT"/plugins/*/; do
        [ -d "$plug/.git" ] || continue
        echo "updating plugin $(basename "$plug")"
        run git -C "$plug" pull --ff-only || rc=1
      done
      [ "$rc" -eq 0 ] || echo "One or more checkouts would not fast-forward; see above." >&2
      exit $rc ;;
    reinstall)
      # Everything under $PYENV_ROOT goes, every built Python included, so the
      # version list and the global setting are recorded first and rebuilt
      # afterwards. Building several Pythons takes a long time: say so.
      need_destructive \
        "move $PYENV_ROOT aside, taking every Python in it (install_python.sh rebuilds them; slow)" \
        "pyenv versions --bare > /tmp/my-pythons   # keep the list" \
        "mv $PYENV_ROOT $PYENV_ROOT.bak-\$(date +%Y%m%d-%H%M%S)" \
        "tools/install_pyenv.sh" \
        "xargs -n1 pyenv install -s < /tmp/my-pythons"
      # The version list is written down before the tree moves, because it is
      # the one thing that cannot be recovered from the backup by a script.
      # Rebuilding the versions is install_python.sh's job, not this script's
      # (it owns $PYENV_ROOT/versions), and install.sh runs it next anyway.
      : "${STAMP:=$(date +%Y%m%d-%H%M%S)}"
      PY_LIST="$HOME/.setup-env.pyenv-versions.bak-$STAMP"
      PY_VERSIONS="$(pyenv versions --bare 2>/dev/null | tr '\n' ' ')"
      PY_GLOBAL="$(pyenv global 2>/dev/null | head -n 1)"
      echo "python versions in there now: ${PY_VERSIONS:-none} (global: ${PY_GLOBAL:-none})"
      if [ "$DRY" -eq 1 ]; then
        echo "[dry-run] write that list to $PY_LIST"
      else
        { echo "# pyenv versions before the reinstall of $(date '+%Y-%m-%d %H:%M:%S')"
          echo "# global: ${PY_GLOBAL:-none}"
          for v in $PY_VERSIONS; do echo "$v"; done; } > "$PY_LIST" \
          || { echo "Could not write $PY_LIST; refusing to move $PYENV_ROOT without the list." >&2; exit 1; }
        echo "saved that list to $PY_LIST"
      fi
      move_aside "$PYENV_ROOT" || exit 1
      PYENV_BACKUP="$MOVED_ASIDE"
      # pyenv is gone from this shell now; ensure_pyenv below picks the new one up.
      hash -r 2>/dev/null || true
      ;;
  esac
fi

for t in curl git; do
  command -v "$t" >/dev/null 2>&1 || { echo "$t is required to install pyenv" >&2; exit 1; }
done

install_python_build_deps || exit 1

echo "installing pyenv (pyenv.run includes pyenv-virtualenv)"
if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] curl -fsSL https://pyenv.run | bash"
else
  curl -fsSL https://pyenv.run | bash
fi

if [ "$DRY" -eq 1 ]; then
  exit 0
fi

ensure_pyenv || {
  if [ -n "${PYENV_BACKUP:-}" ]; then
    echo "pyenv did not install. Your old one is still at $PYENV_BACKUP." >&2
    echo "  To put it back:  rm -rf $PYENV_ROOT && mv $PYENV_BACKUP $PYENV_ROOT" >&2
  fi
  exit 1
}
echo "installed: $(pyenv --version 2>/dev/null || echo pyenv)"

if [ -n "${PYENV_BACKUP:-}" ]; then
  echo ""
  echo "pyenv is back, with no Python versions in it. To rebuild them (slow):"
  echo "    tools/install_python.sh        # the versions this repo manages"
  if [ -n "${PY_VERSIONS:-}" ]; then
    echo "  You had:$PY_VERSIONS (global: ${PY_GLOBAL:-none}), also saved in"
    echo "    ${PY_LIST:-the list above}"
    echo "  For a version install_python.sh does not manage:  pyenv install <version>"
  fi
  echo "  Packages inside those Pythons are gone; the old tree is at $PYENV_BACKUP."
else
  echo "Next: tools/install_python.sh  (or open a new shell so PATH picks up pyenv)"
fi
