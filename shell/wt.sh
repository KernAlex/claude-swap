# claude-worktree-observer: wt() — live-sync a worktree to your main checkout
# Source this file from your .zshrc or .bashrc

wt() {
  local repo_root
  repo_root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Not in a git repo"; return 1; }

  local wt_dir="$repo_root/.claude/worktrees"
  local pid_file="$repo_root/.claude/.wt-observer-pid"
  local stash_marker="$repo_root/.claude/.wt-observer-stash"

  # Detect default branch
  local default_branch
  default_branch=$(git -C "$repo_root" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's|refs/remotes/origin/||')
  [ -z "$default_branch" ] && default_branch="master"

  # Stop any existing watcher (but don't reset files yet)
  if [ -f "$pid_file" ]; then
    local old_pid
    old_pid=$(cat "$pid_file")
    pkill -P "$old_pid" 2>/dev/null
    kill "$old_pid" 2>/dev/null
    rm -f "$pid_file"
  fi
  pkill -f "fswatch.*${repo_root}/.claude/worktrees" 2>/dev/null
  sleep 0.1

  # Build selection list from directories that actually exist
  local wt_names=""
  if [ -d "$wt_dir" ]; then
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

  cd "$repo_root"

  # Stop observing — reset and pop stash
  if [[ "$selected" == *"(stop observing)"* ]]; then
    git checkout -- . 2>/dev/null
    git clean -fd 2>/dev/null
    if [ -f "$stash_marker" ]; then
      git stash pop 2>/dev/null
      rm -f "$stash_marker"
    fi
    echo "→ restored to clean working tree"
    return 0
  fi

  local wt_path="$wt_dir/$selected"

  if [ ! -d "$wt_path" ]; then
    echo "Worktree not found: $wt_path"
    return 1
  fi

  # Only stash on first observation (not when switching between worktrees)
  if [ ! -f "$stash_marker" ]; then
    if ! git diff --quiet || ! git diff --cached --quiet; then
      git stash push -m "wt-observer: auto-stash before observing"
      echo "  stashed uncommitted changes"
    fi
    touch "$stash_marker"
  fi

  # Reset to clean state then immediately apply new worktree's changes
  # This is a single atomic-ish operation: restore master, overwrite with worktree diff
  git checkout -- . 2>/dev/null
  git clean -fd 2>/dev/null

  # Sync files that differ from the default branch (committed + uncommitted)
  _wt_sync() {
    local wt="$1" dest="$2" base="$3"
    local changed
    changed=$( (git -C "$wt" diff --name-only "$base" 2>/dev/null; git -C "$wt" diff --name-only 2>/dev/null) | sort -u )
    [ -z "$changed" ] && return 0
    echo "$changed" | rsync -a --files-from=- "$wt/" "$dest/" 2>/dev/null
  }

  _wt_sync "$wt_path" "$repo_root" "$default_branch"
  echo "→ observing $selected"

  # Watch for changes
  (
    fswatch -o "$wt_path" \
      --exclude='\.git' \
      --exclude='node_modules' \
      --exclude='\.venv' \
      --exclude='__pycache__' \
      --exclude='\.next' \
      --exclude='dist' \
      --exclude='build' \
      | while read -r; do
          if [ ! -d "$wt_path" ]; then exit 0; fi
          changed=$( (git -C "$wt_path" diff --name-only "$default_branch" 2>/dev/null; git -C "$wt_path" diff --name-only 2>/dev/null) | sort -u )
          [ -z "$changed" ] && continue
          echo "$changed" | rsync -a --files-from=- "$wt_path/" "$repo_root/" 2>/dev/null
        done
  ) &
  disown

  echo "$!" > "$pid_file"
  echo "  run 'wt' and select '$default_branch' to stop"
}
