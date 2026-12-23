#!/usr/bin/env bash
# =============================================================================
# test-guard.sh — the testing gate: no changed source file ships without a test.
#
# Compares the current branch against base_branch, maps every changed source
# file to its expected test file(s), and reports the gaps. The skill that
# governs when/why this runs is .claude/skills/test-guard/SKILL.md.
#
#   bash scripts/test-guard.sh [base-branch]     # report; exit 0
#   STRICT=1 bash scripts/test-guard.sh          # exit 1 when any gap exists
#
# A file counts as covered when a test file of the same language, with at least one test in it, is
# named after it (exact name, not a substring) or imports / uses it:
#   foo.ts        → foo.spec.ts | foo.test.ts(x)
#   Foo.cs        → FooTests.cs | FooTest.cs | Foo.Tests.cs
#   foo.py        → test_foo.py | foo_test.py
#   foo.go        → foo_test.go
#   Foo.java      → FooTest.java | FooTests.java | FooIT.java
# Exemptions (never require a test): test files themselves, migrations,
# generated code, type-only/interface files, config, docs, styles, templates.
#
# Durable exemption list: scripts/test-guard.exempt (override with TEST_GUARD_EXEMPT=<file>).
# One repo-relative path or glob per line, followed by a mandatory "# reason":
#   api/src/Foo/Models/BarModels.cs      # DTO records only, no behaviour
#   tools/seed-*.ts                      # one-off seed scripts, run by hand
# Globs use bash pattern matching, so "*" also crosses "/". Blank lines and lines starting
# with "#" are ignored. An entry WITHOUT a reason is rejected (warned about, exempts nothing):
# every exemption must say why, in the repo, where review sees it. Exemptions written only
# in a PR description do not count. Prefer an exact path; a glob can hide future logic.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT" || exit 1

BASE="${1:-}"
if [ -z "$BASE" ]; then
  BASE=$(grep '^base_branch:' project.config.md 2>/dev/null | head -1 \
    | sed 's/base_branch:[[:space:]]*//' | tr -d '"' | awk '{print $1}')
fi
BASE="${BASE:-develop}"

# Diff range: merge-base when the base exists, else staged+unstaged changes. origin/<base> wins:
# a local base branch can be stale or carry the very commits under test.
names() { git -c core.quotePath=false diff --no-renames --name-only --diff-filter=ACMR "$@" 2>/dev/null; }
REF="origin/$BASE"; git rev-parse --verify --quiet "$REF" >/dev/null || REF="$BASE"
if git merge-base "$REF" HEAD >/dev/null 2>&1; then CHANGED=$(names "$REF"...HEAD; names HEAD)
elif [ "${STRICT:-0}" = "1" ] && git rev-parse --verify --quiet HEAD >/dev/null; then
  echo "❌ test-guard: cannot compare with '$BASE' — nothing was checked. Fetch it with its history: git fetch --unshallow origin" >&2
  exit 2
else CHANGED=$(names HEAD; names --cached); fi
CHANGED=$(printf '%s\n%s\n' "$CHANGED" "$(git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null)" | sort -u | grep -v '^$' || true)

is_test_file() {
  grep -qiE '(\.spec\.|\.test\.|_test\.|(^|/)test_|Tests?\.cs$|\.Tests/|Test(s|IT)?\.java$|_test\.go$|(^|/)(tests?|__tests__|spec|e2e|cypress|playwright)/)' <<< "$1"
}

is_exempt() {
  grep -qiE '(migrations?/|(^|/)(docs|perf|scripts|\.github|\.claude|\.devpilot)/|\.md$|\.json$|\.ya?ml$|\.toml$|\.lock$|\.csproj$|\.sln$|\.config$|\.props$|\.s?css$|\.html$|\.svg$|\.env|\.gitignore|\.d\.ts$|\.g\.cs$|\.designer\.cs$|(^|[-._/])generated[-._/]|(^|/)(main|program|index|app\.config|app\.routes)\.(ts|cs|py|go|java)$|module\.ts$)' <<< "$1"
}

# Durable exemptions from the list file: "<path-or-glob>  # <reason>" per line.
EXEMPT_FILE="${TEST_GUARD_EXEMPT:-scripts/test-guard.exempt}"
EXEMPT_PATTERNS=()
if [ -f "$EXEMPT_FILE" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    case "$trimmed" in ''|'#'*) continue ;; esac
    pattern="${trimmed%%#*}"; pattern="${pattern%"${pattern##*[![:space:]]}"}"
    reason=""
    case "$trimmed" in *'#'*) reason="${trimmed#*#}"; reason="${reason#"${reason%%[![:space:]]*}"}" ;; esac
    if [ -z "$reason" ]; then
      echo "  ⚠️  $EXEMPT_FILE: '$pattern' has no '# reason' — ignored" >&2
      continue
    fi
    EXEMPT_PATTERNS+=("$pattern")
  done < "$EXEMPT_FILE"
fi

is_listed_exempt() {
  local p
  for p in ${EXEMPT_PATTERNS[@]+"${EXEMPT_PATTERNS[@]}"}; do
    # shellcheck disable=SC2053  # unquoted on purpose: the entry is a glob
    [[ "$1" == $p ]] && return 0
  done
  return 1
}

# All test files in the repo, once (tracked + new).
ALL_FILES=$( { git -c core.quotePath=false ls-files; git -c core.quotePath=false ls-files --others --exclude-standard; } 2>/dev/null | sort -u)
TEST_POOL=$(printf '%s\n' "$ALL_FILES" \
  | grep -E '\.(ts|tsx|js|jsx|mjs|cs|py|go|java|vue)$' \
  | grep -iE '(\.spec\.|\.test\.|_test\.|(^|/)test_|Tests?\.cs$|\.Tests/|Test(s|IT)?\.java$|_test\.go$|(^|/)(tests?|__tests__|spec|e2e)/)' || true)

family() {  # family <path> → web | cs | py | go | java
  case "$1" in *.cs) echo cs ;; *.py) echo py ;; *.go) echo go ;; *.java) echo java ;; *) echo web ;; esac
}

subject_of() {  # subject_of <test-file> → the name it tests: order.spec.ts → order · OrderTests.cs → Order
  local n; n=$(basename "$1"); n="${n%.*}"
  case "$1" in
    *.cs|*.java) n=$(sed -E 's/\.?(Tests?|IT)$//' <<< "$n") ;;
    *)           n="${n%.spec}"; n="${n%.test}"; n="${n%_test}"; n="${n#test_}" ;;
  esac
  printf '%s' "$n"
}

# A file named like a test but with no test in it proves nothing: an empty describe() or a skipped case is not one.
has_case() {
  grep -vE '(^|[^A-Za-z0-9_])((it|test)\.(skip|todo)|x(it|test))[[:space:]]*\(' "$1" 2>/dev/null \
    | grep -E '(^|[^A-Za-z0-9_])(it|test)(\.[a-z.]+)?[[:space:]]*[(`]|\[(Fact|Theory|Test|TestMethod|TestCase|Property)|def test|@(Parameterized)?Test|func (Test|Fuzz)' >/dev/null
}

pascal() { awk -F'[-._]' '{ for (i = 1; i <= NF; i++) printf "%s%s", toupper(substr($i,1,1)), substr($i,2) }' <<< "$1"; }

# npm packages the repo installs ("@angular/router"), not its own workspaces: an import of one is no test of our file.
EXTERNAL=$(printf '%s\n' "$ALL_FILES" | grep -E '(^|/)package\.json$' | tr '\n' '\0' | xargs -0 grep -ohE '"[^"]+"[[:space:]]*:[[:space:]]*"([~^<>=v]*[0-9][^"]*|latest|next|npm:[^"]*|catalog:[^"]*)"' 2>/dev/null | sed -E 's/^"([^"]+)".*/\1/' | sort -u | tr '\n' ' ')

# same_name <source-path> → how many files in the repo carry its file name
same_name() { printf '%s\n' "$ALL_FILES" | awk -v b="$(basename "$1" | tr '[:upper:]' '[:lower:]')" '{ f = tolower($0); sub(/.*\//, "", f); if (f == b) n++ } END { print n + 0 }'; }

# imports_web <test-file> <source-path> → 0 when an import / require / mock in the test resolves to the source
imports_web() {
  grep -oE "(from|import|require|[Mm]ock|importActual|importOriginal)[[:space:]]*(<[^>]*>)?[[:space:]]*\(?[[:space:]]*['\"][^'\"]+['\"]" "$1" 2>/dev/null \
    | sed -E "s/^[^'\"]*['\"]//; s/['\"]$//" | awk -v dir="$(dirname "$1")" -v src="$2" -v n="$(same_name "$2")" -v ext=" $EXTERNAL" '
      function strip(p) { sub(/\.(js|jsx|ts|tsx|mjs|vue)$/, "", p); return p }
      BEGIN { src = strip(src); base = src; sub(/.*\//, "", base); one = (n + 0 <= 1) }
      { split($0, s, "/"); pkg = ($0 ~ /^@/) ? s[1] "/" s[2] : s[1]
        if (index(ext, " " pkg " ")) next                  # a library, whatever its last word is
        p = strip($0)
        if (p ~ /^\./) {                                   # ./order · ../orders/order → resolved from the test
          m = split(dir "/" p, a, "/"); k = 0
          for (i = 1; i <= m; i++) { if (a[i] == "" || a[i] == ".") continue; if (a[i] == ".." && k > 0) k--; else o[++k] = a[i] }
          r = ""; for (i = 1; i <= k; i++) r = r (i > 1 ? "/" : "") o[i]
          if (r == src) hit = 1; next
        }
        r = p; sub(/^[^\/]*\//, "", r)                       # @app/orders/order → everything after the alias
        leaf = p; sub(/.*\//, "", leaf)
        # an alias hides the folder: with one file of that name the last word is enough, else the folder must fit
        if (p ~ /\// && leaf == base && one) hit = 1
        if (r ~ /\// && substr("/" src, length(src) + 1 - length(r)) == "/" r) hit = 1
      }
      END { exit !hit }'
}

# imports_py <test-file> <source-path> → 0 when the test imports that module, folder included
imports_py() {
  awk -v src="$2" '
    function leaf(m) { sub(/.*\./, "", m); return m }
    function same(m) { sub(/^\.+/, "", m); return m != "" && leaf(m) == leaf(src) && (m == src || substr("." src, length(src) + 1 - length(m)) == "." m) }
    BEGIN { sub(/\.py$/, "", src); gsub(/\//, ".", src); pkg = src; if (!sub(/\.[^.]*$/, "", pkg)) pkg = "" }
    { sub(/#.*/, "") }
    open { names = $0; if (names ~ /\)/) open = 0; gsub(/[(),]/, " ", names); n = split(names, w, " "); for (i = 1; i <= n; i++) if (same(from "." w[i])) hit = 1; next }
    /^[[:space:]]*from[[:space:]]/ {
      from = $2; if (same(from)) hit = 1
      names = $0; sub(/^.*[[:space:]]import[[:space:]]*/, "", names); if (names ~ /\(/ && names !~ /\)/) open = 1
      gsub(/[(),]/, " ", names); n = split(names, w, " "); for (i = 1; i <= n; i++) if (same(from (from ~ /\.$/ ? "" : ".") w[i])) hit = 1
    }
    /^[[:space:]]*import[[:space:]]/ { names = $0; sub(/^[[:space:]]*import[[:space:]]*/, "", names); gsub(/,/, " ", names); n = split(names, w, " "); for (i = 1; i <= n; i++) if (same(w[i])) hit = 1 }
    END { exit !hit }' "$1"
}

# uses <test-file> <source-path> → 0 when the test imports the source, or names its type
uses() {
  local t="$1" stem cls
  stem=$(basename "$2"); stem="${stem%.*}"
  case "$(family "$t")" in
    web)
      imports_web "$t" "$2" && return 0
      cls=$(pascal "$stem")                                                    # import { OrderService } from '@app/orders'
      grep -vE "/$(sed 's/[].[*^$+?(){}|\\]/\\&/g' <<< "$stem")(\.[a-z]+)?['\"]" "$t" \
        | grep -E "^[[:space:]]*import .*[^A-Za-z0-9_]${cls}[^A-Za-z0-9_]|^[[:space:]]*(type )?${cls},?[[:space:]]*$" >/dev/null ;;
    py)   imports_py "$t" "$2" ;;
    *)    sed 's/"[^"]*"//g; s#//.*##' "$t" | grep -wF -- "$stem" >/dev/null ;;
  esac
}

# belongs <test-file> <source-path> → 0 when a test named after the source is about THIS file. With two
# utils.ts in the repo, users/utils.spec.ts says nothing about orders/utils.ts.
belongs() {
  local dir
  [ "$(same_name "$2")" -gt 1 ] || return 0
  dir=$(dirname "$2")
  [ "$(dirname "$1")" = "$dir" ] && return 0
  [ "$dir" != . ] && case "/$(dirname "$1")/" in *"/${dir##*/}/"*) return 0 ;; esac
  return 1
}

has_test() {
  local src="$1" stem fam t want
  stem=$(basename "$src"); stem="${stem%.*}"
  [ -z "$stem" ] && return 1
  fam=$(family "$src"); want=$(tr '[:upper:]' '[:lower:]' <<< "$stem")
  while IFS= read -r t; do
    [ -n "$t" ] && [ -f "$t" ] && [ "$(family "$t")" = "$fam" ] || continue
    if [ "$(subject_of "$t" | tr '[:upper:]' '[:lower:]')" = "$want" ]; then belongs "$t" "$src" && has_case "$t" && return 0; fi
  done <<POOL
$(grep -iF -- "$stem" <<< "$TEST_POOL")
POOL
  while IFS= read -r t; do
    [ -n "$t" ] && [ "$(family "$t")" = "$fam" ] || continue
    uses "$t" "$src" && has_case "$t" && return 0
  done <<POOL
$( [ -n "$TEST_POOL" ] && tr '\n' '\0' <<< "$TEST_POOL" | xargs -0 grep -liF -- "$stem" 2>/dev/null; [ -n "$TEST_POOL" ] && tr '\n' '\0' <<< "$TEST_POOL" | xargs -0 grep -lF -- "$(pascal "$stem")" 2>/dev/null )
POOL
  return 1
}

MISSING=""; COVERED=0; SKIPPED=0; NEW_TESTS=0
while IFS= read -r f; do
  [ -z "$f" ] && continue
  case "$f" in
    '"'*) MISSING="${MISSING}  ❌ $f (unusual file name — rename it)
"; continue ;;
    *.ts|*.tsx|*.js|*.jsx|*.cs|*.py|*.go|*.java|*.vue) : ;;
    *) SKIPPED=$((SKIPPED + 1)); continue ;;
  esac
  if is_test_file "$f"; then NEW_TESTS=$((NEW_TESTS + 1)); continue; fi
  if is_exempt "$f";   then SKIPPED=$((SKIPPED + 1));   continue; fi
  if is_listed_exempt "$f"; then SKIPPED=$((SKIPPED + 1)); continue; fi
  [ -f "$f" ] || { SKIPPED=$((SKIPPED + 1)); continue; }
  if has_test "$f"; then
    COVERED=$((COVERED + 1))
  else
    MISSING="${MISSING}  ❌ $f
"
  fi
done <<EOF
$CHANGED
EOF

N_MISSING=$(printf '%s' "$MISSING" | grep -c '❌' || true)

echo "── test-guard (vs $BASE) ─────────────────────────────"
echo "  covered: $COVERED   new/changed tests: $NEW_TESTS   exempt: $SKIPPED   missing: $N_MISSING"
if [ "$N_MISSING" -gt 0 ]; then
  echo ""
  echo "  Changed source files with NO covering test:"
  printf '%s' "$MISSING"
  echo ""
  echo "  Fix: write the test (see .claude/skills/test-design/SKILL.md), or add a"
  echo "  justified entry (path + '# reason') to $EXEMPT_FILE. Run /dp-test to generate them."
fi
echo "──────────────────────────────────────────────────────"

if [ "${STRICT:-0}" = "1" ] && [ "$N_MISSING" -gt 0 ]; then exit 1; fi
exit 0
