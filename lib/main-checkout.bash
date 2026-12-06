# shellcheck shell=bash
# =============================================================================
# File:        lib/main-checkout.bash
# =============================================================================
#
# DESCRIPTION: Whether a path is the main checkout of its repo. setup-env.sh
#   (through main_checkout in lib/common.bash), `gu` (through wt_main) and
#   env-doctor all ask this. A path fragment such as `.claude/worktrees` is
#   not the question: Cursor's worktrees, and any other linked worktree, are
#   temporary too.
#
#   `git worktree list --porcelain` names the main worktree first, from any
#   worktree of the repo.
#
# FUNCTIONS:
#   main_checkout_path DIR  The main worktree path git prints, or nothing when
#                           DIR is not a checkout.
#   path_is_linked_worktree PATH
#                           Exit 0 when PATH lives in a linked worktree (not
#                           the main checkout). Exit 1 when it is the main
#                           checkout, or when git cannot say.
#
# =============================================================================

main_checkout_path() {
    git -C "$1" worktree list --porcelain 2>/dev/null \
        | awk '/^worktree /{sub(/^worktree /, ""); print; exit}'
}

path_is_linked_worktree() {
    local target="$1" start top main
    [ -n "$target" ] || return 1
    if [ -d "$target" ]; then start="$target"; else start="$(dirname "$target")"; fi
    [ -d "$start" ] || return 1
    top="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null)" || return 1
    main="$(main_checkout_path "$top")"
    [ -n "$main" ] && [ -d "$main" ] || return 1
    [ "$(cd "$main" 2>/dev/null && pwd -P)" = "$(cd "$top" 2>/dev/null && pwd -P)" ] && return 1
    return 0
}
