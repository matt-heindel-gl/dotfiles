# Tool preferences

- Never use ad-hoc `python3`/`node`/`ruby` heredocs, `sed -i`, or one-off shell scripts to edit or search files. Use the Edit, Write, Read, and Grep tools instead — they don't carry the same permission/approval overhead as arbitrary shell execution, and they're just as capable for text edits, find/replace, and searches.
- Only drop into Bash for things those tools genuinely can't do: running tests/builds, git, gh, docker, package managers, etc.

# Git worktrees

- Never create worktree directories in `~/code/` (no `~/code/<repo>-<topic>` siblings), in `/tmp`, or anywhere else outside the main repo's `.claude/worktrees/`.
- Prefer the built-ins, which use `<repo>/.claude/worktrees/<name>` automatically: the EnterWorktree tool, Agent `isolation: "worktree"`, or `claude -w <name>`.
- If you must run git yourself: `git -C <main-repo-root> worktree add .claude/worktrees/<name> -b <branch> [<base>]`. Use the main clone's root, not another worktree's.
- A PreToolUse hook (`~/.claude/hooks/worktree-guard.py`) blocks other locations. If a skill or doc says otherwise, use `<repo>/.claude/worktrees/<name>` instead and say so.
- Remove worktrees you created when the work is merged or abandoned (`git worktree remove`), unless the user wants to keep them.
