#!/usr/bin/env bash
# Installs claude-worktree-observer:
#   1. Checks dependencies (fswatch, fzf)
#   2. Adds shell function source to ~/.zshrc (or ~/.bashrc)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_SCRIPT="$SCRIPT_DIR/shell/wt.sh"

echo "Installing claude-worktree-observer..."

# 1. Check dependencies
MISSING=""

if ! command -v fswatch &>/dev/null; then
  MISSING="$MISSING fswatch"
fi

if ! command -v fzf &>/dev/null; then
  MISSING="$MISSING fzf"
fi

if ! command -v rsync &>/dev/null; then
  MISSING="$MISSING rsync"
fi

if [ -n "$MISSING" ]; then
  echo "  [error] Missing dependencies:$MISSING"
  echo ""
  if [[ "$(uname)" == "Darwin" ]]; then
    echo "  Install with: brew install$MISSING"
  else
    echo "  Install with: sudo apt install$MISSING"
  fi
  exit 1
fi

echo "  [ok] dependencies: fswatch, fzf, rsync"

# 2. Add source line to shell rc
SHELL_RC="$HOME/.zshrc"
[[ "$SHELL" == *bash* ]] && SHELL_RC="$HOME/.bashrc"

SOURCE_LINE="source \"$SHELL_SCRIPT\"  # claude-worktree-observer"

if grep -qF "claude-worktree-observer" "$SHELL_RC" 2>/dev/null; then
  if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' '/claude-worktree-observer/d' "$SHELL_RC"
  else
    sed -i '/claude-worktree-observer/d' "$SHELL_RC"
  fi
  echo "$SOURCE_LINE" >> "$SHELL_RC"
  echo "  [ok] updated path in $SHELL_RC"
else
  echo "" >> "$SHELL_RC"
  echo "$SOURCE_LINE" >> "$SHELL_RC"
  echo "  [ok] added to $SHELL_RC"
fi

echo ""
echo "Done! Restart your shell or run: source $SHELL_RC"
echo ""
echo "Usage:"
echo "  cd <your-repo>"
echo "  wt              # select a worktree to live-sync"
echo ""
echo "Your dev server will hot-reload on every edit Claude makes — no commits needed."
