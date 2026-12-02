#!/usr/bin/env bash
# Produce scrubbed COPIES of your real shell rc files in _review/dotfiles/ for you to read before publishing.
# Usage: ./scripts/export-dotfiles.sh [file ...]
#   default: the rc files below, PLUS every dotfile variant your shells source
#   (the DOTFILE_* globs in env.conf -- ~/.alias, ~/.aliases, ~/.alias.local,
#   ~/.company.alias, ~/.exports, ~/.functions and so on). Those are exactly the
#   files most likely to hold employer aliases, hostnames and paths, so leaving
#   them out of the export was a hole: you would publish dotfiles/ having
#   reviewed only half of what your shell actually loads.
set -u; . "$(dirname "$0")/lib.sh"
# scripts/lib.sh stays dependency-free on purpose (see its header), so this one
# script opts in to lib/common.bash for dotfile_candidates. It is run by hand and
# never on the login path, so the cost is nothing.
# shellcheck source=../lib/common.bash
. "$ROOT/lib/common.bash"
OUT="$ROOT/_review/dotfiles"; mkdir -p "$OUT"; BL="$(blocklist_pattern)"
if [ $# -eq 0 ]; then
  set -- "$HOME/.zshrc" "$HOME/.bashrc" "$HOME/.cshrc" "$HOME/.tcshrc" "$HOME/.zprofile" "$HOME/.bash_profile"
  # Only the ones a shell really sources: a skipped or debris match is not yours
  # to review. Read with -r so a name with a space or backslash survives.
  while IFS='|' read -r _st _path; do
    [ "$_st" = source ] || continue
    set -- "$@" "$_path"
  done <<EOF
$(dotfile_candidates)
EOF
  unset _st _path
fi
for src in "$@"; do
  [ -f "$src" ] || { echo "skip (not found): $src"; continue; }
  name="$(basename "$src" | sed 's/^\.//')"; dst="$OUT/$name"; rm_log="$OUT/$name.removed.txt"; : > "$rm_log"
  n=0; ln=0
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln+1)); drop=""
    echo "$line" | grep -qE "$SECRET_RE" && drop="secret-pattern"
    [ -z "$drop" ] && echo "$line" | grep -Ei "^[[:space:]]*(export|setenv|set)?[[:space:]]*[A-Za-z0-9_]*(key|token|secret|passw|credential|auth)[A-Za-z0-9_]*[[:space:]=]" | grep -qvE '^[[:space:]]*#' && drop="secret-assignment"
    [ -z "$drop" ] && [ -n "$BL" ] && echo "$line" | grep -qEi "$BL" && drop="blocklist"
    [ -z "$drop" ] && echo "$line" | grep -qE '(ssh|scp|rsync)[^#]*@|[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}' && drop="host-or-ip"
    if [ -n "$drop" ]; then
      n=$((n+1))
      # Log the line NUMBER and the reason only. Never any of the line itself:
      # cutting the first N characters of "export API_TOKEN=secret" still logs
      # the secret, and this file lands on disk next to the scrubbed copy.
      echo "line $ln: [$drop]" >> "$rm_log"
      echo "# [removed: $drop]" >> "$dst.tmp"
    else echo "$line" | sed -E "s#$HOME#\$HOME#g; s#/Users/[A-Za-z0-9._-]+#\$HOME#g; s#/home/[A-Za-z0-9._-]+#\$HOME#g" >> "$dst.tmp"; fi
  done < "$src"
  mv "$dst.tmp" "$dst"; echo "$src -> _review/dotfiles/$name  ($n line(s) removed; line numbers and reasons in $name.removed.txt, never the text)"
done
echo "NEXT: read each file in _review/dotfiles/, move keepers into dotfiles/, move employer bits to ~/.zshrc.local, then run scripts/scan.sh"
