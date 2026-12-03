#!/bin/bash
# Remove finished git worktrees across the repos under $WORKTREE_SWEEP_ROOTS (default ~/code).
# A worktree is removed only when its PR is merged or closed, it has no uncommitted changes,
# its HEAD is contained in the PR head, and no process is using it. Branches are kept.
#
#   sweep.sh            dry run: report what would be removed and what needs a look
#   sweep.sh --apply    remove eligible worktrees
#   sweep.sh --daily    at most once per 20h, run --apply in the background (log only)
set -u

ROOTS=${WORKTREE_SWEEP_ROOTS:-$HOME/code}
LOG=${WORKTREE_SWEEP_LOG:-$HOME/.claude/worktree-sweep.log}
STAMP=$HOME/.claude/state/worktree-sweep.stamp

case "${1:-}" in
  --daily)
    mkdir -p "$(dirname "$STAMP")"
    if [ -f "$STAMP" ] && [ -z "$(find "$STAMP" -mmin +1200 2>/dev/null)" ]; then exit 0; fi
    touch "$STAMP"
    nohup /bin/bash "$0" --apply >>"$LOG" 2>&1 </dev/null &
    exit 0 ;;
  --apply) MODE=apply ;;
  ""|--dry-run) MODE=dry ;;
  *) echo "usage: $0 [--dry-run|--apply|--daily]" >&2; exit 2 ;;
esac

[ "$MODE" = apply ] && echo "=== worktree sweep $(date '+%Y-%m-%d %H:%M:%S')"
busy=$(lsof -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')
n_removed=0; n_look=0; n_keep=0

report() {  # category name reason
  printf '%-13s %-55s %s\n' "$1" "$2" "$3"
  case "$1" in
    REMOVED|WOULD-REMOVE) n_removed=$((n_removed + 1)) ;;
    LOOK) n_look=$((n_look + 1)) ;;
    *) n_keep=$((n_keep + 1)) ;;
  esac
}

is_busy() {
  printf '%s\n' "$busy" | awk -v p="$1" '$0 == p || index($0, p "/") == 1 { f = 1 } END { exit !f }'
}

submodules_pushed() {
  [ -z "$(git -C "$1" submodule foreach --quiet --recursive \
    'git branch -r --contains HEAD 2>/dev/null | grep -q . || echo unpushed' 2>/dev/null)" ]
}

check() {  # main slug worktree head branch locked
  local main=$1 slug=$2 wt=$3 head=$4 branch=$5 locked=$6
  local name=${wt#$ROOT/} pr="" state="" prhead="" out

  if [ -n "$locked" ]; then report LOOK "$name" "locked; git worktree unlock it if no session is using it"; return; fi
  if is_busy "$wt"; then report KEEP "$name" "in use by a running process"; return; fi
  if [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]; then report LOOK "$name" "uncommitted changes"; return; fi
  if [ -z "$slug" ]; then report KEEP "$name" "repo has no GitHub origin; can't check PRs"; return; fi

  if [ -n "$branch" ]; then
    out=$(gh pr list --repo "$slug" --head "$branch" --state all --limit 1 \
      --json number,state,headRefOid --jq '.[0] | "\(.number) \(.state) \(.headRefOid)"' 2>/dev/null) \
      || { report KEEP "$name" "couldn't query GitHub"; return; }
  else
    out=$(gh api "repos/$slug/commits/$head/pulls" \
      --jq '[.[] | select(.merged_at != null)][0] | "\(.number) MERGED \(.head.sha)"' 2>/dev/null) \
      || { report KEEP "$name" "couldn't query GitHub"; return; }
  fi
  read -r pr state prhead <<EOF
$out
EOF

  case "$state" in
    OPEN) report KEEP "$name" "PR #$pr open"; return ;;
    MERGED|CLOSED) ;;
    *) report KEEP "$name" "${branch:-detached HEAD}: no merged or closed PR"; return ;;
  esac

  if [ "$head" != "$prhead" ]; then
    if ! { git -C "$main" fetch -q origin "refs/pull/$pr/head" 2>/dev/null \
           && git -C "$main" merge-base --is-ancestor "$head" FETCH_HEAD 2>/dev/null; }; then
      report LOOK "$name" "has commits that aren't in PR #$pr"; return
    fi
  fi

  local why
  why="PR #$pr $(printf '%s' "$state" | tr '[:upper:]' '[:lower:]')"
  if [ "$MODE" = dry ]; then report WOULD-REMOVE "$name" "$why"; return; fi

  if out=$(git -C "$main" worktree remove "$wt" 2>&1); then
    report REMOVED "$name" "$why"
  elif printf '%s' "$out" | grep -q submodule && submodules_pushed "$wt" \
       && [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] \
       && git -C "$main" worktree remove --force "$wt" >/dev/null 2>&1; then
    report REMOVED "$name" "$why (clean, had submodules)"
  else
    report LOOK "$name" "remove failed: $(printf '%s' "$out" | head -1)"
  fi
}

for ROOT in $ROOTS; do
  for main in "$ROOT"/*/; do
    main=${main%/}
    [ -d "$main/.git" ] || continue
    slug=$(git -C "$main" remote get-url origin 2>/dev/null \
      | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')
    first=1 wt="" head="" branch="" locked="" prunable=""
    while IFS= read -r line; do
      case "$line" in
        "worktree "*) wt=${line#worktree } ;;
        "HEAD "*) head=${line#HEAD } ;;
        "branch refs/heads/"*) branch=${line#branch refs/heads/} ;;
        locked*) locked=${line#locked}; locked=${locked:- } ;;
        prunable*) prunable=1 ;;
        "")
          if [ -n "$wt" ]; then
            if [ "$first" = 1 ]; then first=0
            elif [ -z "$prunable" ]; then check "$main" "$slug" "$wt" "$head" "$branch" "$locked" </dev/null
            fi
          fi
          wt="" head="" branch="" locked="" prunable="" ;;
      esac
    done < <(git -C "$main" worktree list --porcelain 2>/dev/null; echo)
    [ "$MODE" = apply ] && git -C "$main" worktree prune 2>/dev/null
  done
done

if [ "$MODE" = dry ]; then
  echo "--- would remove: $n_removed  needs a look: $n_look  keep: $n_keep  (run with --apply to remove)"
else
  echo "--- removed: $n_removed  needs a look: $n_look  keep: $n_keep"
fi
