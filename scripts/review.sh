#!/usr/bin/env bash
# =============================================================================
# review.sh — the two mechanical ends of a code review.
#
#   review.sh packet <slug> [--base B] [--spec FILE …]   everything a zero-context reviewer needs
#   review.sh gate <review-report.md>                    is this review an approval of THIS code?
#
# packet  The reviewers (review-* agents) are Goldfish: no chat history, no CLAUDE.md, no author
#         explanation. They get a folder with the diff, the spec and the rules — the rules copied
#         from the base branch, so a change is never judged by rules it edited. Also decides the size
#         of the review: TIER=single (small and not sensitive) or TIER=full.
#         → .devpilot/logs/review/<slug>/ (gitignored)
# gate    Exit 0 only when the report is APPROVED, every 🔴 row is closed, and no source file changed
#         after the reviewed commit. Exit 1 says what to do.
#
# Env: REVIEW_MAX_FILES (5) · REVIEW_MAX_LINES (150) — the limits of a single-reviewer change.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT" || exit 2

# Paths and code where one missed bug is expensive → always the full review.
SENSITIVE_PATH='auth|login|logout|token|passw|secret|credential|permission|polic(y|ies)|role|identity|payment|billing|invoice|refund|money|price|fee|tax|upload|crypt|session|cors|middleware|webhook|migrations?/|\.sql$|\.github/workflows/|azure-pipelines|dockerfile|\.tf$|appsettings'
SENSITIVE_CODE='\[(AllowAnonymous|Authorize)|innerHTML|bypassSecurityTrust|(FromSql|ExecuteSql|SqlQuery)[A-Za-z]*\(|Process\.Start|subprocess|os\.system|eval\(|exec\(|pickle|yaml\.load|BinaryFormatter|TypeNameHandling|new HttpClient|requests\.(get|post|put|delete)|httpx\.|JwtBearer|localStorage|dangerouslySetInnerHTML'
# Never worth a reviewer's attention: listed in the packet, left out of the diff.
NOISE='(^|/)(package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml|yarn\.lock|packages\.lock\.json|uv\.lock|poetry\.lock)$|\.(min\.js|min\.css|map|png|jpe?g|gif|webp|ico|pdf|woff2?)$|\.g\.cs$|\.designer\.cs$|ModelSnapshot\.cs$|(^|/)generated/|^docs/tasks/.*-evidence/'

base_branch() {
  local b; b=$(grep '^base_branch:' project.config.md 2>/dev/null | head -1 | sed 's/base_branch:[[:space:]]*//' | tr -d '"' | awk '{print $1}')
  printf '%s' "${b:-develop}"
}
base_ref() {
  local b="${1:-$(base_branch)}"
  if git rev-parse --verify --quiet "origin/$b" >/dev/null 2>&1; then printf 'origin/%s' "$b"
  elif git rev-parse --verify --quiet "$b" >/dev/null 2>&1; then printf '%s' "$b"; fi
}

# dirty_sources → uncommitted source changes (task documents don't count)
dirty_sources() { git status --porcelain --untracked-files=all 2>/dev/null | cut -c4- | grep -vE '^"?docs/' || true; }

cmd_packet() {
  local slug="" base="" specs=() ref dir files f add del lines=0 n=0 tier=single why="" rules="" r skipped="" stack=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) base="${2:-}"; shift 2 || exit 2 ;;
      --spec) [ -n "${2:-}" ] || { echo "❌ --spec needs a file" >&2; exit 2; }; specs+=("$2"); shift 2 ;;
      -*)     echo "❌ unknown option $1" >&2; exit 2 ;;
      *)      slug="$1"; shift ;;
    esac
  done
  case "$slug" in ''|*[!A-Za-z0-9._-]*|.*) echo "Usage: review.sh packet <slug> [--base B] [--spec FILE …]   (slug: letters, digits, . _ -)" >&2; exit 2 ;; esac
  ref=$(base_ref "$base")
  [ -n "$ref" ] || { echo "❌ base branch '${base:-$(base_branch)}' not found — git fetch origin" >&2; exit 2; }
  if [ -n "$(dirty_sources)" ]; then
    echo "❌ uncommitted source changes — commit first, a review is of one exact commit:" >&2
    dirty_sources | head -10 | sed 's/^/  - /' >&2; exit 2
  fi
  for f in ${specs[@]+"${specs[@]}"}; do [ -f "$f" ] || { echo "❌ spec not found: $f" >&2; exit 2; }; done

  files=$(git diff --name-only "$ref"...HEAD)
  [ -n "$files" ] || { echo "❌ nothing to review: no change against $ref" >&2; exit 2; }
  dir=".devpilot/logs/review/$slug"
  rm -rf "$dir"; mkdir -p "$dir/rules" "$dir/spec"

  : > "$dir/diff.patch"; : > "$dir/files.txt"
  while IFS= read -r f; do
    if grep -qE "$NOISE" <<< "$f"; then skipped="${skipped}  - $f
"; continue; fi
    read -r add del _ <<< "$(git diff --numstat "$ref"...HEAD -- ":(top,literal)$f")"
    printf '%s\t+%s -%s\n' "$f" "${add:--}" "${del:--}" >> "$dir/files.txt"
    git diff "$ref"...HEAD -- ":(top,literal)$f" >> "$dir/diff.patch"
    case "$f" in docs/*|*.md|VERSION) continue ;; esac
    n=$((n + 1))
    case "$add$del" in *[!0-9]*|'') : ;; *) lines=$((lines + add + del)) ;; esac
    grep -qiE "$SENSITIVE_PATH" <<< "$f" && why="${why:-sensitive path: $f}"
    case "$f" in
      *.ts|*.html|*.scss|*.css) stack="$stack angular" ;;
      *.cs|*.csproj) stack="$stack dotnet" ;;
      *.py) stack="$stack python" ;;
      *.sql) stack="$stack sqlserver" ;;
    esac
    case "$f" in *[Mm]igrations/*) stack="$stack sqlserver" ;; esac
  done <<EOF
$files
EOF
  [ "$n" -gt "${REVIEW_MAX_FILES:-5}" ] && why="${why:-$n source files}"
  [ "$lines" -gt "${REVIEW_MAX_LINES:-150}" ] && why="${why:-$lines changed lines}"
  if [ -z "$why" ]; then
    r=$(grep -E '^[+-]' "$dir/diff.patch" | grep -oE "$SENSITIVE_CODE" | sed -n 1p)
    [ -n "$r" ] && why="sensitive code: $r"
  fi
  if [ -f scripts/rules-guard.sh ] && ! bash scripts/rules-guard.sh touched "${base:-}" > "$dir/rules-touched.txt" 2>/dev/null; then
    why="${why:-the diff edits the checks that judge it}"
  else rm -f "$dir/rules-touched.txt"; fi
  [ -n "$why" ] && tier=full

  # Rules: the base branch's copy, never the working tree's.
  rules="REVIEW.md CLAUDE.md .claude/skills/review-checklist/SKILL.md .claude/skills/security-scan/SKILL.md .claude/skills/architecture-guard/SKILL.md .claude/skills/performance/SKILL.md"
  for r in angular dotnet python sqlserver; do case " $stack " in *" $r "*) rules="$rules .devpilot/rules/$r.md" ;; esac; done
  case " $stack " in *" sqlserver "*) rules="$rules .claude/skills/efcore-sqlserver/SKILL.md" ;; esac
  case " $stack " in *" angular "*|*" dotnet "*) rules="$rules .claude/skills/api-contract/SKILL.md" ;; esac
  for r in $rules; do
    git cat-file -e "$ref:$r" 2>/dev/null || continue
    f=$(sed 's#^\.claude/skills/##; s#/SKILL\.md$#.md#; s#^\.devpilot/##; s#/#-#g' <<< "$r")
    git show "$ref:$r" > "$dir/rules/$f"
  done
  [ -f scripts/reliability.sh ] && bash scripts/reliability.sh match "${base:-}" > "$dir/reliability.txt" 2>/dev/null
  for f in ${specs[@]+"${specs[@]}"}; do cp "$f" "$dir/spec/$(tr '/' '-' <<< "$f")"; done

  {
    echo "# Review packet: $slug"
    echo
    echo "Reviewed commit: $(git rev-parse HEAD)"
    echo "Base: $ref ($(git merge-base "$ref" HEAD))"
    echo "Review: $tier — ${why:-small, not sensitive}"
    echo
    echo "- \`diff.patch\` — the change. \`files.txt\` — its files. The repository is checked out at the reviewed commit."
    if [ -n "$(ls "$dir/spec")" ]; then echo "- \`spec/\` — what the change must do:"; ls "$dir/spec" | sed 's/^/  - /'
    else echo "- No spec was supplied: judge intent from the code and its tests, and say so in your report."; fi
    echo "- \`rules/\` — the project's rules, from the base branch:"; ls "$dir/rules" | sed 's/^/  - /'
    [ -s "$dir/reliability.txt" ] && echo "- \`reliability.txt\` — reliability questions this diff triggers."
    [ -f "$dir/rules-touched.txt" ] && echo "- \`rules-touched.txt\` — **the diff edits its own checks**: look for a check made weaker."
    [ -n "$skipped" ] && { echo "- Not in the diff (lockfiles, generated or binary files):"; printf '%s' "$skipped"; }
  } > "$dir/PACKET.md"

  echo "PACKET=$dir"
  echo "TIER=$tier"
  echo "WHY=\"${why:-small, not sensitive}\""
  echo "COMMIT=$(git rev-parse HEAD)"
  echo "FILES=$n"
  echo "LINES=$lines"
}

# only_version_lines <sha> <file> → 0 when every changed line of a version file is a version line
only_version_lines() {
  local changed; changed=$(git diff -U0 "$1" HEAD -- ":(top,literal)$2" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)')
  [ "$2" = VERSION ] && return 0
  ! grep -qvE '^[+-][[:space:]]*("version"[[:space:]]*:[[:space:]]*"[^"]*",?|<Version>[^<]*</Version>)[[:space:]]*$' <<< "$changed"
}

cmd_gate() {
  local report="${1:-}" rating sha open changed f vfiles
  [ -n "$report" ] || { echo "Usage: review.sh gate <review-report.md>" >&2; exit 2; }
  [ -f "$report" ] || { echo "❌ review gate: no report at $report — run the review (.devpilot/prompts/team/lead-review.md)"; exit 1; }
  rating=$(grep -E '^\*\*Rating:\*\*' "$report" | tail -1)
  case "$rating" in
    *APPROVED*"CHANGES REQUESTED"*) echo "❌ review gate: $report still has the template's rating — write one verdict"; exit 1 ;;
    *"CHANGES REQUESTED"*) echo "❌ review gate: CHANGES REQUESTED — fix the 🔴 findings, then re-review"; exit 1 ;;
    *APPROVED*) : ;;
    *) echo "❌ review gate: no '**Rating:**' line in $report"; exit 1 ;;
  esac
  open=$(grep -E '^\|[[:space:]]*🔴' "$report" | grep -viE '\|[[:space:]]*fixed( in)? [^|]*\|[[:space:]]*$' || true)
  [ -z "$open" ] || { echo "❌ review gate: APPROVED with an open 🔴 finding (Status must be 'fixed in <sha>'):"; printf '%s\n' "$open" | cut -c1-160; exit 1; }
  sha=$(sed -n 's/^\*\*Reviewed commit:\*\*[[:space:]]*`\{0,1\}\([0-9a-f]\{7,40\}\).*/\1/p' "$report" | tail -1)
  [ -n "$sha" ] && git cat-file -e "$sha^{commit}" 2>/dev/null || { echo "❌ review gate: '**Reviewed commit:**' is missing or not a commit of this repo"; exit 1; }
  git merge-base --is-ancestor "$sha" HEAD || { echo "❌ review gate: the reviewed commit $sha is not in this branch (rebased?) — re-review"; exit 1; }
  [ -z "$(dirty_sources)" ] || { echo "❌ review gate: uncommitted source changes were never reviewed:"; dirty_sources | head -10 | sed 's/^/  - /'; exit 1; }
  vfiles=$(bash scripts/version.sh files 2>/dev/null)
  changed=""
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    case "$f" in docs/*|CHANGELOG.md) continue ;; esac
    grep -qxF -- "$f" <<< "$vfiles" && only_version_lines "$sha" "$f" && continue
    changed="${changed}  - $f
"
  done <<EOF
$(git diff --name-only "$sha" HEAD)
EOF
  [ -z "$changed" ] || { echo "❌ review gate: changed after the reviewed commit $(cut -c1-9 <<< "$sha") — re-review these files:"; printf '%s' "$changed"; exit 1; }
  echo "✅ review gate: APPROVED at $(cut -c1-9 <<< "$sha"), nothing changed since"
}

CMD="${1:-}"; [ $# -gt 0 ] && shift
case "$CMD" in
  packet) cmd_packet "$@" ;;
  gate)   cmd_gate "${1:-}" ;;
  *)      sed -n '5,6p' "$0" | sed 's/^# \{0,3\}//'; exit 2 ;;
esac
