---
name: worktree-sweep
description: Clean up finished git worktrees across the repos in ~/code. Removes worktrees whose PR is merged or closed, that have no uncommitted changes, and whose HEAD is in the PR head; reports the rest that need a look. Use when the user asks to clean up, prune, or list stale worktrees, or after their PRs merge.
---

# Worktree sweep

`sweep.sh` (next to this file) checks every linked worktree of every repo under `~/code`. A SessionStart hook already runs it with `--apply` in the background at most once a day, logging to `~/.claude/worktree-sweep.log`. This skill is for on-demand runs and for dealing with what the automatic run leaves behind.

## Steps

1. Dry run: `bash ~/.claude/skills/worktree-sweep/sweep.sh`. Each line is one worktree:
   - `WOULD-REMOVE`: PR merged or closed, clean, HEAD contained in the PR head, not in use. Safe; branches are kept.
   - `LOOK`: uncommitted changes, commits that aren't in the PR, locked, or removal failed. Never removed automatically.
   - `KEEP`: open PR, no PR, in use by a process, or GitHub couldn't be checked.
2. If the user asked to clean up, run `bash ~/.claude/skills/worktree-sweep/sweep.sh --apply`. Otherwise show the dry-run summary and ask.
3. For each `LOOK`, show what's there before suggesting anything (`git -C <path> status --short`, `git -C <path> log --oneline @{u}..` or against the PR head). Untracked build output such as `node_modules` is junk; modified source files or a local `.env` are not. Remove a `LOOK` worktree only with the user's go-ahead, and only with `git worktree remove` after the changes are committed, stashed, or confirmed disposable; never `--force` without that confirmation.
4. `KEEP` worktrees with no PR may be abandoned spikes. List them with their last commit date (`git -C <path> log -1 --format=%cs`) and let the user decide.

## Notes

- Deleting branches is out of scope unless the user asks. A merged branch whose HEAD equals the PR head can be deleted safely with `git branch -D`; GitHub keeps `refs/pull/<n>/head`.
- Removal deletes ignored files in the worktree (`node_modules`, `.venv`, copied `.env` files). That's fine for merged work.
- Override the scanned roots with `WORKTREE_SWEEP_ROOTS="dir1 dir2"`.
