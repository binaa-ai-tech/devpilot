#!/usr/bin/env bash
# =============================================================================
# open-pr.sh — open (and, per merge_policy, squash-merge) a PR on GitHub or Azure Repos.
#
#   open-pr.sh <base-branch> <title> <body-file|text> [--no-merge] [--items "KEY1 KEY2"]
#              [--merge-commit] [--keep-branch]
#
# --items links the tracker items (Azure: work item links on the PR).
# --merge-commit merges with a merge commit instead of squash (git-flow release/hotfix
#   PRs into main and back into develop keep shared history); --keep-branch keeps the
#   source branch (a release branch feeds two PRs).
# Prints the PR URL (or a compare URL) on stdout.
# Exit: 0 created + merged · 3 open, not merged yet (pr-only, waiting on policies/checks,
#       or no gh → finish with the GitHub MCP tools) · 1 error
# A change that edits the checks that judge it (rules-guard.sh touched) is opened, never merged: a human
# reviews it. A release branch (--merge-commit) carries work already reviewed on its way into develop.
# What merges is the commit checked out here: when the PR's head is another one, it stays open.
# The host compares once, when the merge is asked for. With auto-merge armed (exit 3), a later push merges too.
# =============================================================================
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"

BASE="${1:-}"; TITLE="${2:-}"; BODY_SRC="${3:-}"
if [ -z "$BASE" ] || [ -z "$TITLE" ]; then
  echo "Usage: open-pr.sh <base> <title> <body-file|text> [--no-merge] [--items \"KEY1 KEY2\"]" >&2
  exit 1
fi
shift 3 || shift $#
MERGE=1; ITEMS=""; METHOD="squash"; KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --no-merge) MERGE=0; shift ;;
    --merge-commit) METHOD="merge"; shift ;;
    --keep-branch) KEEP=1; shift ;;
    --items)    ITEMS="${2:-}"; shift 2 ;;
    *)          shift ;;
  esac
done

# Asked before anything of this branch is loaded, and of the base branch's own guard as well.
BRANCH=$(git branch --show-current); EDITS=""
case "$METHOD:$BRANCH" in
  merge:release/*) : ;;
  *)
    if [ -f "$DIR/rules-guard.sh" ]; then EDITS=$(bash "$DIR/rules-guard.sh" touched "$BASE" 2>&1) && EDITS=""; fi
    REF="origin/$BASE"; git rev-parse -q --verify "$REF" >/dev/null || REF="$BASE"
    if ! git rev-parse -q --verify "$REF^{commit}" >/dev/null; then
      EDITS="${EDITS:-❓ cannot compare with $BASE, it is not in this clone: git fetch origin $BASE}"
    elif [ -z "$EDITS" ] && git cat-file -e "$REF:scripts/rules-guard.sh" 2>/dev/null; then
      EDITS=$(git show "$REF:scripts/rules-guard.sh" | bash -s -- touched "$BASE" 2>&1) && EDITS=""
    fi ;;
esac

# shellcheck source=devpilot-lib.sh
. "$DIR/devpilot-lib.sh"
[ "$(dp_cfg merge_policy)" = "pr-only" ] && MERGE=0
if [ "$MERGE" = 1 ] && [ -n "$EDITS" ]; then MERGE=0; printf '%s\nℹ️  opened for human review — not merged\n' "$EDITS" >&2; fi

git push -u origin "$BRANCH" >/dev/null 2>&1 || echo "⚠️  push of $BRANCH failed — PR may not open" >&2

# gh_disarm <pr> → switch a waiting auto-merge off; says so loudly when it is still on, or nobody can tell
gh_disarm() {
  gh pr merge "$1" --disable-auto >/dev/null 2>&1
  [ "$(gh pr view "$1" --json autoMergeRequest -q '.autoMergeRequest == null' 2>/dev/null)" = true ] \
    || echo "❌ auto-merge of PR $1 may still be on — switch it off on the PR page NOW, or it merges what nobody reviewed." >&2
}

case "$(bash "$DIR/git-host.sh")" in
  azure)
    PR_URL=$(bash "$DIR/azdo.sh" pr-create "$BASE" "$TITLE" "$BODY_SRC" --items "$ITEMS") || exit 1
    echo "$PR_URL"
    [ "$MERGE" = 1 ] || { bash "$DIR/azdo.sh" pr-disarm "${PR_URL##*/}"; exit 3; }   # an earlier run may have armed it
    AZ_OPTS=(--head "$(git rev-parse HEAD)"); [ "$METHOD" = "merge" ] && AZ_OPTS+=(--merge-commit); [ "$KEEP" = 1 ] && AZ_OPTS+=(--keep-branch)
    bash "$DIR/azdo.sh" pr-complete "${PR_URL##*/}" "${AZ_OPTS[@]}" >&2
    exit $?   # 0 merged · 3 not merged (armed, head moved, unprotected) · 1 conflicts/error
    ;;
  github)
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      if [ -f "$BODY_SRC" ]; then BODY=$(cat "$BODY_SRC"); else BODY="${BODY_SRC:-_(opened by DevPilot)_}"; fi
      PR_URL=$(gh pr create --base "$BASE" --head "$BRANCH" --title "$TITLE" --body "$BODY" 2>/dev/null | tail -1)
      [ -z "$PR_URL" ] && PR_URL=$(gh pr view --json url -q .url 2>/dev/null)
      [ -z "$PR_URL" ] && { echo "ERROR: could not create PR for $BRANCH → $BASE" >&2; exit 1; }
      echo "$PR_URL"
      [ "$MERGE" = 1 ] || { gh_disarm "${PR_URL##*/}"; exit 3; }   # an earlier run may have armed it
      GH_OPTS=("--$METHOD" --match-head-commit "$(git rev-parse HEAD)"); [ "$KEEP" = 0 ] && GH_OPTS+=(--delete-branch)
      gh pr merge "${PR_URL##*/}" "${GH_OPTS[@]}" >/dev/null 2>&1 && exit 0
      TIP=$(gh pr view "${PR_URL##*/}" --json headRefOid -q .headRefOid 2>/dev/null)
      if [ -n "$TIP" ] && [ "$TIP" != "$(git rev-parse HEAD)" ]; then
        gh_disarm "${PR_URL##*/}"
        echo "not merged: the PR is at $TIP, this checkout is at $(git rev-parse HEAD). Pull $BRANCH and review what is new." >&2
        exit 3
      fi
      # Required checks still running → arm auto-merge instead of failing.
      gh pr merge "${PR_URL##*/}" "${GH_OPTS[@]}" --auto >/dev/null 2>&1 \
        && echo "ℹ️  auto-merge armed — merges when required checks pass" >&2
      exit 3
    fi
    REPO_PATH=$(dp_remote_url | sed -E 's#.*github\.com[:/]##; s/\.git$//')
    echo "https://github.com/${REPO_PATH}/compare/${BASE}...${BRANCH}?expand=1"
    if [ "$MERGE" != 1 ]; then
      echo "ℹ️  gh not available — create the PR with the GitHub MCP tools (title: $TITLE) and do NOT merge it: a person does. If it exists with auto-merge on, switch that off." >&2
      exit 3
    fi
    echo "ℹ️  gh not available — create/merge the PR with the GitHub MCP tools (title: $TITLE, merge_method: $METHOD$([ "$KEEP" = 1 ] && echo ', keep the branch'))." >&2
    exit 3
    ;;
  *)
    echo "ℹ️  unknown git host — open a PR $BRANCH → $BASE by hand (set git_host in project.config.md)." >&2
    exit 3
    ;;
esac
