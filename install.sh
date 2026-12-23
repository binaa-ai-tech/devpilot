#!/usr/bin/env bash
# =============================================================================
# devpilot — Installer
#
# Installs the devpilot AI team system into any project.
#
# Remote install (from any project root):
#   curl -fsSL https://raw.githubusercontent.com/binaa-ai-tech/devpilot/main/install.sh | bash
#
# Local install (from a cloned copy):
#   bash /path/to/devpilot/install.sh
#
# This installs:
#   .claude/          — Claude Code commands + agent definitions
#   .devpilot/        — shared rules, prompts, templates
#   .claude/skills/   — DevPilot skills (native Claude Code skills)
#   scripts/          — git-flow, Jira, test, deploy helpers
#   CLAUDE.md         — project context (Claude Code)
#   project.config.md — team + Claude model config (edit with /dp-setup wizard)
# =============================================================================
set -euo pipefail

# Non-interactive mode: --defaults / -y accepts every recommended default.
DEVPILOT_DEFAULTS=0
for _arg in "$@"; do
  case "$_arg" in --defaults|-y) DEVPILOT_DEFAULTS=1 ;; esac
done

# When piped via curl | bash, stdin IS the script — bash and read() both fight over it.
# Fix: download a clean copy to a temp file and re-exec from disk, redirecting stdin
# from the controlling terminal so every `read` prompt gets the keyboard, not the pipe.
# Re-exec ONLY when actually piped ($0 isn't a file on disk) — a disk run with
# non-tty stdin (CI, --defaults) must keep running THIS version, not re-download.
if [ ! -t 0 ] && [ -z "${DEVPILOT_REEXEC:-}" ] && [ ! -f "$0" ]; then
  if [ "$DEVPILOT_DEFAULTS" = 1 ]; then
    TMPFILE=$(mktemp "${TMPDIR:-/tmp}/devpilot-install.XXXXXX")
    curl -fsSL "https://raw.githubusercontent.com/binaa-ai-tech/devpilot/main/install.sh" -o "$TMPFILE"
    DEVPILOT_REEXEC=1 bash "$TMPFILE" "$@" < /dev/null
    rm -f "$TMPFILE"
    exit $?
  fi
  if [ ! -e /dev/tty ]; then
    echo "Error: no terminal available for interactive prompts." >&2
    echo "Download and run instead:" >&2
    echo "  curl -fsSL ${REPO:-https://raw.githubusercontent.com/binaa-ai-tech/devpilot/main}/install.sh -o /tmp/devpilot-install.sh && bash /tmp/devpilot-install.sh" >&2
    exit 1
  fi
  # Trailing X's only — macOS BSD mktemp won't randomize when a suffix (.sh)
  # follows the X's; it would create a literal file that collides on re-run.
  TMPFILE=$(mktemp "${TMPDIR:-/tmp}/devpilot-install.XXXXXX")
  curl -fsSL "https://raw.githubusercontent.com/binaa-ai-tech/devpilot/main/install.sh" -o "$TMPFILE"
  DEVPILOT_REEXEC=1 bash "$TMPFILE" "$@" < /dev/tty
  rm -f "$TMPFILE"
  exit $?
fi

REPO="https://raw.githubusercontent.com/binaa-ai-tech/devpilot/main"
PROJECT_ROOT=$(pwd)

# Detect if running from a local clone (DEVPILOT_LOCAL set, or install.sh is in the same dir as .claude/)
DEVPILOT_LOCAL=""
if [ -d "$(dirname "$0")/.claude" ]; then
  DEVPILOT_LOCAL="$(cd "$(dirname "$0")" && pwd)"
fi

# Never install into DevPilot's own source tree: every copy would be a file onto itself.
if [ -n "$DEVPILOT_LOCAL" ] && [ "$PROJECT_ROOT" -ef "$DEVPILOT_LOCAL" ]; then
  echo "Error: this is the DevPilot repo itself — run the installer from your project instead:" >&2
  echo "  cd <your-project> && bash $DEVPILOT_LOCAL/install.sh ${1:-}" >&2
  exit 1
fi

GREEN="\033[0;32m"
YELLOW="\033[1;33m"
CYAN="\033[0;36m"
BOLD="\033[1m"
RESET="\033[0m"

info()    { echo -e "${GREEN}[install]${RESET} $*"; }
warn()    { echo -e "${YELLOW}[warn]${RESET} $*"; }
section() {
  echo ""
  echo -e "${CYAN}${BOLD}╭──────────────────────────────────────────────────────────╮${RESET}"
  printf  "${CYAN}${BOLD}│${RESET}  ${BOLD}%-56s${RESET}${CYAN}${BOLD}│${RESET}\n" "$*"
  echo -e "${CYAN}${BOLD}╰──────────────────────────────────────────────────────────╯${RESET}"
}
ask()     { printf "${BOLD}%s${RESET}" "$*"; }

# Track files that could not be installed, so a partial install is loud, not silent.
# (Plain string + counter, not an array — stays bash 3.2 safe under `set -u`.)
FETCH_FAILED=""
FETCH_FAIL_COUNT=0

# Download a file — from local clone if available, else from GitHub
fetch() {
  local src="$1"  # path relative to devpilot root
  local dst="$2"  # destination path

  mkdir -p "$(dirname "$dst")"

  if [ -n "$DEVPILOT_LOCAL" ] && [ -f "$DEVPILOT_LOCAL/$src" ]; then
    cp "$DEVPILOT_LOCAL/$src" "$dst"
  elif curl -fsSL "$REPO/$src" -o "$dst" 2>/dev/null; then
    : # fetched from the remote
  else
    warn "$src not found — skipping"
    FETCH_FAILED="${FETCH_FAILED}    - ${src}
"
    FETCH_FAIL_COUNT=$((FETCH_FAIL_COUNT + 1))
  fi
  case "$dst" in /*) ;; *) [ -f "$dst" ] && record "$dst" ;; esac
  return 0
}

# ── Edited-file guard ────────────────────────────────────────────────────────
# .devpilot/managed.sha (committed) records the hash of every managed file the installer wrote.
# On --update a file is refreshed only when it is still exactly what DevPilot shipped:
#   · recorded and unchanged                → refreshed
#   · recorded and changed                  → the team edited it: kept
#   · recorded but deleted                  → the team removed it: not re-added
#   · not recorded (installs before 6.3.0)  → refreshed only if it matches a DevPilot release or
#                                             the incoming copy; anything else is kept
#   · listed in .devpilot/keep-local        → never touched (paths or globs, one per line)
# Agent files are hashed without their model: line — model-profiles.sh rewrites it.
# --overwrite-edited (or DEVPILOT_OVERWRITE_EDITED=1) restores the old overwrite-everything update.
MANIFEST=".devpilot/managed.sha"
KEEP_LOCAL=".devpilot/keep-local"
SKIP_LOG=".devpilot/logs/update-skipped.txt"
UPDATE_MODE=0
OVERWRITE_EDITED="${DEVPILOT_OVERWRITE_EDITED:-0}"
TAKE=""       # --take <path> (repeatable): take DevPilot's copy of this one edited file
_prev=""
for _arg in "$@"; do
  case "$_arg" in
    --overwrite-edited) OVERWRITE_EDITED=1 ;;
    --take=*) TAKE="$TAKE ${_arg#--take=}" ;;
  esac
  [ "$_prev" = "--take" ] && TAKE="$TAKE $_arg"
  _prev="$_arg"
done
NEW_MANIFEST=$(mktemp "${TMPDIR:-/tmp}/devpilot-manifest.XXXXXX")
trap 'rm -f "$NEW_MANIFEST" ${KNOWN:+"$KNOWN"}; [ -n "${HIST_DIR:-}" ] && rm -rf "$HIST_DIR"; :' EXIT
SKIPPED=""
SKIP_COUNT=0
KNOWN=""      # file of every DevPilot blob hash (lazy, see load_known)
HISTORY=0     # 1 when DevPilot's git history was available to build KNOWN
LEGACY=0      # 1 when updating an install that has no manifest yet (installed before 6.3.0)
ADDED=""
ADD_COUNT=0

# dp_hash <file> [logical-path] — git blob hash; agent files without their model: line.
dp_hash() {
  case "${2:-$1}" in
    .claude/agents/*.md) sed '/^model:/d' "$1" | git hash-object --stdin 2>/dev/null ;;
    *) git hash-object "$1" 2>/dev/null ;;
  esac
}
record() { local h; h=$(dp_hash "$1") && [ -n "$h" ] && printf '%s  %s\n' "$h" "$1" >> "$NEW_MANIFEST"; return 0; }
manifest_hash() { [ -f "$MANIFEST" ] && awk -v p="$1" '$1 !~ /^#/ && $2 == p { print $1; exit }' "$MANIFEST"; return 0; }
keep_local() {
  [ -f "$KEEP_LOCAL" ] || return 1
  local pat
  while IFS= read -r pat || [ -n "$pat" ]; do
    pat="${pat%%#*}"; pat="${pat%"${pat##*[![:space:]]}"}"; pat="${pat#"${pat%%[![:space:]]*}"}"
    [ -z "$pat" ] && continue
    case "$pat" in */) pat="${pat}*" ;; esac
    # shellcheck disable=SC2254  # the entry is a glob on purpose
    case "$1" in $pat) return 0 ;; esac
  done < "$KEEP_LOCAL"
  return 1
}
# Every blob DevPilot ever shipped: from the local clone, else a bare clone of the repo.
load_known() {
  [ -n "$KNOWN" ] && return 0
  KNOWN=$(mktemp "${TMPDIR:-/tmp}/devpilot-known.XXXXXX")
  local h=""
  if [ -n "$DEVPILOT_LOCAL" ] && git -C "$DEVPILOT_LOCAL" rev-parse --git-dir >/dev/null 2>&1; then
    h="$DEVPILOT_LOCAL"
  else
    HIST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/devpilot-history.XXXXXX")
    git clone -q --bare "${DEVPILOT_GIT_URL:-https://github.com/binaa-ai-tech/devpilot.git}" "$HIST_DIR/h" >/dev/null 2>&1 && h="$HIST_DIR/h"
  fi
  [ -n "$h" ] || return 0
  HISTORY=1
  git -C "$h" rev-list --objects --all 2>/dev/null | cut -d' ' -f1 >> "$KNOWN" || true
  local b
  git -C "$h" log --all --format= --raw --no-abbrev -- .claude/agents 2>/dev/null | awk '{ print $4 }' | sort -u \
    | while IFS= read -r b; do
        git -C "$h" cat-file -p "$b" 2>/dev/null | sed '/^model:/d' | git hash-object --stdin 2>/dev/null
      done >> "$KNOWN" || true
  return 0
}
is_known() { load_known; [ -n "$1" ] && grep -qxF "$1" "$KNOWN"; }
# upstream_hash <src> <dst> — hash of the incoming copy (no failure bookkeeping).
upstream_hash() {
  local t h=""; t=$(mktemp "${TMPDIR:-/tmp}/devpilot-up.XXXXXX")
  if { [ -n "$DEVPILOT_LOCAL" ] && [ -f "$DEVPILOT_LOCAL/$1" ] && cp "$DEVPILOT_LOCAL/$1" "$t"; } \
     || curl -fsSL "$REPO/$1" -o "$t" 2>/dev/null; then h=$(dp_hash "$t" "$2"); fi
  rm -f "$t"; printf '%s' "$h"
}
skipped() {
  SKIPPED="${SKIPPED}    - $1 ($2)
"
  SKIP_COUNT=$((SKIP_COUNT + 1))
  mkdir -p "$(dirname "$SKIP_LOG")"; printf '%s\t%s\n' "$1" "$2" >> "$SKIP_LOG"
  local rec; rec=$(manifest_hash "$1"); [ -n "$rec" ] && printf '%s  %s\n' "$rec" "$1" >> "$NEW_MANIFEST"
  return 0
}
# edited_reason <src> <dst> — prints why dst must be kept; prints nothing when it may be refreshed.
edited_reason() {
  local src="$1" dst="$2" rec cur
  [ "$UPDATE_MODE" = 1 ] && [ "$OVERWRITE_EDITED" != 1 ] || return 0
  case " $TAKE " in *" $dst "*) return 0 ;; esac
  keep_local "$dst" && { echo "listed in $KEEP_LOCAL"; return 0; }
  rec=$(manifest_hash "$dst")
  if [ ! -e "$dst" ]; then
    [ -n "$rec" ] && echo "deleted by the team — not re-added"
    return 0
  fi
  cur=$(dp_hash "$dst")
  if [ -n "$rec" ]; then
    [ "$cur" = "$rec" ] || echo "edited since DevPilot installed it"
  elif ! is_known "$cur" && [ "$cur" != "$(upstream_hash "$src" "$dst")" ]; then
    echo "differs from every DevPilot release"
  fi
  return 0
}
# refresh <src> <dst> — fetch, unless the team changed dst (then keep theirs and report it).
refresh() {
  local why new=0; why=$(edited_reason "$1" "$2")
  if [ -n "$why" ]; then skipped "$2" "$why"; return 0; fi
  [ -e "$2" ] || new=1
  fetch "$1" "$2"
  # Without a manifest a missing file may be new in this release or one the team deleted: list it.
  if [ "$UPDATE_MODE" = 1 ] && [ "$LEGACY" = 1 ] && [ "$new" = 1 ] && [ -f "$2" ]; then
    ADDED="${ADDED}    - $2
"
    ADD_COUNT=$((ADD_COUNT + 1))
    mkdir -p "$(dirname "$SKIP_LOG")"; printf '%s\t%s\n' "$2" "added (not present before)" >> "$SKIP_LOG"
  fi
  return 0
}
# retire <path> — remove a file DevPilot no longer ships, unless the team edited it.
retire() {
  local f="$1" cur rec
  [ -f "$f" ] || return 0
  if [ "$UPDATE_MODE" = 1 ] && [ "$OVERWRITE_EDITED" != 1 ]; then
    rec=$(manifest_hash "$f"); cur=$(dp_hash "$f")
    if keep_local "$f" || { [ -n "$rec" ] && [ "$cur" != "$rec" ]; } || { [ -z "$rec" ] && ! is_known "$cur"; }; then
      skipped "$f" "retired by DevPilot but edited — kept; delete it when you no longer need it"
      return 0
    fi
  fi
  rm -f "$f"
}
write_manifest() {
  mkdir -p .devpilot
  { echo "# DevPilot managed files — the hash the installer wrote. install.sh --update refreshes a file"
    echo "# only while its hash still matches; edit a file and the update keeps your version."
    awk '!seen[$2]++' "$NEW_MANIFEST" | sort -k2,2; } > "$MANIFEST"
  return 0
}
skip_summary() {
  if [ "$ADD_COUNT" -gt 0 ]; then
    echo ""
    warn "${ADD_COUNT} file(s) added that this project did not have — new in DevPilot, or removed by your team"
    warn "before DevPilot recorded its files (installs before 6.3.0). If your team removed one on purpose,"
    warn "delete it again and add its path to $KEEP_LOCAL — later updates then leave it out:"
    printf '%s' "$ADDED"
  fi
  [ "$SKIP_COUNT" -eq 0 ] && return 0
  echo ""
  warn "${SKIP_COUNT} file(s) kept as they are — your team changed them, so the update did not overwrite them:"
  printf '%s' "$SKIPPED"
  [ "$HISTORY" = 1 ] || warn "DevPilot's history was unreachable, so older unedited copies may be listed too."
  echo "    Compare one with DevPilot's copy, then take it:  bash install.sh --update --take <path>"
  echo "    Take them all:  bash install.sh --update --overwrite-edited   (list: $SKIP_LOG)"
  echo "    Never touch one again: add its path to $KEEP_LOCAL"
}

# Native Claude Code skills shipped by DevPilot (.claude/skills/<name>/SKILL.md).
DEVPILOT_SKILLS="core-rules definition-of-ready spec-review architecture-guard angular-dev angular-testing accessibility dotnet-api efcore-sqlserver dotnet-testing python-api python-testing api-contract test-design ui-e2e-playwright token-lean-testing test-guard verify-change performance review-checklist security-scan definition-of-done auto-merge release-ops self-heal stack-upgrade"
install_skills() {
  local n
  for n in $DEVPILOT_SKILLS; do refresh ".claude/skills/$n/SKILL.md" ".claude/skills/$n/SKILL.md"; done
  refresh ".claude/skills/README.md" ".claude/skills/README.md"
  # v6.0 merged test-strategy + test-case-design → test-design and estimation-and-slicing →
  # definition-of-ready. Remove DevPilot's old copies; a team-edited folder with extra files stays.
  for n in test-strategy test-case-design estimation-and-slicing; do
    retire ".claude/skills/$n/SKILL.md"; rmdir ".claude/skills/$n" 2>/dev/null || true
  done
  # Before v5.5 skills lived in .devpilot/skills/*.md — remove DevPilot's copies there
  # (code-review.md is now review-checklist), keep anything the team added.
  if [ -d .devpilot/skills ]; then
    for n in $DEVPILOT_SKILLS code-review README; do retire ".devpilot/skills/$n.md"; done
    rmdir .devpilot/skills 2>/dev/null || true
  fi
}

# Elephant-Goldfish Model (Google, Apache-2.0), vendored in .devpilot/egm — its MANIFEST lists
# every file, including the egm-* reviewer agents. Files from the previous MANIFEST are removed
# first so an upstream rename never leaves a stale persona behind.
install_egm() {
  local f
  if [ -f .devpilot/egm/MANIFEST ]; then
    while IFS= read -r f; do
      case "$f" in .devpilot/egm/*|.claude/agents/egm-*.md) rm -f "$f" ;; esac
    done < .devpilot/egm/MANIFEST
  fi
  fetch ".devpilot/egm/MANIFEST" ".devpilot/egm/MANIFEST"
  [ -f .devpilot/egm/MANIFEST ] || return 0
  while IFS= read -r f; do
    case "$f" in .devpilot/egm/*|.claude/agents/egm-*.md) fetch "$f" "$f" ;; esac
  done < .devpilot/egm/MANIFEST
}

# Report any skipped files. Returns non-zero if the install is incomplete.
fetch_summary() {
  [ "$FETCH_FAIL_COUNT" -eq 0 ] && return 0
  echo ""
  warn "${FETCH_FAIL_COUNT} file(s) could NOT be installed — this install is INCOMPLETE:"
  printf '%s' "$FETCH_FAILED" >&2
  warn "Fix network/repo access (or install from a local clone), then run: bash install.sh --update"
  return 1
}

# ── Update mode ──────────────────────────────────────────────────────────────
# `bash install.sh --update` refreshes the managed devpilot files in place and
# NEVER touches your settings: project.config.md, .devpilot/config.sh,
# and CLAUDE.md are left exactly as they are.
# (Keep these lists in sync with STEP 9.)
# Merge DevPilot's permission rules into an existing .claude/settings.json: adds the
# missing allow/ask rules (routine scripts, git, npm, dotnet, pytest → no prompts; deploy,
# rollback, repo settings, force-push → always ask). Never removes the user's rules.
ensure_permissions() {
  [ -f .claude/settings.json ] && command -v jq >/dev/null 2>&1 || return 0
  keep_local .claude/settings.json && { skipped .claude/settings.json "listed in $KEEP_LOCAL"; return 0; }
  local src tmp
  src=$(mktemp); tmp=$(mktemp)
  fetch ".claude/settings.json" "$src" >/dev/null 2>&1 || { rm -f "$src" "$tmp"; return 0; }
  # A rule the team put under ask or deny is never added to allow — that would loosen their policy.
  if jq --slurpfile d "$src" '
       .permissions = (.permissions // {})
       | ((.permissions.ask // []) + (.permissions.deny // [])) as $held
       | .permissions.allow = (((.permissions.allow // []) + (($d[0].permissions.allow // []) - $held)) | unique)
       | .permissions.ask   = (((.permissions.ask // [])   + ($d[0].permissions.ask // []))   | unique)
       | .permissions.allow as $ours
       | .permissions.deny  = (((.permissions.deny // [])  + (($d[0].permissions.deny // []) - $ours)) | unique)' \
       .claude/settings.json > "$tmp" 2>/dev/null; then
    if ! cmp -s "$tmp" .claude/settings.json; then
      mv "$tmp" .claude/settings.json; info "Permission rules merged into .claude/settings.json (fewer prompts; deploys still ask)"
    fi
  fi
  rm -f "$src" "$tmp"
}

# Bring DevPilot's own hook entries up to date (recognised by their exact old command): run from
# the project root whatever the current directory is, with a timeout, and let the scope hook see
# Bash and notebook edits too. Hooks the team wrote or changed are left alone.
ensure_hooks() {
  [ -f .claude/settings.json ] && command -v jq >/dev/null 2>&1 || return 0
  keep_local .claude/settings.json && return 0
  local tmp; tmp=$(mktemp)
  if jq '
      def own: {"bash scripts/session-start.sh": 60, "bash scripts/scope-hook.sh": 10, "bash scripts/usage-hook.sh": 30};
      def modern: (.command // "") as $c
        | if own[$c] then .timeout = (.timeout // own[$c]) | .command = ("bash \"$CLAUDE_PROJECT_DIR\"/" + ($c | ltrimstr("bash "))) else . end;
      if .hooks then .hooks |= with_entries(.value |= map(
        (if .matcher == "Edit|Write|MultiEdit" and any(.hooks[]?; (.command // "") == "bash scripts/scope-hook.sh")
         then .matcher = "Edit|Write|NotebookEdit|Bash" else . end)
        | if .hooks then .hooks |= map(modern) else . end)) else . end' .claude/settings.json > "$tmp" 2>/dev/null; then
    if ! cmp -s "$tmp" .claude/settings.json; then mv "$tmp" .claude/settings.json; info "DevPilot hooks in .claude/settings.json updated (project path, timeouts, Bash edits)"; fi
  fi
  rm -f "$tmp"
}

# Add the token-usage hook to an existing .claude/settings.json (never overwrites anything).
ensure_usage_hook() {
  [ -f .claude/settings.json ] && command -v jq >/dev/null 2>&1 || return 0
  grep -q 'usage-hook.sh' .claude/settings.json && return 0
  local tmp; tmp=$(mktemp)
  if jq '.hooks = (.hooks // {})
         | .hooks.Stop = ((.hooks.Stop // []) + [{hooks:[{type:"command",command:"bash scripts/usage-hook.sh"}]}])
         | .hooks.SessionEnd = ((.hooks.SessionEnd // []) + [{hooks:[{type:"command",command:"bash scripts/usage-hook.sh"}]}])' \
       .claude/settings.json > "$tmp" 2>/dev/null; then
    mv "$tmp" .claude/settings.json; info "Token-usage hook added to .claude/settings.json (cost per delivery: /dp-status metrics)"
  else rm -f "$tmp"; fi
}

run_update() {
  echo ""
  echo -e "${BOLD}  devpilot — update (config preserved; files your team edited are kept)${RESET}"
  echo ""
  UPDATE_MODE=1
  [ -f "$MANIFEST" ] || LEGACY=1
  rm -f "$SKIP_LOG"
  [ "$OVERWRITE_EDITED" = 1 ] || load_known

  RULE_SNIPPETS="angular.md dotnet.md python.md sqlserver.md"
  PROMPT_TEAM="ba-agent.md lead-plan.md lead-review.md frontend-agent.md dotnet-agent.md python-agent.md qa-agent.md"
  TEMPLATE_TEAM="requirements.md implementation-plan.md qa-report.md review-report.md adr.md domain-model.md bug-report.md item-brief.md"
  CMDS="dp-deliver.md dp-plan.md dp-spec.md dp-sprint.md dp-build.md dp-test.md dp-pr.md dp-release.md dp-hotfix.md dp-status.md dp-setup.md"
  AGENTS_LIST="team-lead.md team-ba.md team-frontend.md team-dotnet.md team-python.md team-qa.md review-correctness.md review-security.md review-design.md review-verifier.md"
  SCRIPTS="git-flow.sh resolve-model.sh model-profiles.sh checkpoint.sh devpilot-config.sh devpilot-lib.sh tracker.sh jira.sh azdo.sh github.sh git-host.sh version.sh close-delivery.sh open-pr.sh scope.sh scope-guard.sh test-guard.sh run-tests.sh generate-ci.sh protect-branches.sh notify.sh session-start.sh doctor.sh status.sh audit.sh changelog.sh rollback.sh metrics.sh scope-hook.sh install-git-hooks.sh deploy.sh smoke.sh setup-environments.sh db-package.sh usage-hook.sh deploy-init.sh generate-project-index.sh generate-backlog-index.sh md-to-adf.sh sync-egm.sh verify.sh rules-guard.sh reliability.sh commit-gate.sh review-metrics.sh review.sh"

  info "Refreshing .devpilot/rules..."
  refresh ".devpilot/rules.md" ".devpilot/rules.md"
  refresh ".devpilot/process.md" ".devpilot/process.md"
  refresh "docs/setup-guide.md" "docs/setup-guide.md"
  # The reliability checklist grows with the project (items whose Origin is one of its PRs):
  # install it once, never overwrite it.
  [ -f .devpilot/reliability-checklist.md ] || fetch ".devpilot/reliability-checklist.md" ".devpilot/reliability-checklist.md"
  for f in $RULE_SNIPPETS;   do refresh ".devpilot/rules/$f"        ".devpilot/rules/$f";        done
  for f in $PROMPT_TEAM;     do refresh ".devpilot/prompts/team/$f" ".devpilot/prompts/team/$f"; done
  retire .devpilot/prompts/6-env-diff.md   # v6.0: folded into the self-heal skill
  for f in $TEMPLATE_TEAM;   do refresh ".devpilot/templates/team/$f" ".devpilot/templates/team/$f"; done
  refresh ".devpilot/templates/changelog-entry.md" ".devpilot/templates/changelog-entry.md"
  refresh ".devpilot/templates/REVIEW.md" ".devpilot/templates/REVIEW.md"
  refresh ".devpilot/templates/REVIEW.md" "REVIEW.md"   # yours once edited
  mkdir -p .devpilot/templates/deploy
  for f in appservice.sh iis.sh kubernetes.sh db.sh; do refresh ".devpilot/templates/deploy/$f" ".devpilot/templates/deploy/$f"; done
  install_skills
  install_egm
  refresh ".devpilot/config/models.md" ".devpilot/config/models.md"

  info "Refreshing .claude/..."
  for f in $CMDS;       do refresh ".claude/commands/$f" ".claude/commands/$f"; done
  for f in $AGENTS_LIST; do refresh ".claude/agents/$f"  ".claude/agents/$f";  done

  info "Refreshing scripts/..."
  for f in $SCRIPTS; do refresh "scripts/$f" "scripts/$f"; chmod +x "scripts/$f" 2>/dev/null || true; done

  # Retired in the Angular + .NET consolidation — merged into the skills above.
  info "Removing retired skills, rules, and agents..."
  RETIRED="skills/get-shit-done.md skills/spec-first.md skills/compact-context.md skills/status-reporting.md
    skills/tech-debt.md skills/observability.md skills/clean-code.md skills/refactoring.md skills/version-control.md
    skills/ci-cd.md skills/release-discipline.md skills/reliability-slo.md skills/incident-postmortem.md
    skills/feature-flags.md skills/threat-modeling.md skills/secrets-management.md skills/data-privacy.md
    skills/dependency-management.md skills/cost-awareness.md skills/i18n.md skills/database-performance.md
    skills/data-migration-safety.md skills/api-design.md skills/e2e-testing.md skills/performance-review.md
    skills/performance-testing.md skills/debug-method.md skills/documentation.md
    rules/react-vue.md rules/node.md rules/go.md rules/java.md rules/postgres-mysql.md
    prompts/team/backend-agent.md"
  for f in $RETIRED; do retire ".devpilot/$f"; done
  retire .claude/agents/team-backend.md
  # Retired in the Claude-only move (OpenCode/Antigravity support + renamed commands).
  for f in ceo.md dp-config.md dp-autofix.md dp-review-fix.md dp-rollback.md; do retire ".claude/commands/$f"; done
  for f in run-command.sh run-mode.sh resolve-engine.sh ceo.sh dp-plan.sh dp-build.sh dp-sprint.sh dp-release.sh dp-status.sh dp-config.sh; do retire "scripts/$f"; done
  rm -rf .opencode
  # Retired in the multi-tracker move — replaced by tracker.sh + jira.sh / azdo.sh / github.sh.
  for f in track.sh jira-guard.sh jira-sprint.sh create-jira-ticket.sh create-jira-epic.sh update-jira-status.sh \
           update-jira-description.sh add-jira-comment.sh link-jira-issues.sh jira-describe.sh; do retire "scripts/$f"; done
  retire .devpilot/templates/team/jira-brief.md
  # Replaced by deploy.sh + smoke.sh and the generated devpilot-cd pipeline.
  for f in deploy-dev.sh deploy-sit.sh deploy-uat.sh deploy-prd.sh; do retire "scripts/$f"; done
  # Unused by any command (v5.4.2 cleanup): feature branches come from git-flow.sh; the
  # PR template carries the checklist; test generation lives in team-qa.
  for f in new-feature.sh preflight-scan.sh run-summary.sh; do retire "scripts/$f"; done
  rm -rf .devpilot/checklists
  for f in .devpilot/prompts/6-generate-tests.md .devpilot/templates/ticket.md .github/BRANCH_NAMING.md; do retire "$f"; done

  # Refetching the agent files above reset their model: frontmatter to repo
  # defaults — re-sync it from the user's project.config.md so their chosen
  # profile / wizard model assignments survive the update.
  [ -f project.config.md ] && bash scripts/model-profiles.sh sync-agents 2>/dev/null || true

  ensure_usage_hook
  ensure_hooks
  ensure_permissions
  # Refresh the git hooks (commit-msg gains the Verified: trailer check — observe mode by default).
  [ -d .git/hooks ] && { bash scripts/install-git-hooks.sh >/dev/null 2>&1 && info "Git hooks refreshed (Conventional Commits + Verified: trailer, gate: $(bash scripts/commit-gate.sh mode 2>/dev/null))"; }

  # Secrets + per-developer state stay out of git (config.sh may now hold Azure/Jira keys).
  touch .gitignore
  for entry in ".devpilot/config.sh" ".devpilot/.tracker-skip" ".devpilot/.rules-lock" ".devpilot/logs/"; do
    grep -qxF "$entry" .gitignore || echo "$entry" >> .gitignore
  done

  write_manifest
  skip_summary
  fetch_summary || true

  echo ""
  echo -e "${GREEN}  ✅ devpilot updated.${RESET}  project.config.md and .devpilot/config.sh were left untouched."
  echo ""
  exit 0
}

if [ "${1:-}" = "--update" ] || [ "${1:-}" = "update" ]; then
  # --update refreshes an existing install; without project.config.md this is not one (often the
  # parent folder of the real project) and the update would scatter a partial install here.
  if [ ! -f project.config.md ]; then
    echo "Error: no project.config.md in $PROJECT_ROOT — this is not a DevPilot project." >&2
    echo "  cd into the project (the folder with project.config.md) and re-run --update," >&2
    echo "  or run install.sh without --update for a fresh install." >&2
    exit 1
  fi
  run_update
fi

# --defaults: feed every prompt an empty answer → the recommended default wins.
# (Placed after --update dispatch; the script itself runs from disk at this point.)
if [ "$DEVPILOT_DEFAULTS" = 1 ]; then
  exec < <(yes '')
fi

# ── Banner ─────────────────────────────────────────────────────────────────────
echo ""
DEVPILOT_VERSION=""
if [ -n "$DEVPILOT_LOCAL" ] && [ -f "$DEVPILOT_LOCAL/VERSION" ]; then
  DEVPILOT_VERSION=$(cat "$DEVPILOT_LOCAL/VERSION" | tr -d '[:space:]')
else
  DEVPILOT_VERSION=$(curl -fsSL "$REPO/VERSION" 2>/dev/null | tr -d '[:space:]' || echo "2.0.0")
fi

echo ""
echo -e "${CYAN}${BOLD}╔══════════════════════════════════════════════════════════╗${RESET}"
echo -e "${CYAN}${BOLD}║${RESET}                                                          ${CYAN}${BOLD}║${RESET}"
printf  "${CYAN}${BOLD}║${RESET}  ${BOLD}%-56s${RESET}${CYAN}${BOLD}║${RESET}\n" "devpilot v${DEVPILOT_VERSION} — AI Team System"
printf  "${CYAN}${BOLD}║${RESET}  %-56s${CYAN}${BOLD}║${RESET}\n" "Plan → Build → Test → Merge → Release, on autopilot"
echo -e "${CYAN}${BOLD}║${RESET}                                                          ${CYAN}${BOLD}║${RESET}"
echo -e "${CYAN}${BOLD}╚══════════════════════════════════════════════════════════╝${RESET}"
echo ""
echo "  Project:  $PROJECT_ROOT"
if [ "$DEVPILOT_DEFAULTS" = 1 ]; then
  echo "  Mode:     non-interactive (--defaults) — every recommendation accepted"
else
  echo "  Setup:    6 short steps (~4 min) · Enter accepts the recommended default"
  echo "  Safety:   nothing is written until you confirm the summary at the end"
fi
echo ""

# ═════════════════════════════════════════════════════════════════════════════
# STEP 1 — SYSTEM SCAN
# ═════════════════════════════════════════════════════════════════════════════
section "STEP 1/6 · System scan — AI tools"

HAS_CLAUDE=false
HAS_GIT=false

command -v claude       &>/dev/null && HAS_CLAUDE=true       && echo "  ✅ claude       — Claude Code CLI"           || echo "  ❌ claude       — not found (DevPilot runs on Claude Code: https://claude.ai/code)"
command -v gh           &>/dev/null                          && echo "  ✅ gh           — GitHub CLI (PR automation)" || echo "  ⚠️  gh           — not found (only for GitHub PRs from a terminal; Azure Repos and Claude Code on the web don't need it)"
command -v git          &>/dev/null && HAS_GIT=true          && echo "  ✅ git"                                        || echo "  ❌ git          — REQUIRED"
command -v jq           &>/dev/null                          && echo "  ✅ jq"                                        || echo "  ❌ jq           — not found (needed for Jira / Azure DevOps / GitHub and PR automation)"
command -v curl         &>/dev/null                          && echo "  ✅ curl"                                      || echo "  ❌ curl         — not found (needed for Jira / Azure DevOps / GitHub)"

if [ "$HAS_GIT" = false ]; then
  echo ""
  echo "  ❌ git is required. Install git and re-run."
  exit 1
fi

if [ "$HAS_CLAUDE" = false ]; then
  warn "Claude Code CLI not found — DevPilot runs inside Claude Code (CLI, desktop, IDE, or claude.ai/code)."
  warn "Install it from https://claude.ai/code; continuing so the files are ready when you do."
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 2 — PROJECT STACK SCAN
# ═════════════════════════════════════════════════════════════════════════════
section "STEP 2/6 · Project stack scan"

DETECT_FRONTEND="none"
DETECT_BACKEND="none"
DETECT_DB="none"
DETECT_INTEGRATION="none"

if [ -f "angular.json" ] || \
   grep -q '"@angular/core"' package.json 2>/dev/null || \
   grep -q '"@nx/angular"' package.json 2>/dev/null || \
   [ -n "$(find . -maxdepth 4 -name "angular.json" 2>/dev/null)" ]; then
                                                             DETECT_FRONTEND="angular";  echo "  ✅ Angular"
elif [ -f "package.json" ]; then
  warn "package.json found but no Angular — DevPilot's frontend skills target Angular; frontend agent left off"
fi

if [ -n "$(find . -maxdepth 4 -not -path '*/node_modules/*' \( -name "*.sln" -o -name "*.slnx" -o -name "*.csproj" \) 2>/dev/null)" ]; then
  DETECT_BACKEND="dotnet"; echo "  ✅ .NET"
elif [ -f "requirements.txt" ] || [ -f "pyproject.toml" ] || \
     [ -n "$(find . -maxdepth 3 -not -path '*/node_modules/*' -not -path '*/.venv/*' \
       \( -name "requirements.txt" -o -name "pyproject.toml" \) 2>/dev/null)" ]; then
  DETECT_BACKEND="python"; echo "  ✅ Python"
elif [ -f "go.mod" ] || [ -f "pom.xml" ]; then
  warn "unsupported backend found — DevPilot's backend skills target .NET and Python; backend agent left off"
fi

# Scan deeper than the backend probe: EF Core / monorepo migrations often nest
# (e.g. apps/api/Infrastructure/Data/Migrations = depth 5). Skip build/dep noise.
if [ -n "$(find . -maxdepth 7 \
     -not -path '*/node_modules/*' -not -path '*/bin/*' -not -path '*/obj/*' -not -path '*/.git/*' \
     \( -iname "*.sql" -o -iname "*migration*" \) 2>/dev/null)" ]; then
  DETECT_DB="sqlserver"; echo "  ✅ Database migrations detected"
fi

if grep -rq -i "rabbitmq\|kafka\|servicebus\|azure.messaging\|masstransit" . \
    --include="*.json" --include="*.cs" --include="*.ts" 2>/dev/null; then
  DETECT_INTEGRATION="yes"; echo "  ✅ Integration/messaging detected"
fi

if   [ "$DETECT_FRONTEND" != "none" ] && [ "$DETECT_BACKEND" != "none" ]; then DETECTED_TYPE="fullstack"
elif [ "$DETECT_FRONTEND" != "none" ]; then DETECTED_TYPE="frontend"
elif [ "$DETECT_BACKEND" != "none" ];  then DETECTED_TYPE="backend"
else DETECTED_TYPE="fullstack"
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 3 — AGENT TEAM
# ═════════════════════════════════════════════════════════════════════════════
section "STEP 3/6 · Agent team"

AGENT_FRONTEND="false"; AGENT_BACKEND="false"; AGENT_DB="false"; AGENT_INTEGRATION="false"
[ "$DETECT_FRONTEND" != "none" ]  && AGENT_FRONTEND="true"
[ "$DETECT_BACKEND" != "none" ]   && AGENT_BACKEND="true"
[ "$DETECT_DB" != "none" ]        && AGENT_DB="true"
[ "$DETECT_INTEGRATION" = "yes" ] && AGENT_INTEGRATION="true"

echo "  Recommended:"
echo "    ✅ BA · Team Lead · QA   (always on)"
[ "$AGENT_FRONTEND" = "true" ]    && echo "    ✅ Frontend Developer"    || echo "    ⬜ Frontend Developer (not detected)"
[ "$AGENT_BACKEND" = "true" ]     && echo "    ✅ Backend Developer"     || echo "    ⬜ Backend Developer (not detected)"
[ "$AGENT_DB" = "true" ]          && echo "    ✅ DB Agent"              || echo "    ⬜ DB Agent (not detected)"
[ "$AGENT_INTEGRATION" = "true" ] && echo "    ✅ Integration Agent"     || echo "    ⬜ Integration Agent (not detected)"

echo ""
ask "  Accept recommended team? [Y/n]: "; read -r ACCEPT_TEAM
if [[ "${ACCEPT_TEAM:-Y}" =~ ^[Nn] ]]; then
  ask "  Enable Frontend agent? [y/N]: ";    read -r v; [[ "${v:-N}" =~ ^[Yy] ]] && AGENT_FRONTEND="true"    || AGENT_FRONTEND="false"
  ask "  Enable Backend agent? [y/N]: ";     read -r v; [[ "${v:-N}" =~ ^[Yy] ]] && AGENT_BACKEND="true"     || AGENT_BACKEND="false"
  ask "  Enable DB agent? [y/N]: ";          read -r v; [[ "${v:-N}" =~ ^[Yy] ]] && AGENT_DB="true"          || AGENT_DB="false"
  ask "  Enable Integration agent? [y/N]: "; read -r v; [[ "${v:-N}" =~ ^[Yy] ]] && AGENT_INTEGRATION="true" || AGENT_INTEGRATION="false"
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 4 — MODEL ASSIGNMENT (Claude: recommended tiers · one model · per-team)
# ═════════════════════════════════════════════════════════════════════════════
section "STEP 4/6 · Claude model assignment"

# NOTE: profile mappings mirror scripts/model-profiles.sh — keep them in sync.
CL_OPUS="claude-opus-5-6"; CL_SONNET="claude-sonnet-5-6"; CL_HAIKU="claude-haiku-5-5"

CL_POWER="$CL_OPUS"; CL_STANDARD="$CL_SONNET"; CL_LITE="$CL_HAIKU"
CODING_PROFILE="auto"
MODEL_MODE="recommended"

# Role models — follow the choices below.
T1_BA="$CL_SONNET"; T1_LEAD="$CL_SONNET"; T1_QA="$CL_HAIKU"
# Dev agent role models (synced into .claude/agents/*.md frontmatter in STEP 12)
T1_FE_DEV="$CL_SONNET"; T1_BE_DEV="$CL_SONNET"
# Map a Claude profile → coding tiers + orchestrator tier1 (mirrors model-profiles.sh).
claude_profile_apply() {
  case "$1" in
    balanced) CL_POWER="$CL_SONNET"; CL_STANDARD="$CL_SONNET"; CL_LITE="$CL_HAIKU"
              T1_BA="$CL_SONNET"; T1_LEAD="$CL_SONNET"; T1_QA="$CL_HAIKU" ;;
    save)     CL_POWER="$CL_SONNET"; CL_STANDARD="$CL_HAIKU"; CL_LITE="$CL_HAIKU"
              T1_BA="$CL_HAIKU"; T1_LEAD="$CL_HAIKU"; T1_QA="$CL_HAIKU" ;;
    *)        CL_POWER="$CL_OPUS"; CL_STANDARD="$CL_SONNET"; CL_LITE="$CL_HAIKU"
              T1_BA="$CL_SONNET"; T1_LEAD="$CL_SONNET"; T1_QA="$CL_HAIKU" ;;
  esac
  T1_FE_DEV="$CL_STANDARD"; T1_BE_DEV="$CL_STANDARD"
}

# Claude model menu (printed once) + per-role picker → sets PICKED_MODEL
claude_model_menu() {
  echo "    [1] Sonnet — strong all-round coder (recommended for most roles)"
  echo "    [2] Opus   — highest quality, most tokens (architecture / hard problems)"
  echo "    [3] Haiku  — fastest & cheapest (light tasks: QA, simple changes)"
  echo "    [4] other  — type a model id"
}
pick_claude_model() {
  local role="$1" def="$2" defnum=1 choice
  case "$def" in
    "$CL_OPUS")  defnum=2 ;;
    "$CL_HAIKU") defnum=3 ;;
  esac
  ask "  $role [$defnum]: "; read -r choice
  case "${choice:-$defnum}" in
    2) PICKED_MODEL="$CL_OPUS" ;;
    3) PICKED_MODEL="$CL_HAIKU" ;;
    4) ask "    Model id: "; read -r PICKED_MODEL; [ -z "$PICKED_MODEL" ] && PICKED_MODEL="$def" ;;
    *) PICKED_MODEL="$CL_SONNET" ;;
  esac
}

echo ""
echo "  How should models be assigned to the team?"
echo "    [1] recommended — task-balanced tiers: a strong model for hard work, a light"
echo "                      model for simple work — best cost ↔ quality  (recommended)"
echo "    [2] single      — ONE model for the whole team (simplest, predictable cost)"
echo "    [3] per-team    — pick a model for each role (BA, Team Lead, Frontend, Backend, QA)"
ask "  Choice [1]: "; read -r MM_CHOICE
case "${MM_CHOICE:-1}" in
  2) MODEL_MODE="single" ;;
  3) MODEL_MODE="per-team" ;;
  *) MODEL_MODE="recommended" ;;
esac
info "Model mode: $MODEL_MODE"

# ── Mode: recommended — named profile per engine family ───────────────────────
if [ "$MODEL_MODE" = "recommended" ]; then
  # Claude profile (Claude always runs orchestration, so this always applies)
  echo ""
  echo "  Claude — how should it balance power vs. tokens?"
  echo "    [1] auto      — Opus for hard work, Sonnet normal, Haiku for light tasks  (recommended)"
  echo "    [2] balanced  — Sonnet for real work, Haiku for light tasks (no Opus)"
  echo "    [3] save      — token-saving: Haiku by default, Sonnet only when complex"
  ask "  Choice [1]: "; read -r CP_CHOICE
  case "${CP_CHOICE:-1}" in
    2) CODING_PROFILE="balanced" ;;
    3) CODING_PROFILE="save" ;;
    *) CODING_PROFILE="auto" ;;
  esac
  claude_profile_apply "$CODING_PROFILE"
  info "Claude profile: $CODING_PROFILE  (per-task routing still applies)"

# ── Mode: single — one model for the whole team ────────────────────────────────
elif [ "$MODEL_MODE" = "single" ]; then
  echo ""
  echo "  One Claude model for the whole team (orchestration + all coding):"
  claude_model_menu
  pick_claude_model "Model" "$CL_SONNET"
  M="$PICKED_MODEL"
  CL_POWER="$M"; CL_STANDARD="$M"; CL_LITE="$M"
  T1_BA="$M"; T1_LEAD="$M"; T1_QA="$M"; T1_FE_DEV="$M"; T1_BE_DEV="$M"
  CODING_PROFILE="single"
  info "Claude: every role → $M"
  [ "$M" = "$CL_OPUS" ] && warn "Opus everywhere is the highest-cost choice — 'recommended' mode gives Opus only to hard tasks."


# ── Mode: per-team — a model per role ──────────────────────────────────────────
else
  echo ""
  echo "  Pick a Claude model per role:"
  echo ""
  claude_model_menu
  pick_claude_model "BA (requirements, dedup)     " "$CL_SONNET";  T1_BA="$PICKED_MODEL"
  pick_claude_model "Team Lead (plans, review)    " "$CL_SONNET"; T1_LEAD="$PICKED_MODEL"
  pick_claude_model "QA (test design, verdict)    " "$CL_HAIKU";  T1_QA="$PICKED_MODEL"
  pick_claude_model "Frontend developer (Angular) " "$CL_SONNET"; T1_FE_DEV="$PICKED_MODEL"
  pick_claude_model "Backend developer (.NET/SQL) " "$CL_SONNET"; T1_BE_DEV="$PICKED_MODEL"
  CODING_PROFILE="per-team"
  info "Per-team models: BA=$T1_BA · Lead=$T1_LEAD · QA=$T1_QA · FE=$T1_FE_DEV · BE=$T1_BE_DEV"
fi

ACTIVE_PROFILE="$CODING_PROFILE"

# ═════════════════════════════════════════════════════════════════════════════
# STEP 5 — TEAM MODELS (derived from the model assignment in STEP 4)
# ═════════════════════════════════════════════════════════════════════════════
section "STEP 5/6 · Team models — review"

# Fine-tune later: /dp-setup models.
info "BA        → $T1_BA"
info "Team Lead → $T1_LEAD"
info "QA        → $T1_QA"
info "Frontend  → $T1_FE_DEV"
info "Backend   → $T1_BE_DEV"

# ═════════════════════════════════════════════════════════════════════════════
# STEP 6 — PROJECT IDENTITY
# ═════════════════════════════════════════════════════════════════════════════
section "STEP 6/6 · Project identity & policies"

DEFAULT_NAME=$(basename "$PROJECT_ROOT")
ask "  Project name [$DEFAULT_NAME]: ";    read -r PROJECT_NAME;   [ -z "$PROJECT_NAME" ]   && PROJECT_NAME="$DEFAULT_NAME"
ask "  Ticket prefix (e.g. MSK, APP): ";   read -r TICKET_PREFIX;  [ -z "$TICKET_PREFIX" ]  && TICKET_PREFIX="KEY"

# Default base branch to develop when a develop branch exists (DEV→SIT→UAT→PRD pipeline).
DEFAULT_BASE="main"
if git show-ref --verify --quiet refs/heads/develop 2>/dev/null \
   || git ls-remote --exit-code --heads origin develop >/dev/null 2>&1; then
  DEFAULT_BASE="develop"
fi
ask "  Base branch [$DEFAULT_BASE]: ";      read -r BASE_BRANCH;    [ -z "$BASE_BRANCH" ]    && BASE_BRANCH="$DEFAULT_BASE"

echo ""
echo "  Work tracker (Epics, Stories, Bugs, sprints):"
echo "    [1] local   — no setup; items in docs/tasks/  (connect a tracker later: /dp-setup tracker)"
echo "    [2] jira    — Jira Cloud"
echo "    [3] azure   — Azure DevOps Boards"
echo "    [4] github  — GitHub Issues"
TRACKER_TYPE="local"
ask "  Choice [1]: "; read -r TRK_CHOICE
case "${TRK_CHOICE:-1}" in
  2) TRACKER_TYPE="jira" ;;
  3) TRACKER_TYPE="azure" ;;
  4) TRACKER_TYPE="github" ;;
  *) TRACKER_TYPE="local" ;;
esac
info "Tracker: $TRACKER_TYPE"

# Collect credentials NOW (skippable) so the first run works. Skipped → the first
# /dp-deliver asks once: connect now, or continue with local tracking.
JIRA_URL_IN=""; JIRA_EMAIL_IN=""; JIRA_TOKEN_IN=""
AZ_ORG_IN=""; AZ_PROJECT_IN=""; AZ_PAT_IN=""; TRK_CREDS=0
if [ "$TRACKER_TYPE" = "jira" ]; then
  echo ""
  echo "  Jira connection — Enter on the URL skips (connect later: /dp-setup tracker)"
  echo "    1. Create an API token:  https://id.atlassian.com/manage-profile/security/api-tokens"
  echo "    2. Site URL = where you open Jira, e.g. https://your-org.atlassian.net"
  echo "    3. Ticket prefix '$TICKET_PREFIX' must equal the Jira PROJECT KEY"
  echo ""
  ask "  Jira site URL [skip]: "; read -r JIRA_URL_IN
  if [ -n "$JIRA_URL_IN" ]; then
    JIRA_URL_IN="${JIRA_URL_IN%/}"
    case "$JIRA_URL_IN" in http*) : ;; *) JIRA_URL_IN="https://$JIRA_URL_IN" ;; esac
    ask "  Atlassian account email: "; read -r JIRA_EMAIL_IN
    ask "  API token (input hidden): "; read -rs JIRA_TOKEN_IN; echo ""
    [ -n "$JIRA_TOKEN_IN" ] && TRK_CREDS=1
  fi
elif [ "$TRACKER_TYPE" = "azure" ]; then
  AZ_REMOTE=$(git config --get remote.origin.url 2>/dev/null || true)
  AZ_ORG_DEFAULT=""; AZ_PROJECT_DEFAULT=""
  case "$AZ_REMOTE" in
    *dev.azure.com/*) P="${AZ_REMOTE#*dev.azure.com/}"; AZ_ORG_DEFAULT="https://dev.azure.com/${P%%/*}"; P="${P#*/}"; AZ_PROJECT_DEFAULT="${P%%/_git/*}" ;;
  esac
  echo ""
  echo "  Azure DevOps connection — Enter on the org URL skips (connect later: /dp-setup tracker)"
  echo "    1. Create a PAT: User settings → Personal access tokens"
  echo "       scopes: Work Items (Read & write) · Code (Read & write) · Build (Read)"
  echo "    2. Org URL = https://dev.azure.com/<org>   ·   Project = the Boards project name"
  echo ""
  ask "  Org URL [${AZ_ORG_DEFAULT:-skip}]: "; read -r AZ_ORG_IN; AZ_ORG_IN="${AZ_ORG_IN:-$AZ_ORG_DEFAULT}"
  if [ -n "$AZ_ORG_IN" ]; then
    AZ_ORG_IN="${AZ_ORG_IN%/}"
    ask "  Project [${AZ_PROJECT_DEFAULT}]: "; read -r AZ_PROJECT_IN; AZ_PROJECT_IN="${AZ_PROJECT_IN:-$AZ_PROJECT_DEFAULT}"
    ask "  PAT (input hidden): "; read -rs AZ_PAT_IN; echo ""
    [ -n "$AZ_PAT_IN" ] && TRK_CREDS=1
  fi
elif [ "$TRACKER_TYPE" = "github" ]; then
  info "GitHub Issues uses 'gh auth login' (or GITHUB_TOKEN) — nothing to enter now"
fi
[ "$TRACKER_TYPE" != "local" ] && [ "$TRK_CREDS" = 0 ] && [ "$TRACKER_TYPE" != "github" ] \
  && warn "No credentials entered — the first /dp-deliver offers to connect $TRACKER_TYPE or continue locally"

echo ""
echo "  Merge policy:"
echo "    [1] auto     — devpilot squash-merges the PR into $BASE_BRANCH automatically"
echo "    [2] pr-only  — devpilot opens the PR; you merge it"
MERGE_POLICY="auto"
ask "  Choice [1]: "; read -r MP_CHOICE
case "${MP_CHOICE:-1}" in
  2) MERGE_POLICY="pr-only" ;;
  *) MERGE_POLICY="auto" ;;
esac
info "Merge policy: $MERGE_POLICY"

echo ""
DOC_LANGUAGE="en"
ask "  Docs language (en, ar, fr, …) [en]: "; read -r LANG_IN; [ -n "$LANG_IN" ] && DOC_LANGUAGE="$LANG_IN"
info "Docs language: $DOC_LANGUAGE  (code stays English)"

# ═════════════════════════════════════════════════════════════════════════════
# REVIEW & CONFIRM — nothing has been written yet
# ═════════════════════════════════════════════════════════════════════════════
section "Review — your configuration"

echo ""
printf "  %-18s %s\n" "Project"        "$PROJECT_NAME  ($DETECTED_TYPE)"
printf "  %-18s %s\n" "Ticket prefix"  "$TICKET_PREFIX"
printf "  %-18s %s\n" "Base branch"    "$BASE_BRANCH"
printf "  %-18s %s\n" "Model mode"     "$MODEL_MODE  (profile: $ACTIVE_PROFILE)"
printf "  %-18s %s\n" "BA / Lead / QA" "$T1_BA · $T1_LEAD · $T1_QA"
printf "  %-18s %s\n" "Frontend / BE"  "$T1_FE_DEV · $T1_BE_DEV"
printf "  %-18s %s\n" "Tracker"        "$TRACKER_TYPE$([ "$TRK_CREDS" = 1 ] && echo ' (credentials captured)')"
# (no `case` inside $(…): macOS bash 3.2 can't parse it)
GIT_HOST_LABEL="unknown (set git_host later)"
case "$(git config --get remote.origin.url 2>/dev/null)" in
  *dev.azure.com*|*visualstudio.com*) GIT_HOST_LABEL="Azure Repos" ;;
  *github.com*)                       GIT_HOST_LABEL="GitHub" ;;
esac
printf "  %-18s %s\n" "Git host"       "$GIT_HOST_LABEL"
printf "  %-18s %s\n" "Merge policy"   "$MERGE_POLICY"
printf "  %-18s %s\n" "Docs language"  "$DOC_LANGUAGE"
AGENT_LIST="BA · Lead · QA"
[ "$AGENT_FRONTEND" = "true" ]    && AGENT_LIST="$AGENT_LIST · Frontend"
[ "$AGENT_BACKEND" = "true" ]     && AGENT_LIST="$AGENT_LIST · Backend"
[ "$AGENT_DB" = "true" ]          && AGENT_LIST="$AGENT_LIST · DB"
[ "$AGENT_INTEGRATION" = "true" ] && AGENT_LIST="$AGENT_LIST · Integration"
printf "  %-18s %s\n" "Team"           "$AGENT_LIST"
echo ""
echo "  Everything above is changeable later — /dp-setup (or edit project.config.md)."
echo ""
ask "  Install with these settings? [Y/n]: "; read -r CONFIRM_INSTALL
if [[ "${CONFIRM_INSTALL:-Y}" =~ ^[Nn] ]]; then
  echo ""
  warn "Cancelled — nothing was written. Re-run: bash install.sh"
  exit 0
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 9 — DOWNLOAD / COPY FILES
# ═════════════════════════════════════════════════════════════════════════════
section "Installing devpilot files..."

# Create directory structure
mkdir -p .devpilot/{prompts/team,templates/team,config}
mkdir -p .claude/commands .claude/agents
mkdir -p scripts
mkdir -p .github/ISSUE_TEMPLATE
mkdir -p docs/{requirements,plans,qa,reviews,adrs,domain-models,tasks}

# .devpilot — shared rules, prompts, templates
info "Installing .devpilot/..."
fetch ".devpilot/rules.md" ".devpilot/rules.md"
fetch ".devpilot/process.md" ".devpilot/process.md"
fetch "docs/setup-guide.md" "docs/setup-guide.md"
# Diff-triggered reliability checklist — grows with the project, so an existing one is kept.
[ -f .devpilot/reliability-checklist.md ] || fetch ".devpilot/reliability-checklist.md" ".devpilot/reliability-checklist.md"
# .devpilot/config.sh holds per-project credentials and is gitignored, so it is
# NEVER fetched from the repo (a remote fetch would 404 and silently skip it,
# leaving the project with no config). We generate it locally instead, pre-filled
# from the answers above. Never overwrite an existing one — it holds real secrets.
if [ -f ".devpilot/config.sh" ]; then
  info ".devpilot/config.sh exists — keeping it"
else
  # Derive GitHub org/repo from the origin remote when one is configured.
  CFG_GH_ORG="your-org"; CFG_GH_REPO="your-repo"
  REMOTE_URL=$(git config --get remote.origin.url 2>/dev/null || true)
  if [ -n "$REMOTE_URL" ]; then
    SLUG=$(printf '%s' "$REMOTE_URL" | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#; s/\.git$//')
    if [[ "$SLUG" == */* ]]; then
      CFG_GH_ORG="${SLUG%%/*}"
      CFG_GH_REPO="${SLUG##*/}"
    fi
  fi
  CFG_PREFIX=$(printf '%s' "$TICKET_PREFIX" | tr '[:upper:]' '[:lower:]')
  CFG_JIRA_KEY=$(printf '%s' "$TICKET_PREFIX" | tr '[:lower:]' '[:upper:]')
  CFG_NOW=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

  cat > .devpilot/config.sh << CFGEOF
#!/bin/bash
# =============================================================================
# PROJECT CONFIG — fill this in once per project, then keep it out of git
# (.devpilot/config.sh is gitignored by the installer). Environment variables with the
# same names override these values (CI).
#
# Update any key via CLI (recommended — no manual editing needed):
#   bash scripts/devpilot-config.sh set jira_api_token=<new-token>
#   bash scripts/devpilot-config.sh validate
# =============================================================================

# ── Jira ─────────────────────────────────────────────────────────────────────
JIRA_BASE_URL="${JIRA_URL_IN:-https://YOUR-ORG.atlassian.net}"
JIRA_EMAIL="${JIRA_EMAIL_IN:-your-email@example.com}"
JIRA_API_TOKEN='${JIRA_TOKEN_IN:-YOUR_JIRA_API_TOKEN}'
JIRA_PROJECT_KEY="$CFG_JIRA_KEY"        # e.g. MSK, APP, PRJ

# ── Azure DevOps (Boards + Repos + Pipelines) ────────────────────────────────
AZDO_ORG_URL="${AZ_ORG_IN:-https://dev.azure.com/YOUR-ORG}"
AZDO_PROJECT="${AZ_PROJECT_IN:-}"
AZDO_PAT='${AZ_PAT_IN:-}'                    # Work Items R/W · Code R/W · Build Read
AZDO_TEAM=""                           # default: "<project> Team"

# ── GitHub (Issues tracker / PRs without gh) ─────────────────────────────────
GITHUB_TOKEN=""                        # only when gh is not installed/authenticated

# ── Git / GitHub ──────────────────────────────────────────────────────────────
GITHUB_ORG="$CFG_GH_ORG"
GITHUB_REPO="$CFG_GH_REPO"
TICKET_PREFIX="$CFG_PREFIX"           # project abbreviation, used in branch names: feature/key-12-slug
                               # e.g. msk, app, prj — should match your Jira project key (lowercase)

# ── Branches ──────────────────────────────────────────────────────────────────
MAIN_BRANCH="main"
DEVELOP_BRANCH="develop"

# ── Environment URLs (update after each env is provisioned) ──────────────────
# Leave blank if an environment is not used in this project.
DEV_FRONTEND_URL=""
DEV_API_URL=""

SIT_FRONTEND_URL=""
SIT_API_URL=""

UAT_FRONTEND_URL=""
UAT_API_URL=""

PRD_FRONTEND_URL=""
PRD_API_URL=""

# ── Verify — run the change locally (scripts/verify.sh; skill: verify-change) ─
# Start commands and the URLs to wait for. Leave a pair blank if the project has no such layer.
VERIFY_FE_CMD=""                       # e.g. npm --prefix web start
VERIFY_FE_URL=""                       # e.g. http://localhost:4200
VERIFY_API_CMD=""                      # e.g. dotnet run --project src/Api --urls http://localhost:5080
VERIFY_API_HEALTH=""                   # e.g. http://localhost:5080/health
VERIFY_TIMEOUT="120"                   # seconds to wait for the services to answer

# ── Notifications (best-effort; scripts/notify.sh) ──────────────────────────
NOTIFY_WEBHOOK=""                      # Slack/Teams/Discord-compatible webhook URL
NOTIFY_EMAIL="your-email@example.com"  # used when a local 'mail' command exists
DEVPILOT_CONFIG_UPDATED_AT='$CFG_NOW'
CFGEOF
  info ".devpilot/config.sh created (gitignored) — connect a tracker anytime: /dp-setup tracker"
fi

# Per-stack rule snippets (router in rules.md tells agents which to read)
mkdir -p .devpilot/rules
for f in angular.md dotnet.md python.md sqlserver.md; do
  fetch ".devpilot/rules/$f" ".devpilot/rules/$f"
done


for f in ba-agent.md lead-plan.md lead-review.md frontend-agent.md dotnet-agent.md python-agent.md qa-agent.md; do
  fetch ".devpilot/prompts/team/$f" ".devpilot/prompts/team/$f"
done

for f in requirements.md implementation-plan.md qa-report.md review-report.md adr.md domain-model.md bug-report.md item-brief.md; do
  fetch ".devpilot/templates/team/$f" ".devpilot/templates/team/$f"
done

fetch ".devpilot/templates/changelog-entry.md" ".devpilot/templates/changelog-entry.md"
fetch ".devpilot/templates/REVIEW.md" ".devpilot/templates/REVIEW.md"

mkdir -p .devpilot/templates/deploy
for f in appservice.sh iis.sh kubernetes.sh db.sh; do
  fetch ".devpilot/templates/deploy/$f" ".devpilot/templates/deploy/$f"
done

install_skills
install_egm

fetch ".devpilot/config/models.md" ".devpilot/config/models.md"

# .claude/ — Claude Code commands + agent definitions
info "Installing .claude/..."
for f in dp-deliver.md dp-plan.md dp-spec.md dp-sprint.md dp-build.md dp-test.md dp-pr.md \
         dp-release.md dp-hotfix.md dp-status.md dp-setup.md; do
  fetch ".claude/commands/$f" ".claude/commands/$f"
done

for f in team-lead.md team-ba.md team-frontend.md team-dotnet.md team-python.md team-qa.md review-correctness.md review-security.md review-design.md review-verifier.md; do
  fetch ".claude/agents/$f" ".claude/agents/$f"
done

# SessionStart hook — install only if the user has no settings yet (never clobber).
if [ ! -f ".claude/settings.json" ]; then
  fetch ".claude/settings.json" ".claude/settings.json"
  info ".claude/settings.json created (SessionStart hook → scripts/session-start.sh)"
else
  info ".claude/settings.json exists — to enable the warm-up hook, add a SessionStart entry running: bash scripts/session-start.sh"
  ensure_usage_hook
  ensure_hooks
  ensure_permissions
fi

# CLAUDE.md — project context for Claude Code
if [ ! -f "CLAUDE.md" ]; then
  fetch "CLAUDE.md" "CLAUDE.md"
  info "CLAUDE.md created"
fi
# REVIEW.md — what a code review of this project looks for (never clobber)
if [ ! -f "REVIEW.md" ]; then
  fetch ".devpilot/templates/REVIEW.md" "REVIEW.md"
  info "REVIEW.md created — edit it: what counts as Important in this project"
fi

# scripts/
info "Installing scripts/..."
for f in git-flow.sh resolve-model.sh model-profiles.sh checkpoint.sh \
          devpilot-config.sh devpilot-lib.sh tracker.sh jira.sh azdo.sh github.sh git-host.sh version.sh close-delivery.sh \
          open-pr.sh scope.sh scope-guard.sh test-guard.sh run-tests.sh generate-ci.sh protect-branches.sh notify.sh session-start.sh \
          doctor.sh status.sh audit.sh changelog.sh rollback.sh metrics.sh scope-hook.sh install-git-hooks.sh \
          deploy.sh smoke.sh setup-environments.sh db-package.sh usage-hook.sh deploy-init.sh \
          generate-project-index.sh generate-backlog-index.sh md-to-adf.sh sync-egm.sh verify.sh rules-guard.sh reliability.sh commit-gate.sh review-metrics.sh review.sh; do
  fetch "scripts/$f" "scripts/$f"
  chmod +x "scripts/$f" 2>/dev/null || true
done

# .github/
for f in COMMIT_CONVENTION.md pull_request_template.md; do
  fetch ".github/$f" ".github/$f"
done
for f in bug_report.md feature_request.md; do
  fetch ".github/ISSUE_TEMPLATE/$f" ".github/ISSUE_TEMPLATE/$f"
done

# Misc
[ ! -f ".commitlintrc.json" ] && fetch ".commitlintrc.json" ".commitlintrc.json"
[ ! -f ".env.example" ]       && fetch ".env.example"       ".env.example"

for d in requirements plans qa reviews adrs domain-models tasks; do
  touch "docs/$d/.gitkeep"
done

# .gitignore additions — always, even in a repo with no .gitignore yet:
# .devpilot/config.sh holds tracker API keys and must never be committed.
touch .gitignore
if [ -f ".gitignore" ]; then
  for entry in ".devpilot/config.sh" ".devpilot/.tracker-skip" ".devpilot/.scope-lock" ".devpilot/.rules-lock" ".env" ".env.local" ".devpilot/logs/" "docs/index/.state" "docs/project-index.md" "docs/index/*.md"; do
    grep -qF "$entry" .gitignore || echo "$entry" >> .gitignore
  done
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 10 — WRITE project.config.md
# ═════════════════════════════════════════════════════════════════════════════
section "Writing project.config.md..."

cat > project.config.md << CONFIGEOF
# Project Configuration
# Generated by devpilot install.sh — edit with /dp-setup wizard

## Project Identity

project_name: "$PROJECT_NAME"
project_type: $DETECTED_TYPE
ticket_prefix: "$TICKET_PREFIX"
base_branch: $BASE_BRANCH

## Issue Tracker — local | jira | azure | github   (connect: /dp-setup tracker)
# when_unconfigured: ask (offer to add API keys, else continue locally) | skip (never ask)

tracker:
  type: $TRACKER_TYPE
  when_unconfigured: ask

## Git host — auto (from origin) | github | azure
git_host: auto

## Secrets — where tokens live: file (.devpilot/config.sh) | keychain | azure-keyvault
secrets:
  provider: file
  vault: ""

## Merge Policy
# auto    — devpilot squash-merges the PR into base_branch automatically
# pr-only — devpilot opens the PR and stops; a human merges it

merge_policy: $MERGE_POLICY

## Commit gate — the Verified: trailer on every commit (scripts/commit-gate.sh)
# Every commit says what proved it: Verified: verify | tests | code-review | none.
# observe — never blocks; what enforce would block is logged to .devpilot/logs/commit-gate.log (default)
# enforce — blocks a missing / invalid / none trailer unless Unverified-Reason: <why> is given
#           (escape hatch: after 2 blocks in a row on a branch, the next commit goes through, logged)
# off     — no check. COMMIT_GATE in the environment or .devpilot/config.sh overrides this.

commit_gate: observe             # off | observe | enforce

## Spec review — Elephant-Goldfish (Google's EGM, vendored in .devpilot/egm)
# Before code, the requirements doc must survive zero-context reviewer agents (/dp-spec).
# auto   — M/L Stories, plus anything touching auth, money, PII or a public API contract
# always — every Story      off — never (the DoR "spec reviewed" item is skipped)
spec_review: auto
spec_review_rounds: 2            # FIX / CONTEST rounds before a spec is BLOCKED

## Versioning — every /dp-deliver PR bumps the version (feature → minor, bug → patch)

versioning:
  bump: auto                     # auto | off

## Pricing — optional: USD per million tokens "input/output" → cost per delivery in /dp-status metrics
pricing:
  claude-opus-5-6: ""
  claude-sonnet-5-6: ""
  claude-haiku-5-5: ""

## CI runner — label for the generated GitHub workflows' runs-on
# ubuntu-latest (GitHub-hosted, counts against the plan's minutes) or a self-hosted runner label
# (free minutes; register one with scripts/runner-setup.sh). Regenerate: bash scripts/generate-ci.sh --force
ci:
  runs_on: ubuntu-latest
  e2e: auto              # auto: Playwright journeys run in CI when a playwright.config exists · off: skip them
  cd: auto               # auto: generate the devpilot-cd delivery pipeline · off: CI only (no deploy target)

## Docs Language
# Human language for BA/QA/review docs. Code & commits stay English.

language: $DOC_LANGUAGE

## Tech Stack

stack:
  frontend: $DETECT_FRONTEND
  backend: $DETECT_BACKEND
  database: $DETECT_DB
  integration: $DETECT_INTEGRATION

## Active Agents

agents:
  ba:           { enabled: true }
  team_lead:    { enabled: true }
  frontend:     { enabled: $AGENT_FRONTEND }
  backend:      { enabled: $AGENT_BACKEND }
  db:           { enabled: $AGENT_DB }
  integration:  { enabled: $AGENT_INTEGRATION }
  qa:           { enabled: true }

## Claude Models — task-balanced (DevPilot runs on Claude only)
# model_mode — recommended (profile tiers) · single (one model) · per-team (edit models.*, then sync-agents)
# Tiers are picked per task by scripts/resolve-model.sh. Change: /dp-setup models <auto|balanced|save>

model_policy:
  coding_profile: $ACTIVE_PROFILE
  model_mode: $MODEL_MODE

coding_models:
  claude:
    power:    "$CL_POWER"
    standard: "$CL_STANDARD"
    lite:     "$CL_LITE"

## Model Routing — Claude team roles (tier1 syncs to .claude/agents frontmatter
## via: bash scripts/model-profiles.sh sync-agents)

models:
  ba:
    tier1: $T1_BA

  team_lead:
    tier1: $T1_LEAD

  qa:
    tier1: $T1_QA

  frontend_dev:
    tier1: $T1_FE_DEV

  backend_dev:
    tier1: $T1_BE_DEV

## Usage limits
# A run that hits a Claude usage limit checkpoints to docs/tasks/<KEY>-checkpoint.json;
# \`/dp-deliver resume\` continues from the exact phase once the limit resets.
CONFIGEOF

info "project.config.md written"

# ═════════════════════════════════════════════════════════════════════════════
# STEP 12 — SYNC AGENT FRONTMATTER
# ═════════════════════════════════════════════════════════════════════════════
section "Syncing agent models..."

sync_model() {
  local file="$1" model="$2"
  [ -f "$file" ] && sed -i.bak "s/^model: .*/model: $model/" "$file" && rm -f "$file.bak" && info "$(basename $file) → $model"
}

sync_model ".claude/agents/team-lead.md"     "$T1_LEAD"
sync_model ".claude/agents/team-ba.md"       "$T1_BA"
sync_model ".claude/agents/team-qa.md"       "$T1_QA"
sync_model ".claude/agents/team-frontend.md" "$T1_FE_DEV"
sync_model ".claude/agents/team-dotnet.md"   "$T1_BE_DEV"
sync_model ".claude/agents/team-python.md"   "$T1_BE_DEV"

# ═════════════════════════════════════════════════════════════════════════════
# STEP 13 — GIT BRANCH SETUP
# ═════════════════════════════════════════════════════════════════════════════
section "Git branch setup..."

if git rev-parse --git-dir > /dev/null 2>&1; then
  CURRENT_BRANCH=$(git branch --show-current 2>/dev/null || echo "main")
  if [ "$BASE_BRANCH" = "develop" ] && ! git show-ref --verify --quiet refs/heads/develop; then
    info "Creating develop branch..."
    git checkout -b develop
    git push -u origin develop 2>/dev/null || warn "Could not push develop — run: git push -u origin develop"
    git checkout "$CURRENT_BRANCH"
  else
    info "Branch: $BASE_BRANCH ✅"
  fi

  # Install the Conventional-Commits commit-msg hook.
  bash scripts/install-git-hooks.sh 2>/dev/null || warn "Could not install git hooks — run: bash scripts/install-git-hooks.sh"
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 13b — CI WORKFLOW + BRANCH PROTECTION (the gate ladder, server-side)
# ═════════════════════════════════════════════════════════════════════════════
section "CI workflow & branch protection..."

CI_GENERATED=0
CI_FILE=".github/workflows/devpilot-ci.yml"
[ "$(bash scripts/git-host.sh 2>/dev/null)" = "azure" ] && CI_FILE="azure-pipelines.yml"
if [ -f "$CI_FILE" ]; then
  info "CI workflow exists — refresh anytime: bash scripts/generate-ci.sh --force"
  CI_GENERATED=1
else
  echo ""
  echo "  CI enforces the gate ladder on every PR (build → tests → test-guard → audit);"
  echo "  CD builds once and promotes DEV → SIT → UAT → PRD with approvals on UAT + PRD."
  ask "  Generate the CI + CD pipelines ($CI_FILE + CD)? [Y/n]: "; read -r CI_CHOICE
  if [[ ! "${CI_CHOICE:-Y}" =~ ^[Nn] ]]; then
    bash scripts/generate-ci.sh && CI_GENERATED=1
  else
    info "Skipped — generate later: bash scripts/generate-ci.sh"
  fi
fi

if [ "$CI_GENERATED" = 1 ] && [ "$CI_FILE" = "azure-pipelines.yml" ]; then
  bash scripts/protect-branches.sh || true
elif [ "$CI_GENERATED" = 1 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  echo ""
  echo "  Branch protection makes the check non-bypassable (no force-push, devpilot-ci"
  echo "  required$([ "$MERGE_POLICY" = "pr-only" ] && echo ', 1 review required'))."
  ask "  Protect '$BASE_BRANCH'$([ "$BASE_BRANCH" != main ] && echo " and 'main'")? [Y/n]: "; read -r BP_CHOICE
  if [[ ! "${BP_CHOICE:-Y}" =~ ^[Nn] ]]; then
    bash scripts/protect-branches.sh || true
  else
    info "Skipped — protect later: bash scripts/protect-branches.sh"
  fi
else
  [ "$CI_GENERATED" = 1 ] && info "Branch protection needs gh authenticated — later: gh auth login && bash scripts/protect-branches.sh"
fi

if [ "$CI_GENERATED" = 1 ]; then
  echo ""
  echo "  Deployment environments dev · sit · uat · prd (approvals on uat + prd) for the CD pipeline."
  ask "  Create them now? [Y/n]: "; read -r ENV_CHOICE
  if [[ ! "${ENV_CHOICE:-Y}" =~ ^[Nn] ]]; then bash scripts/setup-environments.sh || true
  else info "Skipped — later: bash scripts/setup-environments.sh  (or /dp-setup pipelines)"; fi
  info "Tell the pipeline how to deploy: deploy/deploy.sh, or a DEPLOY_HOOK secret per environment (/dp-setup pipelines)"
fi

# ═════════════════════════════════════════════════════════════════════════════
# STEP 14 — TRACKER VALIDATION (live, only when credentials were captured)
# ═════════════════════════════════════════════════════════════════════════════
if [ "$TRK_CREDS" = 1 ]; then
  section "Validating the $TRACKER_TYPE connection..."
  # Re-installs keep an existing config.sh — tracker.sh setup writes the captured values into it.
  if [ "$TRACKER_TYPE" = "jira" ]; then
    SETUP_ARGS=("jira_base_url=$JIRA_URL_IN" "jira_email=$JIRA_EMAIL_IN" "jira_api_token=$JIRA_TOKEN_IN")
  else
    SETUP_ARGS=("azdo_org_url=$AZ_ORG_IN" "azdo_project=$AZ_PROJECT_IN" "azdo_pat=$AZ_PAT_IN")
  fi
  if bash scripts/tracker.sh setup "$TRACKER_TYPE" "${SETUP_ARGS[@]}"; then
    info "$TRACKER_TYPE connection OK"
    echo "  A live self-test creates a test Epic, Story and sprint, walks them to Done, then deletes them."
    ask "  Run it now? [Y/n]: "; read -r ST_CHOICE
    [[ ! "${ST_CHOICE:-Y}" =~ ^[Nn] ]] && { bash scripts/tracker.sh selftest || warn "Self-test found problems — see above (/dp-setup tracker test to re-run)"; }
  else
    warn "$TRACKER_TYPE validation FAILED — fix it anytime with /dp-setup tracker"
  fi
fi

# ═════════════════════════════════════════════════════════════════════════════
# DONE
# ═════════════════════════════════════════════════════════════════════════════
echo ""
echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo -e "${BOLD}  ✅  devpilot v${DEVPILOT_VERSION} installed${RESET}"
echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo ""
echo "  Project:        $PROJECT_NAME ($DETECTED_TYPE)"
echo "  Base branch:    $BASE_BRANCH"
echo "  Models:         Claude · $MODEL_MODE ($ACTIVE_PROFILE)"
echo ""
echo "  Installed:"
echo "    .claude/commands/    — slash commands for Claude Code"
echo "    .claude/agents/      — agent definitions"
echo "    .claude/skills/      — DevPilot skills (auto-loaded by Claude Code)"
echo "    CLAUDE.md            — project context (Claude Code)"
echo "    .devpilot/           — rules, prompts, templates"
echo "    scripts/             — tracker (Jira · Azure DevOps · GitHub · local), PRs, versioning, deploy"
echo "    project.config.md    — team + Claude model config"
echo ""
echo "  ── Next steps ──────────────────────────────────────────"
echo ""
STEP_N=1
if [ "$TRACKER_TYPE" != "local" ] && [ "$TRK_CREDS" = 0 ] && [ "$TRACKER_TYPE" != "github" ]; then
echo "  $STEP_N. Connect $TRACKER_TYPE (or let the first /dp-deliver ask):  /dp-setup tracker"
echo ""
STEP_N=$((STEP_N + 1))
elif [ "$TRACKER_TYPE" = "github" ]; then
echo "  $STEP_N. Authenticate GitHub for Issues + PRs:  gh auth login   (or set GITHUB_TOKEN)"
echo ""
STEP_N=$((STEP_N + 1))
fi
echo "  $STEP_N. Verify the install:    /dp-status health    (or: bash scripts/doctor.sh)"
STEP_N=$((STEP_N + 1))
echo "  $STEP_N. Commit the setup:      git add -A && git commit -m \"chore: install devpilot\""
STEP_N=$((STEP_N + 1))
echo "  $STEP_N. Optional (deploys):    edit .devpilot/config.sh → DEV/SIT/UAT/PRD URLs + pipeline secrets"
STEP_N=$((STEP_N + 1))
echo "  $STEP_N. Optional (alerts):     set NOTIFY_WEBHOOK in .devpilot/config.sh → pinged on sprint DONE / QA BLOCKED"
echo ""
echo "  Full walkthrough + recommendations: docs/setup-guide.md"
echo ""
echo "  ── Start working ───────────────────────────────────────"
echo ""

echo "  In Claude Code (CLI, desktop, IDE, or claude.ai/code):"
echo "    /dp-deliver \"your feature or bug\"        — requirement → merged into $BASE_BRANCH"
echo "    /dp-deliver \"…\" --to sit                 — …and cut the SIT release"
echo "    /dp-plan → /dp-sprint → /dp-build → /dp-pr   — the same flow, one role at a time"
echo ""

echo "  ── Change config anytime ───────────────────────────────"
echo ""
echo "    /dp-setup fix          — doctor finds missing/invalid config, fixes interactively"
echo "    /dp-setup wizard       — re-run the configuration wizard"
echo "    /dp-setup tracker      — connect Jira / Azure DevOps / GitHub Issues (or stay local)"
echo "    /dp-setup models       — switch Claude model profile (auto | balanced | save)"
echo "    Edit project.config.md directly"
echo ""

# Record what was installed, so a later --update can tell the team's edits from DevPilot's files.
write_manifest

# Surface any skipped files last, so an incomplete install can't slip by unnoticed.
fetch_summary || true
