#!/usr/bin/env bash
# Install Docker Desktop. Safe to re-run.
# Launch Docker.app once after install to finish setup; CLI is then on PATH.
set -u
. "$(dirname "$0")/lib.sh"
parse_mode "$@"
mac_only "Install Docker Engine for your distro: https://docs.docker.com/engine/install/ (needs root)."
case "$MODE" in
  # Docker Desktop also updates itself from inside the app; brew upgrade is the
  # same version bump, and "already up-to-date" counts as done (update_cask).
  update)    update_cask docker-desktop ;;
  reinstall) reinstall_cask docker-desktop ;;
  *)         install_cask docker-desktop "/Applications/Docker.app" docker ;;
esac
