#!/usr/bin/env bash
# =============================================================================
# scope-hook.sh — PreToolUse hook that enforces two locks in real time.
#
# 1. Rules guard — while /dp-build or /dp-deliver is building (scripts/rules-guard.sh lock),
#    edits to the checks that judge the change (skills, rules, gate scripts, CI workflows,
#    CLAUDE.md) are BLOCKED, unless the Story explicitly targets DevPilot tooling.
# 2. Layer lock — opt-in: write a layer (frontend | backend | db) to .devpilot/.scope-lock to
#    confine edits to that layer (e.g. while one agent works alone).
# This hook reads the Edit/Write target — or, for the rules guard, the Bash command — from the
# tool input on stdin. With neither lock present, everything is allowed.
#
# Wire it in .claude/settings.json:
#   "PreToolUse": [ { "matcher": "Edit|Write|NotebookEdit|Bash", "hooks": [ { "type": "command",
#     "command": "bash \"$CLAUDE_PROJECT_DIR\"/scripts/scope-hook.sh", "timeout": 10 } ] } ]
# Exit 0 = allow · exit 2 = block (reason on stderr).
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT" || exit 0
LOCK="$ROOT/.devpilot/.scope-lock"
RULES_LOCK="$ROOT/.devpilot/.rules-lock"
[ -f "$LOCK" ] || [ -f "$RULES_LOCK" ] || exit 0   # no active lock → allow

INPUT=$(cat)
# Extract the file path from the tool input (jq if available, else grep).
if command -v jq >/dev/null 2>&1; then
  FP=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // .tool_input.notebook_path // .tool_input.path // empty' 2>/dev/null)
  BASH_CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
else
  FP=$(printf '%s' "$INPUT" | grep -oE '"file_path"[[:space:]]*:[[:space:]]*"[^"]+"' | head -1 | sed 's/.*"file_path"[[:space:]]*:[[:space:]]*"//; s/"$//')
  BASH_CMD=$(printf '%s' "$INPUT" | tr '\n' ' ' | grep -oE '"command"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | head -1 \
    | awk '{ sub(/^"command"[[:space:]]*:[[:space:]]*"/, ""); sub(/"$/, ""); gsub(/\\n/, "\n"); gsub(/\\t/, " "); gsub(/\\"/, "\""); gsub(/\\\\/, "\\"); print }')
fi
if [ -n "$BASH_CMD" ]; then
  if [ -f "$RULES_LOCK" ] && [ -f "$ROOT/scripts/rules-guard.sh" ]; then
    bash "$ROOT/scripts/rules-guard.sh" guard-cmd "$BASH_CMD" || exit 2
  fi
  exit 0
fi
[ -z "$FP" ] && exit 0                        # nothing to check
case "$FP" in "$ROOT"/*) FP="${FP#"$ROOT"/}" ;; esac   # hooks receive absolute paths

# Rules guard first: skills and rules are .md files, so this runs before the docs exemption.
if [ -f "$RULES_LOCK" ] && [ -f "$ROOT/scripts/rules-guard.sh" ]; then
  bash "$ROOT/scripts/rules-guard.sh" guard "$FP" || exit 2
fi

[ -f "$LOCK" ] || exit 0
LAYER=$(head -1 "$LOCK" | tr -d '[:space:]')
[ -z "$LAYER" ] && exit 0

case "$FP" in docs/*|*.md) exit 0 ;; esac     # docs always allowed

violation=0
case "$LAYER" in
  frontend) grep -Eq '\.(cs|sql)$|/[Mm]igrations/' <<< "$FP" && violation=1 ;;
  backend)  grep -Eq '\.(html|scss|css)$|\.component\.ts$' <<< "$FP" && violation=1 ;;   # team-dotnet owns EF migrations
  db)       grep -Eqv '/[Mm]igrations/|\.sql$' <<< "$FP" && violation=1 ;;
  security) violation=0 ;;
esac

if [ "$violation" = 1 ]; then
  echo "scope-hook: '$FP' is outside the active '$LAYER' layer lock — blocked. Remove .devpilot/.scope-lock to override." >&2
  exit 2
fi
exit 0
