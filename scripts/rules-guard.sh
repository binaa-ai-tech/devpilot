#!/usr/bin/env bash
# =============================================================================
# rules-guard.sh — keep the checks that judge a change out of that change's reach.
#
# The rules, skills, review prompts, gate scripts and CI workflows decide whether a
# change is good. A change that edits them is grading itself, so:
#   - a review reads them from the base branch, never from the working tree (show)
#   - a diff that touches them is called out for human review (touched)
#   - during /dp-build and /dp-deliver the PreToolUse hook blocks edits to them (lock)
#
#   rules-guard.sh list                       the protected path patterns
#   rules-guard.sh match <path>               exit 0 when <path> is protected
#   rules-guard.sh touched [base] [--head R]  protected files this branch (or ref R, not checked out)
#                                             changed; exit 1 when any · 2 when it could not compare
#   rules-guard.sh show <path> [base]         <path> as it is on origin/<base> — the trusted copy
#   rules-guard.sh lock <KEY…> [--tooling]    build guard on for the current branch
#   rules-guard.sh unlock                     build guard off
#   rules-guard.sh guard <path>               hook check: exit 2 + reason when the edit is blocked
#   rules-guard.sh guard-cmd <command>        same check for a shell command that writes a protected file
#   rules-guard.sh status                     is a build guard active?
#
# guard-cmd reads the common ways to write a file from a shell (redirects, tee, sed -i, cp, mv, rm,
# git checkout …). It is a speed bump, not a sandbox: `touched` compares the finished diff at the
# review and merge gates, so an edit that slips past it still needs a human.
#
# --tooling: the Story itself targets DevPilot tooling ("Tooling: yes" in its item brief) —
# edits are allowed, and the review still flags them (touched).
# Patterns are bash globs, so "*" also crosses "/". Extra project paths: one glob per line
# in .devpilot/protected-paths (read from the base branch when it exists there).
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT" || exit 1
LOCK=".devpilot/.rules-lock"
EXTRA=".devpilot/protected-paths"
BANNER="⚠️ This change edits the checks that judge it — human review required."

PROTECTED=".claude/skills/*
.claude/commands/*
.claude/agents/*
.claude/rules/*
.claude/hooks/*
.claude/settings.json
.claude/settings.local.json
.mcp.json
.devpilot/rules/*
.devpilot/rules.md
.devpilot/process.md
.devpilot/reliability-checklist.md
.devpilot/prompts/*
.devpilot/templates/*
.devpilot/egm/*
.devpilot/protected-paths
.devpilot/keep-local
.gitattributes
*/.gitattributes
.npmrc
*/.npmrc
.yarnrc
*/.yarnrc
.yarnrc.yml
*/.yarnrc.yml
CLAUDE.md
*/CLAUDE.md
CLAUDE.local.md
REVIEW.md
project.config.md
scripts/audit.sh
scripts/azdo.sh
scripts/changelog.sh
scripts/checkpoint.sh
scripts/close-delivery.sh
scripts/commit-gate.sh
scripts/db-package.sh
scripts/deploy-init.sh
scripts/deploy.sh
scripts/devpilot-config.sh
scripts/devpilot-lib.sh
scripts/doctor.sh
scripts/generate-backlog-index.sh
scripts/generate-ci.sh
scripts/generate-project-index.sh
scripts/git-flow.sh
scripts/git-host.sh
scripts/github.sh
scripts/install-git-hooks.sh
scripts/jira.sh
scripts/md-to-adf.sh
scripts/metrics.sh
scripts/model-profiles.sh
scripts/notify.sh
scripts/open-pr.sh
scripts/protect-branches.sh
scripts/reliability.sh
scripts/resolve-model.sh
scripts/review-metrics.sh
scripts/review.sh
scripts/rollback.sh
scripts/rules-guard.sh
scripts/run-tests.sh
scripts/scope-guard.sh
scripts/scope-hook.sh
scripts/scope.sh
scripts/session-start.sh
scripts/setup-environments.sh
scripts/smoke.sh
scripts/status.sh
scripts/sync-egm.sh
scripts/test-guard.exempt
scripts/test-guard.sh
scripts/tracker.sh
scripts/update-org.sh
scripts/usage-hook.sh
scripts/verify.sh
scripts/version.sh
.github/workflows/*
.github/actions/*
.github/CODEOWNERS
azure-pipelines*.yml"

# Called out for a human like the rest, but a build may edit them: each entry is part of ordinary work
# (a DTO that needs no test, a registry setting) and the lock would leave no honest way forward.
OPEN="scripts/test-guard.exempt
.gitattributes
*/.gitattributes
.npmrc
*/.npmrc
.yarnrc
*/.yarnrc
.yarnrc.yml
*/.yarnrc.yml"

# Names as they are, not "\303\251"-quoted, and a rename as delete + add: both ends count.
names() { git -c core.quotePath=false diff --no-renames --name-only "$@" 2>/dev/null; }

base_branch() {
  local b; b=$(grep '^base_branch:' project.config.md 2>/dev/null | head -1 | sed 's/base_branch:[[:space:]]*//' | tr -d '"' | awk '{print $1}')
  printf '%s' "${b:-develop}"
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

# base_ref [base] → origin/<base> when it exists, else <base>, else empty
base_ref() {
  local b="${1:-$(base_branch)}"
  if git rev-parse --verify --quiet "origin/$b" >/dev/null 2>&1; then printf 'origin/%s' "$b"
  elif git rev-parse --verify --quiet "$b" >/dev/null 2>&1; then printf '%s' "$b"; fi
}

patterns() {
  local ref
  printf '%s\n' "$PROTECTED"
  ref=$(base_ref)
  if [ -n "$ref" ] && git cat-file -e "$ref:$EXTRA" 2>/dev/null; then git show "$ref:$EXTRA" 2>/dev/null
  elif [ -f "$EXTRA" ]; then cat "$EXTRA"; fi | sed 's/[[:space:]]*#.*//; s/[[:space:]]*$//' | grep -v '^$' || true
}

# rel <path> → repo-relative (hooks pass absolute paths)
rel() {
  local p="$1" d
  case "$p" in
    "$ROOT"/*) : ;;
    /*) d=$(cd "$(dirname "$p")" 2>/dev/null && pwd -P) && p="$d/$(basename "$p")" ;;   # symlinked checkout (/var → /private/var)
  esac
  case "$p" in "$ROOT"/*) p="${p#"$ROOT"/}" ;; esac
  printf '%s' "${p#./}"
}

is_protected() {
  local f g; f=$(rel "$1")
  case "$f" in /*) return 1 ;; esac   # outside this repository
  while IFS= read -r g; do
    [ -z "$g" ] && continue
    # shellcheck disable=SC2053  # unquoted on purpose: the entry is a glob
    [[ "$f" == $g ]] && return 0
  done <<EOF
$(patterns)
EOF
  return 1
}

# may_edit <path> → 0 when the build guard lets a protected path through
may_edit() {
  local f g; f=$(rel "$1")
  while IFS= read -r g; do
    # shellcheck disable=SC2053  # unquoted on purpose: the entry is a glob
    [[ "$f" == $g ]] && return 0
  done <<EOF
$OPEN
EOF
  return 1
}

# holds_protected <dir> → 0 when a protected path lives under <dir>
holds_protected() {
  local d g; d=$(rel "$1"); d="${d%/\*}"; d="${d%/}"
  case "$d" in ''|.|\*) return 1 ;; esac
  while IFS= read -r g; do case "$g" in \*/*) : ;; "$d"/*) return 0 ;; esac; done <<EOF
$(patterns)
EOF
  return 1
}

lock_field() { [ -f "$LOCK" ] && sed -n "s/^$1=//p" "$LOCK" | head -1; }

lock_active() {
  [ -f "$LOCK" ] || return 1
  [ "$(lock_field branch)" = "$(git branch --show-current 2>/dev/null)" ]
}

block() {
  echo "rules-guard: '$(rel "$1")' is one of the checks that judge this change — blocked while building $(lock_field keys)." >&2
  echo "  A build may not edit its own rules, skills, gate scripts or CI workflows." >&2
  echo "  Story really about DevPilot tooling? Put 'Tooling: yes' in its brief, then: bash scripts/rules-guard.sh lock $(lock_field keys) --tooling" >&2
  echo "  Build finished or abandoned? bash scripts/rules-guard.sh unlock" >&2
  exit 2
}

# shell_words <command> → the command without here-document bodies, and with quoted text kept as one
# word, so a commit message that mentions "; rm CLAUDE.md" is not read as a command.
shell_words() {
  local keep=0
  grep -qE '(^|[^A-Za-z0-9_])((ba|z|da)?sh[[:space:]]+-[a-z]*c|eval)[[:space:]]' <<< "$1" && keep=1
  printf '%s\n' "$1" | awk -v keep="$keep" -v sq="'" '
    here != "" { t = $0; sub(/^\t+/, "", t); if (t == here) here = ""; next }
    { line = $0
      if (match(line, /<<-?[[:space:]]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*/) && line !~ /<<</) {
        here = substr(line, RSTART, RLENGTH); sub(/^<<-?[[:space:]]*["\047\\]?/, "", here)
        if (line ~ /(^|[^A-Za-z0-9_])(ba|z|da)?sh[[:space:]]*<</) here = ""
      }
      out = ""
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (c == "\\" && q != sq) { out = out substr(line, i + 1, 1); i++; continue }
        if (c == "#" && q == "" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;]/)) break
        if (q == "" && (c == "\"" || c == sq)) { q = c; continue }
        if (q != "" && c == q) { q = ""; continue }
        if (q != "" && !keep && c ~ /[;|&()<> \t]/) c = "_"
        out = out c
      }
      printf "%s%s", out, (q != "" && !keep ? "_" : "\n") }'
}

# write_targets <command> → the files a shell command writes, one per line (best effort).
# "D <path>": removed or moved away, so a folder counts for everything in it. "W <path>": written.
write_targets() {
  shell_words "$1" | sed -E 's/[0-9&]*>>?\|?/ > /g; s/> *&[0-9]//g' | tr ';|&()' '\n\n\n\n\n' | awk '
    { n = 0; prev = ""
      for (i = 1; i <= NF; i++) {
        if (prev == ">") print "W " $i
        else if ($i != ">") w[++n] = $i
        prev = $i
      }
      i = 1
      while (i <= n && (w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w[i] ~ /^(sudo|env|command|time|do|then|else|xargs)$/)) i++
      c = w[i]; sub(/.*\//, "", c); all = ""
      if (c ~ /^(rm|unlink)$/) all = "D "
      else if (c ~ /^(tee|truncate|ln|dd|patch)$/) all = "W "
      else if (c ~ /^(sed|perl|ruby)$/) { for (j = i + 1; j <= n; j++) if (w[j] ~ /^(-[A-Za-z]*i|--in-place)/) all = "W " }
      else if (c == "git" && w[i+1] ~ /^(checkout|restore|rm)$/) all = "D "
      else if (c ~ /^(cp|install|rsync|mv)$/ || (c == "git" && w[i+1] == "mv")) {
        moved = (c == "mv" || c == "git"); if (c == "git") i++
        d = w[n]; print "W " d; sub(/\/$/, "", d)
        for (j = i + 1; j < n; j++) if (w[j] !~ /^-/) {
          if (moved) print "D " w[j]
          t = w[j]; sub(/\/$/, "", t); sub(/.*\//, "", t); print "W " d "/" t
        }
      }
      if (all != "") for (j = i + 1; j <= n; j++) { t = w[j]; sub(/^of=/, "", t); if (t !~ /^-/) print all t }
    }'
}

CMD="${1:-}"; [ $# -gt 0 ] && shift
case "$CMD" in
  list)
    patterns ;;

  match)
    [ -n "${1:-}" ] || { echo "Usage: rules-guard.sh match <path>" >&2; exit 2; }
    is_protected "$1" ;;

  touched)
    B=""; HEAD_REF=""
    while [ $# -gt 0 ]; do
      case "$1" in --head) HEAD_REF="${2:-}"; [ -n "$HEAD_REF" ] || { echo "❌ --head needs a ref" >&2; exit 2; }; shift 2 ;; *) B="$1"; shift ;; esac
    done
    base_or_die "$B"
    REF=$(base_ref "$B"); TIP="${HEAD_REF:-HEAD}"
    # No comparison is not a clean comparison.
    if [ -z "$REF" ] || ! git merge-base "$REF" "$TIP" >/dev/null 2>&1; then
      echo "❌ rules-guard: cannot compare $TIP with '${B:-$(base_branch)}' — fetch both with their history (git fetch --unshallow origin). Treat this change as one for human review." >&2
      exit 2
    fi
    CHANGED=$( { names "$REF...$TIP"
                 [ -n "$HEAD_REF" ] || { names HEAD; git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null; }
               } | sort -u | grep -v '^$' || true)
    HITS=""
    while IFS= read -r f; do
      [ -z "$f" ] && continue
      # git still quotes a name with a quote, backslash or control character in it: nothing honest needs one
      case "$f" in '"'*) HITS="${HITS}  - $f (unusual file name)
"; continue ;; esac
      is_protected "$f" && HITS="${HITS}  - $f
"
    done <<EOF
$CHANGED
EOF
    if [ -z "$HITS" ]; then echo "✅ rules-guard: no rule, skill, gate script or workflow changed (vs $REF)"; exit 0; fi
    echo "$BANNER"
    echo "Changed checks (vs $REF) — review them against the base copy (rules-guard.sh show <path>):"
    printf '%s' "$HITS"
    exit 1 ;;

  show)
    P="${1:-}"; [ -n "$P" ] || { echo "Usage: rules-guard.sh show <path> [base]" >&2; exit 2; }
    base_or_die "${2:-}"; P=$(rel "$P"); REF=$(base_ref "${2:-}")
    [ -n "$REF" ] || { echo "❌ rules-guard: base branch '${2:-$(base_branch)}' not found — fetch it: git fetch origin" >&2; exit 2; }
    if git cat-file -e "$REF:$P" 2>/dev/null; then git show "$REF:$P"
    else
      echo "❌ rules-guard: $P does not exist on $REF — it is new on this branch, so it is not yet a trusted rule" >&2
      exit 1
    fi ;;

  lock)
    KEYS=""; TOOLING="no"
    while [ $# -gt 0 ]; do
      case "$1" in --tooling) TOOLING="yes" ;; *) KEYS="${KEYS:+$KEYS }$1" ;; esac
      shift
    done
    [ -n "$KEYS" ] || { echo "Usage: rules-guard.sh lock <KEY…> [--tooling]" >&2; exit 2; }
    mkdir -p .devpilot
    printf 'branch=%s\nkeys=%s\ntooling=%s\n' "$(git branch --show-current 2>/dev/null)" "$KEYS" "$TOOLING" > "$LOCK"
    if [ "$TOOLING" = "yes" ]; then echo "✅ rules-guard: build guard on for $KEYS — tooling Story, rule edits allowed (the review will flag them)"
    else echo "✅ rules-guard: build guard on for $KEYS — edits to rules, skills, gate scripts and workflows are blocked"; fi ;;

  unlock)
    rm -f "$LOCK"; echo "✅ rules-guard: build guard off" ;;

  guard)
    [ -n "${1:-}" ] || exit 0
    lock_active || exit 0
    [ "$(lock_field tooling)" = "yes" ] && exit 0
    is_protected "$1" || exit 0
    may_edit "$1" && exit 0
    block "$1" ;;

  guard-cmd)
    [ -n "${1:-}" ] || exit 0
    lock_active || exit 0
    [ "$(lock_field tooling)" = "yes" ] && exit 0
    while read -r how t; do
      [ -n "$t" ] || continue
      is_protected "$t" && ! may_edit "$t" && block "$t"
      [ "$how" = D ] && holds_protected "$t" && block "$t"
    done <<EOF
$(write_targets "$1")
EOF
    exit 0 ;;

  status)
    if lock_active; then echo "build guard ON — branch $(lock_field branch) · keys $(lock_field keys) · tooling $(lock_field tooling)"
    elif [ -f "$LOCK" ]; then echo "build guard idle — lock belongs to branch $(lock_field branch) (remove: rules-guard.sh unlock)"
    else echo "build guard off"; fi ;;

  *)
    sed -n '10,19p' "$0" | sed 's/^# \{0,3\}//'; exit 2 ;;
esac
