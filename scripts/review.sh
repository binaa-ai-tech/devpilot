#!/usr/bin/env bash
# =============================================================================
# review.sh — the two mechanical ends of a code review.
#
#   review.sh packet <slug> [--base B] [--spec FILE …]   everything a zero-context reviewer needs
#   review.sh seal <review-report.md>                    record the report the reviewers' findings went into
#   review.sh gate <review-report.md>                    is this review an approval of THIS code?
#
# packet  The reviewers (review-* agents) are Goldfish: no chat history, no CLAUDE.md, no author
#         explanation. They get a folder with the diff, the spec and the rules — the rules copied
#         from the base branch, so a change is never judged by rules it edited. Also decides the size
#         of the review: TIER=single (small and not sensitive) or TIER=full.
#         → .devpilot/logs/review/<slug>/ (gitignored)
# seal    A report is a file in the branch, so whoever wrote the code could write or edit the approval too.
#         The packet and the finished report are therefore recorded in the git directory, which no branch
#         or pull request can reach. Seal again after every change to the report.
# gate    Exit 0 only when the report is sealed and APPROVED, every 🔴 row is closed, and no source file changed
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
NOISE='(^|/)(package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml|yarn\.lock|packages\.lock\.json|uv\.lock|poetry\.lock)$|\.(map|png|jpe?g|gif|webp|ico|pdf|woff2?)$|^docs/tasks/.*-evidence/.*\.(json|txt|log|webm)$'

base_branch() {
  local b; b=$(grep '^base_branch:' project.config.md 2>/dev/null | head -1 | sed 's/base_branch:[[:space:]]*//' | tr -d '"' | awk '{print $1}')
  printf '%s' "${b:-develop}"
}
base_ref() {
  local b="${1:-$(base_branch)}"
  if git rev-parse --verify --quiet "origin/$b" >/dev/null 2>&1; then printf 'origin/%s' "$b"
  elif git rev-parse --verify --quiet "$b" >/dev/null 2>&1; then printf '%s' "$b"; fi
}

# trusted_base → the base branch as the repository's DEFAULT branch declares it. The working tree's
# project.config.md belongs to the change under review: it must not pick what it is compared with.
trusted_base() {
  local r b
  for r in origin/HEAD origin/main origin/master; do
    b=$(git show "$r:project.config.md" 2>/dev/null | grep '^base_branch:' | head -1 | sed 's/base_branch:[[:space:]]*//' | tr -d '"' | awk '{print $1}')
    [ -n "$b" ] && { printf '%s' "$b"; return; }
  done
}

# base_or_die [base] → no base named and the config disagrees with the default branch → stop
base_or_die() {
  local t; [ -z "${1:-}" ] || return 0
  t=$(trusted_base); [ -z "$t" ] || [ "$t" = "$(base_branch)" ] && return 0
  echo "❌ project.config.md here says base_branch '$(base_branch)', the default branch says '$t' — name the base yourself" >&2
  exit 2
}

# Every name as it is (not octal-quoted), a move as delete + add, no diff driver from the repo or the machine.
gd() { git -c core.quotePath=false diff --no-renames --no-ext-diff --no-textconv "$@"; }

# is_document <path> → 0 for what DevPilot writes next to the code: reports, plans, evidence
is_document() {
  case "$1" in docs/*.md|CHANGELOG.md) return 0 ;; docs/tasks/*) : ;; *) return 1 ;; esac
  case "$1" in *.json|*.txt|*.log|*.png|*.jpg|*.jpeg|*.webp|*.webm) return 0 ;; esac   # by type: a .cs in there compiles
  return 1
}

# dirty_sources → uncommitted source changes (task documents don't count)
dirty_sources() {
  local f
  git -c core.quotePath=false status --porcelain --no-renames --untracked-files=all 2>/dev/null | cut -c4- \
    | while IFS= read -r f; do is_document "$f" || printf '%s\n' "$f"; done
}

# is_noise <path> → 0 when the diff is not worth reading. Generated code needs the generator's own header.
is_noise() {
  grep -qE "$NOISE" <<< "$1" && return 0
  grep -qE '(^|/)generated/|\.(g|[Dd]esigner)\.cs$|ModelSnapshot\.cs$' <<< "$1" \
    && git show "HEAD:$1" 2>/dev/null | awk 'NR <= 10 && tolower($0) ~ /generated|do not edit/ { f = 1 } END { exit !f }'   # reads to the end: head would break the pipe on a big file
}

# npm_sources <commit> <lockfile> → every place npm may install from, one per line. Parsed as JSON: how a value is
# spelled, escaped or spread over lines cannot hide it. Every value with a / or : counts, except where nothing is
# installed from it (license, funding, bin …). "link:" marks a folder of the repository itself.
npm_sources() {
  git show "$1:$2" 2>/dev/null | jq -r '. as $lock | [ paths(strings) as $p | ($lock | getpath($p)) as $v
    | ($p | map(strings)) as $k | ($k[-1] // "") as $key | ($k[-2] // "") as $in
    | if $key == "resolved" then (if ($lock | getpath($p[:-1]) | .link) == true then "link:" + $v else $v end)
      elif ($v | test("[/:]") | not) or ($v | test("^(npm|workspace):")) then empty
      elif ($in | test("^((dev|peer|optional)?[dD]ependencies|requires)$"))
        then (if ($v | startswith("file:")) then empty else $v end)   # what it names has an entry of its own, checked there
      elif ($key | test("^(version|from|tarball)$")) then $v
      elif ($key | test("^(name|integrity|license|homepage|url|funding|deprecated|bundled?Dependencies|workspaces)$"))
        or ($in | test("^(bin|engines|funding|licenses?|workspaces)$")) then empty
      else $v end
    ] | map(gsub("[\n\r]"; "_")) | unique | .[]' 2>/dev/null
}

# foreign_links <lockfile> <base ref> → what the change installs from anywhere but the usual registries
foreign_links() {
  local usual='https://(registry\.npmjs\.org|registry\.yarnpkg\.com|files\.pythonhosted\.org|pypi\.org|api\.nuget\.org)' dir=. now was v
  local LC_ALL=C; export LC_ALL   # bytes, not characters: one invalid byte must not make grep stop reading (-a)
  git cat-file -e "HEAD:$1" 2>/dev/null || return 0
  case "$1" in
    *package-lock.json|*npm-shrinkwrap.json)
      now=$(npm_sources HEAD "$1") || { echo "(could not be read: broken JSON, or jq is missing) "; return 0; }
      was=$(npm_sources "$(git merge-base "$2" HEAD)" "$1")
      case "$1" in */*) dir="${1%/*}" ;; esac
      while IFS= read -r v; do
        [ -n "$v" ] && ! grep -qxF -- "$v" <<< "$was" && ! grep -qE "^$usual/" <<< "$v" || continue
        case "$v" in link:*|file:*) v="${v#link:}"; [ -n "$(git -C "$dir" ls-files -- ":(literal)${v#file:}" 2>/dev/null)" ] && continue ;; esac
        printf '%s ' "$v"
      done <<< "$now" ;;
    *)
      # No lockfile needs an escape other than \" — one that has it is spelling something out of sight.
      gd --text "$2"...HEAD -- ":(top,literal)$1" | grep -a '^+' \
        | grep -aoE '[A-Za-z][A-Za-z+]*:(\\\\|/)+[^/" ]+|([Hh][Tt][Tt][Pp][Ss]?|git\+[a-z]+|ssh):[^/" ][^" ]*|(github|gitlab|bitbucket|gist):[A-Za-z0-9][^" ]*|git@[^:/" ]+:|\\([^"]|$)|^\+ +"?resolved"?:? +"[^"]*"' \
        | sort -u | grep -avE "^$usual\$|^\+ +\"?resolved\"?:? +\"$usual/" | tr '\n' ' ' ;;
  esac
}

cmd_packet() {
  local slug="" base="" text hosts="" touched=no specs=() ref dir files f add del lines=0 n=0 tier=single why="" rules="" r skipped="" stack=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) base="${2:-}"; shift 2 || exit 2 ;;
      --spec) [ -n "${2:-}" ] || { echo "❌ --spec needs a file" >&2; exit 2; }; specs+=("$2"); shift 2 ;;
      -*)     echo "❌ unknown option $1" >&2; exit 2 ;;
      *)      slug="$1"; shift ;;
    esac
  done
  case "$slug" in ''|*[!A-Za-z0-9._-]*|.*) echo "Usage: review.sh packet <slug> [--base B] [--spec FILE …]   (slug: letters, digits, . _ -)" >&2; exit 2 ;; esac
  base_or_die "$base"
  ref=$(base_ref "$base")
  [ -n "$ref" ] || { echo "❌ base branch '${base:-$(base_branch)}' not found — git fetch origin" >&2; exit 2; }
  if [ -n "$(dirty_sources)" ]; then
    echo "❌ uncommitted source changes — commit first, a review is of one exact commit:" >&2
    dirty_sources | head -10 | sed 's/^/  - /' >&2; exit 2
  fi
  for f in ${specs[@]+"${specs[@]}"}; do [ -f "$f" ] || { echo "❌ spec not found: $f" >&2; exit 2; }; done

  git merge-base "$ref" HEAD >/dev/null 2>&1 || { echo "❌ no common history with $ref — git fetch --unshallow origin" >&2; exit 2; }
  files=$(gd --name-only "$ref"...HEAD)
  [ -n "$files" ] || { echo "❌ nothing to review: no change against $ref" >&2; exit 2; }
  dir=".devpilot/logs/review/$slug"
  rm -rf "$dir"; mkdir -p "$dir/rules" "$dir/spec"

  : > "$dir/diff.patch"; : > "$dir/files.txt"
  while IFS= read -r f; do
    case "$f" in '"'*) echo "❌ file name with a quote, backslash or control character: $f — rename it, a reviewer could miss it" >&2; exit 2 ;; esac
    if is_noise "$f"; then skipped="${skipped}  - $f
"
      # A lockfile decides where code is downloaded from: show the hosts it adds.
      case "$f" in *lock*|*shrinkwrap*) r=$(foreign_links "$f" "$ref") ;; *) r="" ;; esac
      [ -n "$r" ] && case "$f" in *lock*|*shrinkwrap*) hosts="${hosts}  - $f: $r
"; why="${why:-$f adds links to: $r}" ;; esac
      # "generated" is a word the author can write: a risky call in such a file still gets the full review.
      case "$f" in *.cs|*generated/*)
        r=$(gd --text "$ref"...HEAD -- ":(top,literal)$f" | LC_ALL=C grep -a '^+' | LC_ALL=C grep -aoE "$SENSITIVE_CODE" | sed -n 1p)
        [ -n "$r" ] && { skipped="${skipped%?}  ← read this file: it calls $r
"; why="${why:-sensitive code in a generated file: $f}"; } ;;
      esac
      continue
    fi
    # --text: a .gitattributes line must not turn source into "Binary files differ".
    text=--text; r=$f; git cat-file -e "HEAD:$f" 2>/dev/null && r="HEAD:$f" || r="$ref:$f"
    [ "$(git cat-file blob "$r" 2>/dev/null | head -c 8000 | wc -c)" = "$(git cat-file blob "$r" 2>/dev/null | head -c 8000 | tr -d '\0' | wc -c)" ] || text=""
    read -r add del _ <<< "$(gd ${text:+"$text"} --numstat "$ref"...HEAD -- ":(top,literal)$f")"
    printf '%s\t+%s -%s%s\n' "$f" "${add:--}" "${del:--}" "$(git cat-file -e "HEAD:$f" 2>/dev/null || echo ' (deleted)')" >> "$dir/files.txt"
    r=$(gd ${text:+"$text"} "$ref"...HEAD -- ":(top,literal)$f")
    [ -n "$r" ] || { echo "❌ no diff for changed file $f — the packet would hide it" >&2; exit 2; }
    printf '%s\n' "$r" >> "$dir/diff.patch"
    case "$f" in *.min.js|*.min.css) why="${why:-minified code: $f}" ;; esac
    case "$f" in *.md|VERSION) continue ;; esac
    is_document "$f" && continue
    n=$((n + 1))
    case "$add$del" in *[!0-9]*|'') why="${why:-binary file: $f}" ;; *) lines=$((lines + add + del)) ;; esac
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
    r=$(LC_ALL=C grep -aE '^[+-]' "$dir/diff.patch" | LC_ALL=C grep -aoE "$SENSITIVE_CODE" | sed -n 1p)
    [ -n "$r" ] && why="sensitive code: $r"
  fi
  # The guard's own copy on the base branch counts too: this change may have edited it.
  git show "$ref:scripts/rules-guard.sh" > "$dir/base-guard.sh" 2>/dev/null || rm -f "$dir/base-guard.sh"
  for f in scripts/rules-guard.sh "$dir/base-guard.sh"; do
    [ -f "$f" ] || continue
    r=$(bash "$f" touched "${base:-$(base_branch)}" 2>&1) || { printf '%s\n' "$r" > "$dir/rules-touched.txt"; touched=yes; }
  done
  [ -f "$dir/base-guard.sh" ] && [ ! -f scripts/rules-guard.sh ] && { echo "scripts/rules-guard.sh was deleted" > "$dir/rules-touched.txt"; touched=yes; }
  rm -f "$dir/base-guard.sh"
  [ "$touched" = yes ] && why="${why:-the diff edits the checks that judge it}"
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
    [ -n "$hosts" ] && { echo "- **A lockfile adds links outside the usual registries** — check where the packages come from:"; printf '%s' "$hosts"; }
    [ -n "$skipped" ] && { echo "- Not in the diff (lockfiles, generated or binary files):"; printf '%s' "$skipped"; }
  } > "$dir/PACKET.md"
  mkdir -p "$RECORDS" && : > "$RECORDS/$(git rev-parse HEAD).packet"   # last: a packet that failed is no packet

  echo "PACKET=$dir"
  echo "TIER=$tier"
  echo "TOUCHED=$touched"
  echo "WHY=\"${why:-small, not sensitive}\""
  echo "COMMIT=$(git rev-parse HEAD)"
  echo "FILES=$n"
  echo "LINES=$lines"
}

# sealed <sha> <report> → 0 when this very report was sealed here for that commit
sealed() { [ -f "$RECORDS/$1.packet" ] && [ "$(cat "$RECORDS/$1.report" 2>/dev/null)" = "$(git hash-object --no-filters "$2")" ]; }

# reviewed_commit <report> → the full id of its Reviewed commit, empty when it is not one of this repository
reviewed_commit() {
  local sha
  sha=$(sed -n 's/^\*\*Reviewed commit:\*\*[[:space:]]*`\{0,1\}\([0-9a-f]\{7,40\}\).*/\1/p' "$1" | tail -1)
  [ -n "$sha" ] && git rev-parse -q --verify "$sha^{commit}" 2>/dev/null
}

cmd_seal() {
  local report="${1:-}" sha
  [ -f "$report" ] || { echo "Usage: review.sh seal <review-report.md>" >&2; exit 2; }
  sha=$(reviewed_commit "$report")
  [ -n "$sha" ] && [ -f "$RECORDS/$sha.packet" ] || { echo "❌ review seal: no packet was built here for the report's Reviewed commit — run the review first" >&2; exit 1; }
  git hash-object --no-filters "$report" > "$RECORDS/$sha.report"
  echo "✅ review report sealed for $(cut -c1-9 <<< "$sha")"
}

# only_version_lines <sha> <file> → 0 when every changed line of a version file sets the project's version
only_version_lines() {
  local changed now
  [ "$2" = VERSION ] && return 0
  now=$(bash scripts/version.sh current 2>/dev/null)
  changed=$(gd --text -U0 "$1" HEAD -- ":(top,literal)$2" | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)')
  grep -qvE '^[+-][[:space:]]*("version"[[:space:]]*:[[:space:]]*"[^"]*",?|<Version>[^<]*</Version>)[[:space:]]*$' <<< "$changed" && return 1
  # a <Version> or "version" line can also belong to a dependency: the new value must be ours
  ! grep '^+' <<< "$changed" | grep -vF -e "\"$now\"" -e ">$now<" | grep . >/dev/null
}

# open_findings <report> → table rows of severity 🔴 whose Status is not "fixed in <commit of this branch>"
open_findings() {
  local row st sha
  grep -E '^[[:space:]]*\|[^|]*🔴' "$1" | while IFS= read -r row; do
    st=$(sed -E 's/[[:space:]]*\|?[[:space:]]*$//; s/.*\|[[:space:]]*//' <<< "$row" | tr -d '`*')
    sha=$(sed -nE 's/^[Ff]ixed in ([0-9a-f]{7,40})$/\1/p' <<< "$st")
    [ -n "$sha" ] && git merge-base --is-ancestor "$sha" HEAD 2>/dev/null && continue
    printf '%s\n' "$row"
  done
}

cmd_gate() {
  local report="${1:-}" rating sha open changed f vfiles
  [ -n "$report" ] || { echo "Usage: review.sh gate <review-report.md>" >&2; exit 2; }
  [ -f "$report" ] || { echo "❌ review gate: no report at $report — run the review (.devpilot/prompts/team/lead-review.md)"; exit 1; }
  rating=$(grep -E '^\*\*Rating:\*\*' "$report" | tail -1 | sed 's/^\*\*Rating:\*\*//' | tr -d '*`✅' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  case "$rating" in
    APPROVED) : ;;
    "CHANGES REQUESTED") echo "❌ review gate: CHANGES REQUESTED — fix the 🔴 findings, then re-review"; exit 1 ;;
    '') echo "❌ review gate: no '**Rating:**' line in $report"; exit 1 ;;
    *) echo "❌ review gate: rating '$rating' is not a verdict — write exactly APPROVED or CHANGES REQUESTED"; exit 1 ;;
  esac
  open=$(open_findings "$report")
  [ -z "$open" ] || { echo "❌ review gate: APPROVED with an open 🔴 finding (Status must be 'fixed in <sha>', a commit of this branch):"; printf '%s\n' "$open" | cut -c1-160; exit 1; }
  sha=$(reviewed_commit "$report")
  [ -n "$sha" ] || { echo "❌ review gate: '**Reviewed commit:**' is missing or not a commit of this repo"; exit 1; }
  git merge-base --is-ancestor "$sha" HEAD || { echo "❌ review gate: the reviewed commit $sha is not in this branch (rebased?) — re-review"; exit 1; }
  sealed "$sha" "$report" || { echo "❌ review gate: this is not the report a review here produced for $(cut -c1-9 <<< "$sha") — it came with the branch, or was edited since. Run the review (.devpilot/prompts/team/lead-review.md), then review.sh seal"; exit 1; }
  [ -z "$(dirty_sources)" ] || { echo "❌ review gate: uncommitted source changes were never reviewed:"; dirty_sources | head -10 | sed 's/^/  - /'; exit 1; }
  vfiles=$(bash scripts/version.sh files 2>/dev/null)
  changed=""
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    is_document "$f" && continue
    grep -qxF -- "$f" <<< "$vfiles" && only_version_lines "$sha" "$f" && continue
    changed="${changed}  - $f
"
  done <<EOF
$(gd --name-only "$sha" HEAD)
EOF
  [ -z "$changed" ] || { echo "❌ review gate: changed after the reviewed commit $(cut -c1-9 <<< "$sha") — re-review these files:"; printf '%s' "$changed"; exit 1; }
  echo "✅ review gate: APPROVED at $(cut -c1-9 <<< "$sha"), nothing changed since"
}

CMD="${1:-}"; [ $# -gt 0 ] && shift
RECORDS="$(git rev-parse --git-path devpilot/reviews 2>/dev/null)"
case "$CMD" in
  packet) cmd_packet "$@" ;;
  seal)   cmd_seal "${1:-}" ;;
  gate)   cmd_gate "${1:-}" ;;
  *)      sed -n '5,7p' "$0" | sed 's/^# \{0,3\}//'; exit 2 ;;
esac
