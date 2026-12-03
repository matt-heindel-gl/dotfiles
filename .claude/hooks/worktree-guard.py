#!/usr/bin/env python3
"""PreToolUse(Bash) guard: git worktrees may only live at <main-repo>/.claude/worktrees/<name>.

Denies `git worktree add|move` whose target is anywhere else. Fails open on anything it
can't parse, so it never blocks unrelated Bash calls.
"""
import json
import os
import re
import shlex
import subprocess
import sys

SEPARATORS = {"&&", "||", ";", "|", "&", "(", ")", ";;"}
GIT_OPTS_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path"}
ADD_OPTS_WITH_VALUE = {"-b", "-B", "--reason"}
HEREDOC = re.compile(r"<<-?\s*(['\"]?)(\w+)\1[^\n]*\n.*?\n\s*\2\s*(?=\n|$)", re.S)


def split_commands(command):
    command = HEREDOC.sub("", command).replace("\\\n", " ").replace("\n", " ; ")
    lexer = shlex.shlex(command, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    current = []
    for tok in lexer:
        if tok in SEPARATORS:
            if current:
                yield current
            current = []
        else:
            current.append(tok)
    if current:
        yield current


def resolve(path, base):
    path = os.path.expandvars(os.path.expanduser(path))
    if not os.path.isabs(path):
        path = os.path.join(base, path)
    return os.path.realpath(path)


def worktree_target(tokens, cwd):
    """Return (git_context_dir, target_path) for a git worktree add/move, else None."""
    while tokens and re.match(r"^\w+=", tokens[0]):
        tokens = tokens[1:]
    if not tokens or os.path.basename(tokens[0]) != "git":
        return None
    ctx, i = cwd, 1
    while i < len(tokens) and tokens[i].startswith("-"):
        opt = tokens[i]
        if opt in GIT_OPTS_WITH_VALUE and i + 1 < len(tokens):
            if opt == "-C":
                ctx = resolve(tokens[i + 1], ctx)
            i += 2
        else:
            i += 1
    if tokens[i:i + 1] != ["worktree"] or i + 1 >= len(tokens):
        return None
    sub, args = tokens[i + 1], tokens[i + 2:]
    if sub not in ("add", "move"):
        return None
    positional, j = [], 0
    while j < len(args):
        a = args[j]
        if a == "--":
            positional.extend(args[j + 1:])
            break
        if a in ADD_OPTS_WITH_VALUE:
            j += 2
            continue
        if not a.startswith("-"):
            positional.append(a)
        j += 1
    idx = 0 if sub == "add" else 1
    if len(positional) <= idx:
        return None
    return ctx, resolve(positional[idx], ctx)


def main_repo_root(ctx):
    try:
        out = subprocess.run(
            ["git", "-C", ctx, "rev-parse", "--path-format=absolute", "--git-common-dir"],
            capture_output=True, text=True, timeout=5,
        )
    except Exception:
        return None
    common = out.stdout.strip()
    if out.returncode != 0 or os.path.basename(common) != ".git":
        return None
    return os.path.realpath(os.path.dirname(common))


def deny(reason):
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }
    }))
    sys.exit(0)


def check(ctx, target):
    root = main_repo_root(ctx)
    parent = os.path.dirname(target)
    if root:
        if parent == os.path.join(root, ".claude", "worktrees"):
            return
    elif parent.endswith(os.sep + os.path.join(".claude", "worktrees")):
        return

    name = os.path.basename(target)
    if root:
        prefix = os.path.basename(root) + "-"
        if name.startswith(prefix) and len(name) > len(prefix):
            name = name[len(prefix):]
        where = os.path.join(root, ".claude", "worktrees", name)
        retry = "git -C {} worktree add .claude/worktrees/{} ...".format(shlex.quote(root), shlex.quote(name))
    else:
        where = "<main-repo-root>/.claude/worktrees/{}".format(name)
        retry = "git -C <main-repo-root> worktree add .claude/worktrees/{} ...".format(name)
    deny(
        "Worktree location blocked: {target}. Git worktrees go only in the main repo's "
        ".claude/worktrees/ directory, never as new folders in ~/code or elsewhere. "
        "Use {where} (e.g. `{retry}`), or prefer the EnterWorktree tool / Agent "
        "isolation: \"worktree\", which use that location automatically.".format(
            target=target, where=where, retry=retry)
    )


def main():
    try:
        payload = json.load(sys.stdin)
        command = payload.get("tool_input", {}).get("command", "")
        if "worktree" not in command:
            return
        cwd = payload.get("cwd") or os.getcwd()
        for tokens in split_commands(command):
            if tokens and tokens[0] == "cd":
                cwd = resolve(tokens[1] if len(tokens) > 1 else "~", cwd)
                continue
            hit = worktree_target(tokens, cwd)
            if hit:
                check(*hit)
    except SystemExit:
        raise
    except Exception:
        return


if __name__ == "__main__":
    main()
