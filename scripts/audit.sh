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
#   bash scripts/audit.sh --install-tools   install the scanners this repo needs and lacks (CI)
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

# Where pipx, pip --user and go install put the scanners.
PATH="$PATH:$HOME/.local/bin:${GOPATH:-$HOME/go}/bin"

# find_files <name…> → matching files at any depth, without dependency, build and gitignored folders
find_files() {
  local n
  local expr=()
  for n in "$@"; do [ ${#expr[@]} -gt 0 ] && expr+=(-o); expr+=(-name "$n"); done
  find . -type d \( -name node_modules -o -name .git -o -name .venv -o -name venv -o -name bin -o -name obj -o -name dist -o -name out \) -prune \
    -o -type f \( "${expr[@]}" \) -print 2>/dev/null | sort | not_ignored
}

# not_ignored: drops paths whose FOLDER is gitignored (a virtualenv, a cache). An ignored file in a normal
# folder stays: a gitignored lockfile is still what the project installs from.
not_ignored() {
  local list skip
  list=$(cat); [ -n "$list" ] || return 0
  skip=$(sed 's#/[^/]*$##' <<< "$list" | sort -u | git -c core.quotePath=false check-ignore --stdin 2>/dev/null)
  if [ -z "$skip" ]; then printf '%s\n' "$list"; return 0; fi
  { printf '%s\n' "$skip"; echo "--"; printf '%s\n' "$list"; } | awk '
    !body { if ($0 == "--") body = 1; else ign[$0] = 1; next }
    { d = $0; sub(/\/[^\/]*$/, "", d); if (!(d in ign)) print }'
}

clean()      { echo "  ✅ $1: clean"; }
vulnerable() { echo "  ⚠️  $1: vulnerabilities found"; tail -20 "$LOG" | sed 's/^/     /'; FOUND=1; }
unverified() {
  echo "  ❓ $1: NOT VERIFIED — $2"
  [ -s "$LOG" ] && tail -3 "$LOG" | cut -c1-200 | sed 's/^/     /'
  UNVERIFIED="${UNVERIFIED}  - $1: $2
"
}

# ng_library <dir> <npm lockfile> → 0 for an Angular library (ng-package.json) whose dependencies the workspace
# lockfile installs. Its package.json is what npm publishes, not a project of its own.
ng_library() {
  local n
  [ -f "$1/ng-package.json" ] || return 1
  for n in $(awk '/"(dependencies|optionalDependencies)"[[:space:]]*:/ { on = 1; sub(/^.*[dD]ependencies"[[:space:]]*:[[:space:]]*[{]/, "") }
                  on { line = $0; if (line ~ /}/) { sub(/}.*/, "", line); on = 0 }
                       while (match(line, /"[^"]+"[[:space:]]*:/)) { k = substr(line, RSTART + 1); sub(/".*/, "", k); print k; line = substr(line, RSTART + RLENGTH); sub(/^[[:space:]]*"[^"]*"/, "", line) } }' "$1/package.json"); do
    grep -qF "\"node_modules/$n\"" "$2" || return 1
  done
}

# in_workspaces <relative dir> <root package.json> → 0 when a "workspaces" pattern matches the folder
in_workspaces() {
  local re
  [ -f "$2" ] || return 1
  while IFS= read -r re; do [ -n "$re" ] && grep -qE "^$re\$" <<< "$1" && return 0; done <<EOF
$(tr -d '\n' < "$2" | grep -oE '"workspaces"[[:space:]]*:[[:space:]]*[[{].*' | sed 's/^[^[{]*//' | sed -E 's/^[{][^}]*"packages"[[:space:]]*:[[:space:]]*//' \
  | grep -oE '^\[[^]]*]' | grep -oE '"[^"]+"' \
  | sed -E 's/"//g; s#^\./##; s#/$##; s/[.+^$(){}|]/\\&/g; s#\*\*#@@#g; s#\*#[^/]*#g; s#@@#.*#g')
EOF
  return 1
}

# js_covered <dir> → 0 when a lockfile covers the package.json in <dir>: one beside it, or one above
# that knows it as a workspace. A lockfile further up that does not list it covers nothing.
js_covered() {
  local d="$1" rel="" l
  while :; do
    for l in package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock; do
      [ -f "$d/$l" ] || continue
      [ -z "$rel" ] && return 0
      case "$l" in
        pnpm-lock.yaml) grep -qE "^  ['\"]?$(sed 's/[.[*^$+?(){}|]/\\&/g' <<< "$rel")['\"]?:" "$d/$l" ;;
        yarn.lock)      in_workspaces "$rel" "$d/package.json" ;;
        *)              grep -qF "\"$rel\": {" "$d/$l" || ng_library "$1" "$d/$l" ;;
      esac
      return
    done
    [ "$d" = "." ] && return 1
    rel="${d##*/}${rel:+/$rel}"; d=$(dirname "$d")
  done
}

python_manifests() {
  { find_files 'requirements*.txt' pyproject.toml Pipfile; find_files '*.txt' | grep '/requirements/[^/]*\.txt$'; } | sort -u
}

if [ "${1:-}" = "--install-tools" ]; then
  if [ -n "$(python_manifests)" ] && ! command -v pip-audit >/dev/null 2>&1; then
    pipx install pip-audit || python3 -m pip install --user pip-audit || echo "⚠️  pip-audit could not be installed" >&2
  fi
  if [ -n "$(find_files pnpm-lock.yaml)" ] && ! command -v pnpm >/dev/null 2>&1; then npm install -g pnpm; fi
  if [ -n "$(find_files yarn.lock)" ] && ! command -v yarn >/dev/null 2>&1; then npm install -g yarn; fi
  if [ -n "$(find_files go.mod)" ] && ! command -v govulncheck >/dev/null 2>&1; then go install golang.org/x/vuln/cmd/govulncheck@latest; fi
  exit 0   # a scanner that is still missing is reported by the audit itself (NOT VERIFIED)
fi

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
    # The flags win over the project's .npmrc, where offline=true or omit=dev would skip the check quietly.
    npm)  ( cd "$dir" && npm audit --audit-level=high --offline=false --prefer-offline=false \
              --include=dev --include=optional --include=peer ) > "$LOG" 2>&1; rc=$?
          [ "$rc" -eq 0 ] && ! grep -qi 'vulnerabilit' "$LOG" && { unverified "$label" "npm audit gave no result"; return; } ;;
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
  # CI restores the solution; a project outside it has no assets yet.
  case "$1" in *.csproj) [ -f "$(dirname "$1")/obj/project.assets.json" ] || dotnet restore "$1" >/dev/null 2>&1 ;; esac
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
$(find_files package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock)
EOF
# A manifest with dependencies but no lockfile cannot be audited — say so.
while IFS= read -r f; do
  [ -n "$f" ] || continue
  grep -qE '"(dependencies|devDependencies|optionalDependencies)"' "$f" || continue
  js_covered "$(dirname "$f")" && continue
  RAN=1; : > "$LOG"; unverified "${f#./}" "no lockfile covers it — commit a package-lock.json, or add it to the workspaces"
done <<EOF
$(find_files package.json)
EOF

# Solutions, plus every project no solution lists: a worker beside Api.sln ships too.
DOTNET_TARGETS=$(find_files '*.sln' '*.slnx')
LISTED=$(while IFS= read -r f; do   # the full path of every project a solution names; two can share a file name
  [ -n "$f" ] && tr '\\' '/' < "$f" | grep -oE '"[^"]+\.csproj"' | tr -d '"' | awk -v dir="$(dirname "$f")" '
    { m = split(dir "/" $0, a, "/"); k = 0
      for (i = 1; i <= m; i++) { if (a[i] == "" || a[i] == ".") continue; if (a[i] == ".." && k > 0) k--; else o[++k] = a[i] }
      r = "."; for (i = 1; i <= k; i++) r = r "/" o[i]; print r }'
done <<EOF
$DOTNET_TARGETS
EOF
)
LOOSE=$(find_files '*.csproj' | while IFS= read -r f; do grep -qxF -- "$f" <<< "$LISTED" || printf '%s\n' "$f"; done)
DOTNET_TARGETS="$DOTNET_TARGETS
$LOOSE"
while IFS= read -r f; do [ -n "$f" ] && audit_dotnet "$f"; done <<EOF
$DOTNET_TARGETS
EOF

while IFS= read -r f; do
  [ -n "$f" ] || continue
  case "$f" in
    # A pyproject that only configures tools (ruff, pytest) declares nothing to audit.
    *pyproject.toml) grep -qE '^dependencies[[:space:]]*=|^\[(project\.optional-dependencies|dependency-groups|tool\.poetry)' "$f" || continue
                     # Poetry's own format, which pip-audit cannot read: the exported requirements.txt is scanned
                     ! grep -qE '^\[project\]' "$f" && [ -f "$(dirname "$f")/requirements.txt" ] && continue ;;
    *Pipfile) [ -f "$(dirname "$f")/requirements.txt" ] && continue
              RAN=1; : > "$LOG"; unverified "${f#./}" "pip-audit cannot read a Pipfile — export it: pipenv requirements > requirements.txt"; continue ;;
  esac
  audit_python "$f"
done <<EOF
$(python_manifests)
EOF

while IFS= read -r f; do [ -n "$f" ] && audit_go "$f"; done <<EOF
$(find_files go.mod)
EOF

echo "──────────────────────────────────────────────────────"
[ "$RAN" = 0 ] && { echo "No supported manifest found — nothing to audit."; exit 0; }
if [ "$FOUND" = 1 ]; then echo "⚠️  vulnerabilities found."; fi
if [ -n "$UNVERIFIED" ]; then echo "❓ not verified — these are NOT known to be clean:"; printf '%s' "$UNVERIFIED"; fi
[ "$FOUND" = 0 ] && [ -z "$UNVERIFIED" ] && { echo "✅ no high/critical vulnerabilities"; exit 0; }
[ "${STRICT:-0}" = "1" ] || exit 0
[ "$FOUND" = 1 ] && exit 1
exit 2
