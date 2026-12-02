# claude-worktree-observer: wt() — live-sync a worktree to your main checkout
# Source this file from your .zshrc or .bashrc

# Mirror the worktree's changes (vs the base branch) into the main checkout.
#   $1 worktree path   $2 main checkout (dest)   $3 base branch   $4 manifest file
# Handles: modifications, NEW/untracked files, deletions, and reverts — keeping
# dest == base + (worktree's diff). The manifest records EVERY file we sync into
# dest (tracked-in-worktree and untracked alike) so stop/switch can remove exactly
# what we added — even files later committed in the worktree — and never the user's.
_wt_sync() {
  local wt="$1" dest="$2" base="$3" manifest="$4"

  # Untracked (new) files in the worktree — git diff omits these, so add them
  # explicitly. --exclude-standard honours .gitignore (skips node_modules, etc).
  local wt_untracked overlay deleted keep
  wt_untracked=$(git -C "$wt" ls-files --others --exclude-standard 2>/dev/null | sort -u)

  # Files to push: tracked changes vs base that are NOT deletions, plus new files.
  overlay=$(
    { git -C "$wt" diff --name-only --diff-filter=d "$base" 2>/dev/null
      printf '%s\n' "$wt_untracked"
    } | sed '/^$/d' | sort -u
  )
  # Files the worktree deleted relative to base.
  deleted=$(git -C "$wt" diff --name-only --diff-filter=D "$base" 2>/dev/null | sed '/^$/d' | sort -u)

  # 1. Push current content of changed + new files.
  [ -n "$overlay" ] && printf '%s\n' "$overlay" | rsync -a --files-from=- "$wt/" "$dest/" 2>/dev/null

  # 2. Mirror deletions.
  if [ -n "$deleted" ]; then
    while IFS= read -r f; do [ -n "$f" ] && rm -f "$dest/$f"; done <<< "$deleted"
  fi

  # 3. Mirror reverts: tracked files now dirty in dest but no longer part of the
  #    worktree's diff (and not intentionally deleted) snap back to HEAD. Safe
  #    because the user's own tracked changes were stashed before observing, so
  #    any tracked dirtiness in dest is ours.
  keep=$(printf '%s\n%s\n' "$overlay" "$deleted" | sed '/^$/d' | sort -u)
  local dest_dirty to_restore
  dest_dirty=$(git -C "$dest" diff --name-only HEAD 2>/dev/null | sort -u)
  if [ -n "$dest_dirty" ]; then
    to_restore=$(comm -23 <(printf '%s\n' "$dest_dirty") <(printf '%s\n' "$keep"))
    if [ -n "$to_restore" ]; then
      while IFS= read -r f; do [ -n "$f" ] && git -C "$dest" checkout HEAD -- "$f" 2>/dev/null; done <<< "$to_restore"
    fi
  fi

  # 4. Mirror removed files: anything we synced before (in the manifest) that the
  #    worktree no longer produces. Only remove paths that are UNTRACKED in dest,
  #    so we never delete a file that legitimately belongs to the main branch.
  if [ -f "$manifest" ]; then
    local prev gone
    prev=$(sed '/^$/d' "$manifest" | sort -u)
    gone=$(comm -23 <(printf '%s\n' "$prev") <(printf '%s\n' "$overlay"))
    if [ -n "$gone" ]; then
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        git -C "$dest" ls-files --error-unmatch -- "$f" >/dev/null 2>&1 || rm -f "$dest/$f"
      done <<< "$gone"
    fi
  fi

  # Record EVERY file we synced (tracked-in-worktree + untracked), so stop/switch
  # can also clean up files that were later committed in the worktree.
  printf '%s\n' "$overlay" | sed '/^$/d' > "$manifest"
}

# Undo our overlay in dest without touching the user's stashed work: delete every
# synced file that is UNTRACKED in dest (per manifest) — these would otherwise
# orphan and block a later `git pull` — then restore any dest-tracked files we
# modified back to HEAD.
_wt_unsync() {
  local dest="$1" manifest="$2"
  if [ -f "$manifest" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      git -C "$dest" ls-files --error-unmatch -- "$f" >/dev/null 2>&1 || rm -f "$dest/$f"
    done < "$manifest"
    rm -f "$manifest"
  fi
  git -C "$dest" checkout -- . 2>/dev/null
}

wt() {
  local repo_root
  repo_root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Not in a git repo"; return 1; }

  local wt_dir="$repo_root/.claude/worktrees"
  local pid_file="$repo_root/.claude/.wt-observer-pid"
  local stash_marker="$repo_root/.claude/.wt-observer-stash"
  local observe_marker="$repo_root/.claude/.wt-observer-active"
  local synced_marker="$repo_root/.claude/.wt-observer-synced"

  # Detect default branch: origin/HEAD, else a local main/master, else main.
  local default_branch
  default_branch=$(git -C "$repo_root" symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null | sed 's|.*/||')
  if [ -z "$default_branch" ]; then
    local b
    for b in main master; do
      if git -C "$repo_root" show-ref --verify --quiet "refs/heads/$b"; then default_branch="$b"; break; fi
    done
  fi
  [ -z "$default_branch" ] && default_branch="main"

  # Stop any existing watcher (but don't reset files yet).
  if [ -f "$pid_file" ]; then
    local old_pid
    old_pid=$(cat "$pid_file")
    pkill -P "$old_pid" 2>/dev/null
    kill "$old_pid" 2>/dev/null
    rm -f "$pid_file"
  fi
  pkill -f "fswatch.*${repo_root}/.claude/worktrees" 2>/dev/null
  sleep 0.1

  # Build selection list from directories that actually exist.
  local wt_names=""
  if [ -d "$wt_dir" ]; then
    local d
    for d in "$wt_dir"/*/; do
      [ -d "$d" ] || continue
      wt_names="${wt_names:+$wt_names
}$(basename "$d")"
    done
  fi

  local options="$default_branch (stop observing)"
  [ -n "$wt_names" ] && options=$(printf "%s (stop observing)\n%s" "$default_branch" "$wt_names")

  local selected
  selected=$(echo "$options" | fzf --height=40% --reverse --header="Select worktree to observe")
  [ -z "$selected" ] && return 0

  # Stop observing — undo our overlay, refresh the base branch, then restore the
  # user's stashed work on top of the updated tree.
  if [[ "$selected" == *"(stop observing)"* ]]; then
    _wt_unsync "$repo_root" "$synced_marker"
    rm -f "$observe_marker"
    # The tree is clean here (overlay removed; the user's own changes are still
    # stashed), so this is the safe moment to fast-forward the base branch —
    # before the stash pop lays uncommitted work back on top.
    echo "  updating $default_branch (git pull --ff-only)…"
    if ! git -C "$repo_root" pull --ff-only; then
      echo "  ⚠ git pull --ff-only failed — $default_branch left as-is"
    fi
    if [ -f "$stash_marker" ]; then
      git -C "$repo_root" stash pop 2>/dev/null
      rm -f "$stash_marker"
    fi
    echo "→ restored to clean working tree ($default_branch up to date)"
    return 0
  fi

  local wt_path="$wt_dir/$selected"
  if [ ! -d "$wt_path" ]; then
    echo "Worktree not found: $wt_path"
    return 1
  fi

  # Fail loudly if the base ref is unusable — otherwise every diff is empty and
  # the sync silently does nothing.
  if ! git -C "$wt_path" rev-parse --verify --quiet "$default_branch^{commit}" >/dev/null; then
    echo "Base branch '$default_branch' not found — cannot diff worktree against it."
    return 1
  fi

  if [ -f "$observe_marker" ]; then
    # Already observing another worktree: clear its overlay before switching.
    _wt_unsync "$repo_root" "$synced_marker"
  else
    # First observation: stash the user's uncommitted work — tracked AND
    # untracked (-u), so new files in the main checkout are preserved, not
    # clobbered by the overlay. porcelain catches the untracked-only case that
    # `diff --quiet` misses.
    if [ -n "$(git -C "$repo_root" status --porcelain)" ]; then
      git -C "$repo_root" stash push -u -m "wt-observer: auto-stash before observing"
      touch "$stash_marker"
      echo "  stashed uncommitted changes (incl. untracked)"
    fi
    touch "$observe_marker"
  fi

  _wt_sync "$wt_path" "$repo_root" "$default_branch" "$synced_marker"
  echo "→ observing $selected"

  # Watch for changes and re-sync on every event. -r is REQUIRED: on Linux the
  # inotify monitor is non-recursive, so without it fswatch only watches the
  # worktree root and never fires for edits/new dirs nested below it (new dirs
  # are the visible victim — they have no other event to piggyback a re-sync on).
  # macOS's default FSEvents monitor is recursive, which is why this was missed.
  (
    fswatch -o -r "$wt_path" \
      --exclude='\.git' \
      --exclude='node_modules' \
      --exclude='\.venv' \
      --exclude='__pycache__' \
      --exclude='\.next' \
      --exclude='dist' \
      --exclude='build' \
      | while read -r; do
          if [ ! -d "$wt_path" ]; then exit 0; fi
          _wt_sync "$wt_path" "$repo_root" "$default_branch" "$synced_marker"
        done
  ) &
  disown

  echo "$!" > "$pid_file"
  echo "  run 'wt' and select '$default_branch' to stop"
}
