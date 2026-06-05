# claude-worktree-observer

**See every edit your AI agent makes — the instant it makes it.**

When Claude Code works in a git worktree, your dev server in the main checkout goes dark. You're blind until the agent commits and pushes. This tool fixes that with live file-syncing — no commits, no pushes, no waiting.

## How It Works

```mermaid
flowchart LR
    subgraph Worktree["Claude Code (worktree)"]
        A[Agent edits files]
    end

    subgraph Observer["wt observer"]
        B[fswatch detects change]
        C[rsync to main checkout]
    end

    subgraph Main["Your Terminal (main checkout)"]
        D[Dev server hot-reloads]
        E[You see changes live]
    end

    A --> B --> C --> D --> E
```

## The Problem

Claude Code's `--worktree` flag isolates agent work into a separate directory. Great for safety — terrible for visibility:

- Your dev server watches the **main checkout**, not the worktree
- You can't see what the agent is doing until it commits and pushes
- Multiple background agents on different branches? Good luck switching between them

## The Solution

One command: `wt`

```bash
$ cd my-project
$ wt
```

An fzf picker shows all active Claude worktrees. Select one, and every file change syncs to your main checkout in real-time. Your dev server hot-reloads as if you were typing the code yourself.

When you're done, run `wt` again and select **master** — your working tree is restored exactly how you left it.

```mermaid
sequenceDiagram
    participant You
    participant wt
    participant Main as Main Checkout
    participant WT as Worktree

    You->>wt: select worktree
    wt->>Main: git stash (save your work)
    wt->>Main: initial rsync from worktree
    
    loop Every file change
        WT->>wt: fswatch event
        wt->>Main: rsync (instant)
        Main->>You: dev server hot-reloads
    end

    You->>wt: select master
    wt->>Main: kill watcher
    wt->>Main: git checkout -- .
    wt->>Main: git stash pop (restore your work)
```

## Installation

```bash
git clone https://github.com/YOUR_USERNAME/claude-worktree-observer.git ~/.claude-worktree-observer
cd ~/.claude-worktree-observer
./install.sh
```

### Dependencies

| Tool | Purpose | Install |
|------|---------|---------|
| `fswatch` | Cross-platform file watcher | `brew install fswatch` / `apt install fswatch` |
| `fzf` | Fuzzy picker for worktree selection | `brew install fzf` / `apt install fzf` |

The install script checks for both and tells you what's missing.

## Usage

### Start observing

```bash
cd your-project
wt
# → pick a worktree from the list
# → dev server starts showing agent's changes live
```

### Stop observing

```bash
wt
# → select "master (stop observing)"
# → working tree restored, stash popped
```

### What gets synced

All source files. These directories are excluded to avoid blowing up your dev server:

- `.git`
- `node_modules`
- `.venv`
- `__pycache__`
- `.next`, `dist`, `build`

### What gets cleaned up

`wt` lists worktrees by directory existence — when an agent is killed and Claude Code removes the worktree directory, it simply disappears from the picker next time you run `wt`. No manual cleanup needed.

## FAQ

**Does Claude need to know about this?**  
No. Zero configuration on the agent side. No CLAUDE.md instructions, no hooks, no special behavior. The agent just writes files normally.

**What if I have uncommitted changes?**  
They're auto-stashed before syncing starts, and restored when you stop observing.

**Can I observe multiple worktrees at once?**  
One at a time per repo. Run `wt` again to switch between them instantly.

**Can I run `wt` from a different terminal session?**  
Yes. State is stored in files (`.claude/.wt-observer-pid`, `.claude/.wt-observer-stash`), not shell variables. Closing a terminal mid-observation is safe — the next `wt` call cleans up stale processes automatically.

**What if two terminals run `wt` on the same repo?**  
Don't. One observer per repo. Running `wt` from two terminals simultaneously will cause conflicting syncs. Use one terminal for observing, others for whatever else.

**Does this work with any Claude Code mode?**  
Yes — `claude --worktree`, background agents, `claude agents`, anything that creates a worktree under `.claude/worktrees/`.

**What about non-git repos?**  
Git only. Worktrees are a git concept, and Claude Code only creates them in git repos.

## License

MIT
