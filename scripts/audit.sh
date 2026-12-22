#!/usr/bin/env bash
# =============================================================================
# audit.sh — dependency vulnerability scan (stack-aware, monorepo-aware).
#
# Finds every npm / pnpm / yarn lockfile, .NET solution or project, Python requirements file /
# pyproject and Go module in the repo and runs the matching scanner on each one.
# A scan that could not run (tool missing, not restored, no network) is reported as
# NOT VERIFIED — it is never counted as clean.
#
#   bash scripts/audit.sh             advisory: reports, always exits 0
#   STRICT=1 bash scripts/audit.sh    gate: 1 = vulnerabilities found · 2 = a scan could not run
#
# npm / pnpm / yarn fail on high and critical; NuGet, pip-audit and govulncheck on any advisory.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT" || exit 2
FOUND=0
RAN=0
UNVERIFIED=""
LOG=$(mktemp "${TMPDIR:-/tmp}/devpilot-audit.XXXXXX")
trap 'rm -f "$LOG"' EXIT
# The NuGet report is matched by its English text.
export DOTNET_CLI_UI_LANGUAGE=en DOTNET_NOLOGO=1

# find_files <maxdepth> <name…> → matching files, dependency and build folders pruned
find_files() {
  local depth="$1" n; shift
  local expr=()
  for n in "$@"; do [ ${#expr[@]} -gt 0 ] && expr+=(-o); expr+=(-name "$n"); done
  find . -maxdepth "$depth" -type d \( -name node_modules -o -name .git -o -name .venv -o -name venv -o -name bin -o -name obj -o -name dist -o -name out \) -prune \
    -o -type f \( "${expr[@]}" \) -print 2>/dev/null | sort
}

clean()      { echo "  ✅ $1: clean"; }
vulnerable() { echo "  ⚠️  $1: vulnerabilities found"; tail -20 "$LOG" | sed 's/^/     /'; FOUND=1; }
unverified() {
  echo "  ❓ $1: NOT VERIFIED — $2"
  [ -s "$LOG" ] && tail -3 "$LOG" | cut -c1-200 | sed 's/^/     /'
  UNVERIFIED="${UNVERIFIED}  - $1: $2
"
}

# has_lock_above <dir> → 0 when dir or a parent has a JS lockfile (npm / pnpm / yarn workspaces)
has_lock_above() {
  local d="$1" l
  while :; do
    for l in package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock; do [ -f "$d/$l" ] && return 0; done
    [ "$d" = "." ] && return 1
    d=$(dirname "$d")
  done
}

audit_js() {  # audit_js <lockfile>
  local dir tool rc label
  dir=$(dirname "$1"); label="$1"; label="${label#./}"
  case "$1" in
    *pnpm-lock.yaml) tool=pnpm ;;
    *yarn.lock)      tool=yarn ;;
    *)               tool=npm ;;
  esac
  RAN=1; : > "$LOG"
  command -v "$tool" >/dev/null 2>&1 || { unverified "$label" "$tool is not installed"; return; }
  case "$tool" in
    npm)  ( cd "$dir" && npm audit --audit-level=high ) > "$LOG" 2>&1; rc=$? ;;
    pnpm) ( cd "$dir" && pnpm audit --audit-level high ) > "$LOG" 2>&1; rc=$? ;;
    yarn)
      if [ -f "$dir/.yarnrc.yml" ]; then ( cd "$dir" && yarn npm audit --all --recursive --severity high ) > "$LOG" 2>&1; rc=$?
      else  # Yarn 1 exits with a bit mask: 8 = high, 16 = critical
        ( cd "$dir" && yarn audit --level high ) > "$LOG" 2>&1; rc=$?
        [ "$rc" -gt 1 ] && [ $((rc & 24)) -eq 0 ] && rc=0
      fi ;;
  esac
  if [ "$rc" -eq 0 ]; then clean "$label ($tool audit)"
  elif grep -qiE 'severity|vulnerabilit' "$LOG" && ! grep -qE '^npm (ERR!|error)|ERR_PNPM' "$LOG"; then vulnerable "$label ($tool audit)"
  else unverified "$label" "$tool audit failed (exit $rc)"; fi
}

audit_dotnet() {  # audit_dotnet <sln|csproj>
  local rc label="${1#./}"
  RAN=1; : > "$LOG"
  command -v dotnet >/dev/null 2>&1 || { unverified "$label" "dotnet is not installed"; return; }
  dotnet list "$1" package --vulnerable --include-transitive > "$LOG" 2>&1; rc=$?
  if grep -qi 'has the following vulnerable' "$LOG"; then
    grep '>' "$LOG" | head -20 > "$LOG.v"; mv "$LOG.v" "$LOG"; vulnerable "$label (NuGet)"
  elif [ "$rc" -ne 0 ] || grep -qiE '(^|[[:space:]])error( [A-Z]+[0-9]+)?:|no assets file' "$LOG"; then
    unverified "$label" "dotnet list package failed (exit $rc) — run dotnet restore first"
  elif grep -qi 'no vulnerable packages' "$LOG"; then clean "$label (NuGet)"
  else unverified "$label" "dotnet list package gave no result"; fi
}

audit_python() {  # audit_python <requirements*.txt|pyproject.toml>
  local rc label="${1#./}"
  RAN=1; : > "$LOG"
  command -v pip-audit >/dev/null 2>&1 || { unverified "$label" "pip-audit is not installed (pip install pip-audit)"; return; }
  # Without an argument pip-audit scans the machine's Python, not the project.
  case "$1" in
    *.txt) pip-audit -r "$1" > "$LOG" 2>&1; rc=$? ;;
    *)     pip-audit "$(dirname "$1")" > "$LOG" 2>&1; rc=$? ;;
  esac
  if [ "$rc" -eq 0 ]; then clean "$label (pip-audit)"
  elif grep -qiE 'found [0-9]+ known vulnerabilit' "$LOG"; then vulnerable "$label (pip-audit)"
  else unverified "$label" "pip-audit failed (exit $rc)"; fi
}

audit_go() {  # audit_go <go.mod>
  local rc label="${1#./}"
  RAN=1; : > "$LOG"
  command -v govulncheck >/dev/null 2>&1 || { unverified "$label" "govulncheck is not installed (go install golang.org/x/vuln/cmd/govulncheck@latest)"; return; }
  ( cd "$(dirname "$1")" && govulncheck ./... ) > "$LOG" 2>&1; rc=$?
  if [ "$rc" -eq 0 ]; then clean "$label (govulncheck)"
  elif [ "$rc" -eq 3 ]; then vulnerable "$label (govulncheck)"     # 3 = vulnerabilities, 1 = error
  else unverified "$label" "govulncheck failed (exit $rc)"; fi
}

echo "── dependency audit ──────────────────────────────────"

while IFS= read -r f; do [ -n "$f" ] && audit_js "$f"; done <<EOF
$(find_files 4 package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock)
EOF
# A manifest with dependencies but no lockfile cannot be audited — say so.
while IFS= read -r f; do
  [ -n "$f" ] || continue
  grep -qE '"(dependencies|devDependencies|optionalDependencies)"' "$f" || continue
  has_lock_above "$(dirname "$f")" && continue
  RAN=1; : > "$LOG"; unverified "${f#./}" "no lockfile — commit package-lock.json"
done <<EOF
$(find_files 4 package.json)
EOF

DOTNET_TARGETS=$(find_files 4 '*.sln' '*.slnx')
[ -z "$DOTNET_TARGETS" ] && DOTNET_TARGETS=$(find_files 5 '*.csproj')
while IFS= read -r f; do [ -n "$f" ] && audit_dotnet "$f"; done <<EOF
$DOTNET_TARGETS
EOF

while IFS= read -r f; do
  [ -n "$f" ] || continue
  case "$f" in
    # A pyproject that only configures tools (ruff, pytest) declares nothing to audit.
    *pyproject.toml) grep -qE '^\[project\]|^\[tool\.poetry' "$f" || continue
                     [ -f "$(dirname "$f")/requirements.txt" ] && continue ;;
  esac
  audit_python "$f"
done <<EOF
$(find_files 4 'requirements*.txt' pyproject.toml)
EOF

while IFS= read -r f; do [ -n "$f" ] && audit_go "$f"; done <<EOF
$(find_files 4 go.mod)
EOF

echo "──────────────────────────────────────────────────────"
[ "$RAN" = 0 ] && { echo "No supported manifest found — nothing to audit."; exit 0; }
if [ "$FOUND" = 1 ]; then echo "⚠️  vulnerabilities found."; fi
if [ -n "$UNVERIFIED" ]; then echo "❓ not verified — these are NOT known to be clean:"; printf '%s' "$UNVERIFIED"; fi
[ "$FOUND" = 0 ] && [ -z "$UNVERIFIED" ] && { echo "✅ no high/critical vulnerabilities"; exit 0; }
[ "${STRICT:-0}" = "1" ] || exit 0
[ "$FOUND" = 1 ] && exit 1
exit 2
