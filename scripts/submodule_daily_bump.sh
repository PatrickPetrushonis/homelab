#!/usr/bin/env bash
set -euo pipefail

# Daily bump of the homelab hub. Fast-forwards each submodule to its remote
# main and commits the parent's pointer changes in one commit. Never pushes.
#
# Usage: submodule_daily_bump.sh [-n]
#   -n    Dry run: fetch and report what would be bumped; change nothing.
#
# Exit status: 0 = nothing to do, or everything bumped; 1 = at least one
# submodule was skipped or failed (see the log lines), or the run could not
# start. A skipped submodule never blocks the others from being bumped.

if (( BASH_VERSINFO[0] < 4 )); then
    echo "ERROR: bash 4.0+ required (current: $BASH_VERSION)" >&2
    exit 1
fi

require() { command -v "$1" &>/dev/null || { echo "ERROR: '$1' not found on PATH" >&2; exit 1; }; }
require git
require flock
require sha256sum

# Commits made as root would leave root-owned objects in the user's repo.
if [[ $EUID -eq 0 ]]; then
    echo "ERROR: do not run this with sudo, it writes git objects a normal user needs to own." >&2
    exit 1
fi

DRY_RUN=0
while getopts ":n" opt; do
    case "$opt" in
        n) DRY_RUN=1 ;;
        *) echo "Usage: $0 [-n]" >&2; exit 1 ;;
    esac
done

# The homelab root is resolved from this script's location, not the caller's
# current directory, so a timer and a terminal run behave identically.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BRANCH="main"   # matches 'branch = main' for every submodule in .gitmodules

cd "$ROOT"
if [[ ! -f .gitmodules ]]; then
    echo "ERROR: no .gitmodules in $ROOT" >&2
    exit 1
fi

# One lock per homelab root; the key is the canonical path.
LOCK_HASH="$(printf '%s' "$ROOT" | sha256sum | cut -d' ' -f1)"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/homelab_submodule_daily_bump_${LOCK_HASH}.lock"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    echo "ERROR: another run is already active against $ROOT" >&2
    exit 1
fi
trap 'rm -f "$LOCK_FILE" 2>/dev/null || true' EXIT

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

# Outputs of process_submodule, read by the main flow below:
#   BUMP_NAMES  submodule paths whose pointer will change (appended)
#   SKIP_COUNT  number of submodules skipped or failed (incremented)
BUMP_NAMES=()
SKIP_COUNT=0

# Brings one submodule to the remote main when that is a fast-forward, then
# records it in BUMP_NAMES if the parent's pinned commit differs from the
# resulting commit. Skips (and counts) a submodule that is uninitialized, not
# on main, has uncommitted changes, has local commits the remote lacks, or
# fails to fetch. In dry-run mode the submodule is fetched but never moved.
process_submodule() {
    local path="$1" current local_sha remote_sha new_sha pinned_sha

    if [[ ! -e "$path/.git" ]]; then
        log "SKIPPING (not initialized): $path"
        SKIP_COUNT=$((SKIP_COUNT + 1))
        return
    fi

    current="$(git -C "$path" symbolic-ref -q --short HEAD)" || current=""
    if [[ "$current" != "$BRANCH" ]]; then
        log "SKIPPING (on '${current:-detached HEAD}', not $BRANCH): $path"
        SKIP_COUNT=$((SKIP_COUNT + 1))
        return
    fi

    if [[ -n "$(git -C "$path" status --porcelain)" ]]; then
        log "SKIPPING (uncommitted changes): $path"
        SKIP_COUNT=$((SKIP_COUNT + 1))
        return
    fi

    if ! git -C "$path" fetch --quiet origin "$BRANCH"; then
        log "FAILED (fetch): $path"
        SKIP_COUNT=$((SKIP_COUNT + 1))
        return
    fi

    local_sha="$(git -C "$path" rev-parse HEAD)"
    remote_sha="$(git -C "$path" rev-parse FETCH_HEAD)"
    new_sha="$local_sha"

    if [[ "$local_sha" != "$remote_sha" ]]; then
        if ! git -C "$path" merge-base --is-ancestor "$local_sha" "$remote_sha"; then
            log "SKIPPING (local $BRANCH has commits the remote lacks, or has diverged): $path"
            SKIP_COUNT=$((SKIP_COUNT + 1))
            return
        fi
        if (( DRY_RUN )); then
            new_sha="$remote_sha"
        elif git -C "$path" merge --quiet --ff-only "$remote_sha"; then
            new_sha="$remote_sha"
        else
            log "FAILED (fast-forward): $path"
            SKIP_COUNT=$((SKIP_COUNT + 1))
            return
        fi
    fi

    pinned_sha="$(git rev-parse "HEAD:$path")"
    if [[ "$new_sha" != "$pinned_sha" ]]; then
        log "CHANGED: $path ${pinned_sha:0:7} -> ${new_sha:0:7}"
        BUMP_NAMES+=("$path")
    else
        log "UNCHANGED: $path ${pinned_sha:0:7}"
    fi
}

if (( DRY_RUN )); then
    log "[DRY RUN] no submodule will be moved and nothing will be committed"
else
    log "[LIVE]"
fi

SUBMODULE_PATHS=()
while read -r _ sub_path; do
    SUBMODULE_PATHS+=("$sub_path")
done < <(git config -f .gitmodules --get-regexp '^submodule\..*\.path$')

if (( ${#SUBMODULE_PATHS[@]} == 0 )); then
    echo "ERROR: no submodule paths found in .gitmodules" >&2
    exit 1
fi

for sub_path in "${SUBMODULE_PATHS[@]}"; do
    process_submodule "$sub_path"
done

if (( ${#BUMP_NAMES[@]} == 0 )); then
    log "Nothing to bump."
else
    joined="$(IFS=,; echo "${BUMP_NAMES[*]}")"
    joined="${joined//,/, }"
    message="Changed the pinned revision of ${joined} by updating each submodule pointer to its latest ${BRANCH} commit."
    if (( DRY_RUN )); then
        log "[DRY RUN] Would commit: $message"
    else
        git add -- "${BUMP_NAMES[@]}"
        git commit --quiet -m "$message" -- "${BUMP_NAMES[@]}"
        log "Committed: $message"
        if ahead="$(git rev-list --count '@{upstream}..HEAD' 2>/dev/null)"; then
            log "homelab is ${ahead} commit(s) ahead of its upstream; push is manual."
        else
            log "homelab has no upstream configured; push is manual."
        fi
    fi
fi

if (( SKIP_COUNT > 0 )); then
    log "$SKIP_COUNT submodule(s) skipped or failed."
    exit 1
fi
exit 0
