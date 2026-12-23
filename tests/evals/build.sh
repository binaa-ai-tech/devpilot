#!/usr/bin/env bash
# =============================================================================
# build.sh <case> <empty-dir> — turn an evaluation case into what the reviewer really gets.
#
# Code cases (base/ + change/): a small git repo with this checkout's rules on the base branch and the
# change on a feature branch, plus the packet scripts/review.sh makes from it. Prints PACKET=<folder>.
# Spec cases (spec.md only): copies the spec. Prints SPEC=<file>.
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; KIT="$(cd "$HERE/../.." && pwd)"
CASE="$HERE/cases/${1:?usage: build.sh <case> <empty-dir>}"; OUT="${2:?usage: build.sh <case> <empty-dir>}"
[ -f "$CASE/spec.md" ] || { echo "❌ no case $1 in $HERE/cases" >&2; exit 2; }
mkdir -p "$OUT"; [ -z "$(ls -A "$OUT")" ] || { echo "❌ $OUT is not empty" >&2; exit 2; }
OUT="$(cd "$OUT" && pwd)"
if [ ! -d "$CASE/change" ]; then cp "$CASE/spec.md" "$OUT/spec.md"; echo "SPEC=$OUT/spec.md"; exit 0; fi

mkdir -p "$OUT/scripts" "$OUT/.claude" "$OUT/.devpilot"
cp "$KIT/scripts/review.sh" "$KIT/scripts/rules-guard.sh" "$OUT/scripts/"
cp -R "$KIT/.claude/skills" "$OUT/.claude/"; cp -R "$KIT/.devpilot/rules" "$OUT/.devpilot/"
cp "$KIT/.devpilot/templates/REVIEW.md" "$OUT/REVIEW.md"
printf 'base_branch: develop\n' > "$OUT/project.config.md"; printf '.devpilot/logs/\n' > "$OUT/.gitignore"
cp -R "$CASE/base/." "$OUT/"
cd "$OUT"
g() { git -c user.name=eval -c user.email=eval@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
mkdir -p docs/requirements; cp "$CASE/spec.md" docs/requirements/feature.md   # a neutral name: the case's name gives the answer away
g init -q .; g checkout -q -b develop; g add -A; g commit -q -m "chore: base"
g checkout -q -b feature/eval; cp -R "$CASE/change/." .; g add -A; g commit -q -m "feat: the change under review"
bash scripts/review.sh packet eval --spec docs/requirements/feature.md | sed "s#^PACKET=#PACKET=$OUT/#"
