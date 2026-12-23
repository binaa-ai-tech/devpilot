#!/usr/bin/env bash
# =============================================================================
# tests/run.sh — devpilot script test suite (no external deps, plain bash).
#   bash tests/run.sh
# Exit non-zero if any assertion fails.
# =============================================================================
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0

ok() { echo "  ✅ $1"; PASS=$((PASS + 1)); }
no() { echo "  ❌ $1"; FAIL=$((FAIL + 1)); }
assert_eq()       { if [ "$1" = "$2" ]; then ok "$3"; else no "$3 (got '$1', want '$2')"; fi; }
# Pure-bash substring test: `printf big | grep -q` dies of SIGPIPE under pipefail
# when the match is early in a large haystack (grep exits first → printf killed → 141).
assert_contains() { if [[ "$1" == *"$2"* ]]; then ok "$3"; else no "$3 (missing '$2')"; fi; }
assert_code()     { if [ "$1" = "$2" ]; then ok "$3"; else no "$3 (exit $1, want $2)"; fi; }

# A throwaway git repo with the scripts + a minimal config.
sandbox() {
  local d; d=$(mktemp -d)
  git -C "$d" init -q
  git -C "$d" config user.email t@t.t; git -C "$d" config user.name t
  mkdir -p "$d/scripts" "$d/docs/tasks"
  cp "$REPO"/scripts/*.sh "$d/scripts/"
  cat > "$d/project.config.md" <<'EOF'
base_branch: develop
tracker:
  type: local
merge_policy: auto
stack:
  frontend: angular
  backend: dotnet
EOF
  echo "$d"
}

echo "== tracker.sh — local backend + not-configured flow =="
D=$(sandbox)
OUT=$(cd "$D" && bash scripts/tracker.sh check); RC=$?
assert_code "$RC" "3" "local tracker, never chosen → check asks (rc 3)"
assert_contains "$OUT" "tracker.sh setup azure" "check explains how to connect Azure DevOps"
( cd "$D" && bash scripts/tracker.sh skip 2>/dev/null )
assert_code "$(cd "$D" && bash scripts/tracker.sh check >/dev/null; echo $?)" "0" "after skip → check passes (no more asking)"
( cd "$D" && bash scripts/tracker.sh use jira 2>/dev/null; rm -f .devpilot/.tracker-skip )
OUT=$(cd "$D" && bash scripts/tracker.sh check); RC=$?
assert_code "$RC" "2" "jira selected without credentials → rc 2"
assert_contains "$OUT" "jira_api_token" "rc 2 names the missing Jira values"
assert_eq "$(cd "$D" && bash scripts/tracker.sh type)" "local" "unconfigured jira degrades to local, never crashes"
( cd "$D" && bash scripts/tracker.sh skip 2>/dev/null )
OUT=$(cd "$D" && bash scripts/tracker.sh check); RC=$?
assert_code "$RC" "0" "skip on an unconfigured jira → continue locally"
assert_contains "$OUT" "STATE=skipped" "check reports the skipped state"
( cd "$D" && printf 'base_branch: develop\ntracker:\n  type: azure\n  when_unconfigured: skip\n' > project.config.md; rm -f .devpilot/.tracker-skip )
assert_code "$(cd "$D" && bash scripts/tracker.sh check >/dev/null; echo $?)" "0" "when_unconfigured: skip never asks"
( cd "$D" && bash scripts/tracker.sh use local 2>/dev/null )
E=$(cd "$D" && bash scripts/tracker.sh new Epic "CSV export for reports" "goal" 2>/dev/null)
K1=$(cd "$D" && bash scripts/tracker.sh new Story "Export orders report as CSV" "AC1" "$E" 2>/dev/null)
K2=$(cd "$D" && bash scripts/tracker.sh new Story "Download invoice as PDF" "AC" "$E" 2>/dev/null)
assert_eq "$E $K1 $K2" "LOCAL-1 LOCAL-2 LOCAL-3" "local keys are sequential and branch-friendly"
# With a ticket_prefix the local keys carry it (and keep counting past existing files of that prefix).
( cd "$D" && printf 'ticket_prefix: "Msk"\nbase_branch: develop\ntracker:\n  type: local\n' > project.config.md && printf '# MSK-7 — old\n- Type: Task\n- Status: Done\n' > docs/tasks/MSK-7.md )
P1=$(cd "$D" && bash scripts/tracker.sh new Bug "Prefixed key" "body" 2>/dev/null)
assert_eq "$P1" "MSK-8" "local keys use project.config.md ticket_prefix (upper-cased) and continue the sequence"
( cd "$D" && printf 'ticket_prefix: "KEY"\nbase_branch: develop\ntracker:\n  type: local\n' > project.config.md )
assert_eq "$(cd "$D" && bash scripts/tracker.sh new Task "Placeholder prefix" "body" 2>/dev/null)" "LOCAL-4" "the installer placeholder KEY still yields LOCAL keys"
( cd "$D" && rm -f docs/tasks/MSK-7.md docs/tasks/MSK-8.md docs/tasks/LOCAL-4.md && printf 'base_branch: develop\ntracker:\n  type: local\n' > project.config.md )
OUT=$(cd "$D" && bash scripts/tracker.sh search "export the orders report to a csv file")
assert_eq "$(printf '%s\n' "$OUT" | head -1 | cut -f2)" "$K1" "search ranks the closest existing item first"
assert_eq "$(printf '%s\n' "$OUT" | grep -c "$K2")" "0" "search leaves unrelated items out"
OUT=$(cd "$D" && bash scripts/tracker.sh show "$E")
assert_contains "$OUT" "Children:" "show lists child items"
assert_contains "$OUT" "$K2" "show includes every existing child task"
SP=$(cd "$D" && bash scripts/tracker.sh sprint create "Deliver CSV" 2>/dev/null)
( cd "$D" && bash scripts/tracker.sh sprint assign "$SP" "$K1" "$K2" 2>/dev/null )
assert_eq "$(cd "$D" && bash scripts/tracker.sh sprint active)" "$SP" "the new sprint is active"
OUT=$(cd "$D" && bash scripts/tracker.sh sprint close "$SP"); RC=$?
assert_code "$RC" "4" "sprint with open items stays open (rc 4)"
( cd "$D" && bash scripts/tracker.sh close "$K1" "$K2" 2>/dev/null && bash scripts/tracker.sh close-parent "$E" 2>/dev/null )
assert_contains "$(cat "$D/docs/tasks/$E.md")" "Status: Done" "Epic closes once all its children are Done"
assert_eq "$(cd "$D" && bash scripts/tracker.sh sprint close "$SP")" "closed" "empty sprint closes"
( cd "$D" && bash scripts/tracker.sh comment "$K1" "started" 2>/dev/null )
assert_contains "$(cat "$D/docs/tasks/$K1.md")" "started" "comment logged to the item file"
( cd "$D" && bash scripts/generate-backlog-index.sh >/dev/null )
assert_contains "$(cat "$D/docs/backlog/index.md")" "| $K1 | Story | Done | $E |" "backlog index built from any tracker"
assert_code "$(cd "$D" && bash scripts/tracker.sh assert-key "" 2>/dev/null; echo $?)" "1" "assert-key fails with no key"
for K in MSK-12 ADO-345 GH-7 LOCAL-3; do
  assert_code "$(cd "$D" && bash scripts/tracker.sh assert-key "$K" 2>/dev/null; echo $?)" "0" "assert-key accepts $K"
done
assert_code "$(cd "$D" && bash scripts/tracker.sh hotfix-gate bug P1 2>/dev/null; echo $?)" "1" "hotfix-gate blocks a P1 bug"
assert_code "$(cd "$D" && bash scripts/tracker.sh hotfix-gate bug P3 2>/dev/null; echo $?)" "0" "hotfix-gate lets a P3 bug through"
rm -rf "$D"

echo "== version.sh =="
D=$(sandbox)
( cd "$D" && printf '{\n  "name": "web",\n  "version": "1.2.3",\n  "dependencies": { "x": "1.0.0" }\n}\n' > package.json \
  && mkdir -p api && printf '<Project><PropertyGroup>\n    <Version>1.2.3</Version>\n</PropertyGroup></Project>\n' > api/Api.csproj \
  && git add -A && git commit -qm base && git branch -M develop )
assert_eq "$(cd "$D" && bash scripts/version.sh current)" "1.2.3" "reads the current version"
assert_eq "$(cd "$D" && bash scripts/version.sh level bug)" "patch" "bug → patch"
assert_eq "$(cd "$D" && bash scripts/version.sh level bug feature)" "minor" "any feature → minor"
assert_eq "$(cd "$D" && bash scripts/version.sh bump minor --ref develop 2>/dev/null)" "1.3.0" "bump computes from the base ref"
assert_eq "$(cd "$D" && bash scripts/version.sh bump minor --ref develop 2>/dev/null)" "1.3.0" "re-bumping against the same base is idempotent"
assert_contains "$(cat "$D/api/Api.csproj")" "<Version>1.3.0</Version>" ".NET project version updated"
assert_contains "$(cat "$D/package.json")" '"version": "1.3.0"' "Angular package.json version updated"
assert_contains "$(cat "$D/package.json")" '"x": "1.0.0"' "dependency versions untouched"
E2=$(mktemp -d); git -C "$E2" init -q
assert_eq "$(cd "$E2" && bash "$REPO/scripts/version.sh" bump patch 2>/dev/null)" "0.0.1" "no version anywhere → 0.0.1 in a new VERSION file"
rm -rf "$D" "$E2"

echo "== backends over REST (mocked curl) =="
MOCKBIN=$(mktemp -d); cp "$REPO/tests/mock-curl.sh" "$MOCKBIN/curl"; chmod +x "$MOCKBIN/curl"
D=$(sandbox); export MOCK_LOG="$D/mock.log"
mkdir -p "$D/.devpilot"
cat > "$D/.devpilot/config.sh" <<'EOF'
JIRA_BASE_URL="https://acme.atlassian.net"
JIRA_EMAIL="dev@acme.io"
JIRA_API_TOKEN='tok'
JIRA_PROJECT_KEY="MSK"
AZDO_ORG_URL="https://dev.azure.com/acme"
AZDO_PROJECT="Shop"
AZDO_PAT='pat'
GITHUB_TOKEN="ghtok"
GITHUB_ORG="acme"
GITHUB_REPO="shop"
EOF
T() { ( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/tracker.sh "$@" ); }
# Jira
( cd "$D" && bash scripts/tracker.sh use jira 2>/dev/null )
assert_code "$(T check >/dev/null; echo $?)" "0" "jira with credentials → ready"
assert_eq "$(T new Story "Export CSV" "AC" MSK-1 2>/dev/null)" "MSK-101" "jira: new Story returns its key"
assert_contains "$(grep 'rest/api/3/issue' "$MOCK_LOG" | head -1)" '"parent":{"key":"MSK-1"}' "jira: Story created under its Epic"
assert_contains "$(T search "export orders csv")" "MSK-7" "jira: search goes through /search/jql"
: > "$MOCK_LOG"; T status MSK-7 "Done" 2>/dev/null
assert_contains "$(cat "$MOCK_LOG")" '"id":"31"' "jira: Done picks the transition into the done category"
assert_code "$(T sprint close 42 >/dev/null 2>&1; echo $?)" "4" "jira: sprint with open issues is not closed"
# Azure DevOps
( cd "$D" && bash scripts/tracker.sh use azure 2>/dev/null ); : > "$MOCK_LOG"
assert_eq "$(T new Story "Export CSV" "## AC\n- one" ADO-9 2>/dev/null)" "ADO-345" "azure: new Story returns ADO-<id>"
L=$(cat "$MOCK_LOG")
assert_contains "$L" 'workitems/$User%20Story' "azure: story type auto-detected (User Story)"
assert_contains "$L" 'System.LinkTypes.Hierarchy-Reverse' "azure: Story linked to its parent Epic"
: > "$MOCK_LOG"; T status ADO-345 "Done" 2>/dev/null
assert_contains "$(cat "$MOCK_LOG")" '"value":"Closed"' "azure: Done maps to the process's Completed state"
: > "$MOCK_LOG"; SP=$(T sprint create "S1" 2>/dev/null)
assert_eq "$SP" "S1" "azure: sprint = iteration"
assert_contains "$(cat "$MOCK_LOG")" "teamsettings/iterations" "azure: iteration added to the team"
assert_eq "$(T sprint close S1 2>/dev/null)" "closed" "azure: empty iteration closes"
assert_eq "$(MOCK_WIQL='{"workItems":[{"id":1}]}' T sprint close S1 2>/dev/null)" "open:1" "azure: iteration with open items stays open"
assert_eq "$(T ref ADO-345)" "AB#345" "azure: commit ref links Boards (AB#)"
# GitHub via token (no gh)
( cd "$D" && bash scripts/tracker.sh use github 2>/dev/null ); : > "$MOCK_LOG"
GHK=$( cd "$D" && PATH="$MOCKBIN:/usr/bin:/bin" bash scripts/tracker.sh new Story "Export CSV" "AC" GH-3 2>/dev/null )
assert_eq "$GHK" "GH-12" "github: new issue via REST token when gh is absent"
assert_contains "$(cat "$MOCK_LOG")" "sub_issues" "github: Story attached to its parent as a sub-issue"
assert_eq "$( cd "$D" && PATH="$MOCKBIN:/usr/bin:/bin" bash scripts/tracker.sh sprint create "S1" 2>/dev/null )" "3" "github: sprint = milestone"
# Setup writes secrets + switches tracker + tests live
( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/tracker.sh setup azure azdo_pat=newpat >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "0" "setup stores credentials and pings"
assert_contains "$(cat "$D/.devpilot/config.sh")" "AZDO_PAT='newpat'" "setup writes the PAT to the gitignored config"
assert_eq "$(cd "$D" && bash scripts/tracker.sh configured)" "azure" "setup switches tracker.type"
# Env vars win over the file (CI)
: > "$MOCK_LOG"; ( cd "$D" && AZDO_PAT=envpat PATH="$MOCKBIN:$PATH" bash scripts/tracker.sh ping >/dev/null 2>&1 )
assert_contains "$(cat "$MOCK_LOG")" "_apis/projects/Shop" "azure ping hits the project"
rm -rf "$D"

INSTALL=$(cat "$REPO/install.sh")
echo "== secrets: env overrides file, never committed =="
D=$(sandbox); mkdir -p "$D/.devpilot"; printf "AZDO_PAT='filepat'\nJIRA_API_TOKEN='YOUR_JIRA_API_TOKEN'\n" > "$D/.devpilot/config.sh"
assert_eq "$(cd "$D" && bash -c '. scripts/devpilot-lib.sh; dp_load_secrets; echo "$AZDO_PAT"')" "filepat" "secret read from .devpilot/config.sh"
assert_eq "$(cd "$D" && AZDO_PAT=envpat bash -c '. scripts/devpilot-lib.sh; dp_load_secrets; echo "$AZDO_PAT"')" "envpat" "environment variable wins over the file (CI)"
assert_eq "$(cd "$D" && bash -c '. scripts/devpilot-lib.sh; dp_load_secrets; echo "[$JIRA_API_TOKEN]"')" "[]" "installer placeholders count as not configured"
assert_contains "$INSTALL" '# .devpilot/config.sh holds tracker API keys and must never be committed.
touch .gitignore' "installer creates .gitignore so config.sh is never committed"
assert_contains "$(sed -n '/^run_update() {/,/^}/p' "$REPO/install.sh")" '".devpilot/.tracker-skip"' "--update keeps secrets + skip marker ignored"
rm -rf "$D"

echo "== git host + PRs =="
D=$(sandbox); export MOCK_LOG="$D/mock.log"; mkdir -p "$D/.devpilot"
printf 'AZDO_PAT=%s\n' "'pat'" > "$D/.devpilot/config.sh"
for R in "https://dev.azure.com/acme/Shop/_git/web:azure" "git@ssh.dev.azure.com:v3/acme/Shop/web:azure" \
         "https://acme.visualstudio.com/Shop/_git/web:azure" "git@github.com:acme/shop.git:github"; do
  ( cd "$D" && git remote remove origin 2>/dev/null; git remote add origin "${R%:*}" )
  assert_eq "$(cd "$D" && bash scripts/git-host.sh)" "${R##*:}" "git host from ${R%:*}"
done
( cd "$D" && git remote set-url origin "https://dev.azure.com/acme/My%20Shop/_git/web" && printf '.devpilot/\nmock.log*\n*.bak\n' > .gitignore && git add -A && git commit -qm base && git branch -M develop && git checkout -q -b feature/ado-345-csv )
settle() { ( cd "$D" && git add -A && git commit -qm cfg && git branch -f develop ); }   # config edits are the base's, not the change's
: > "$MOCK_LOG"
OUT=$( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "[v1.3.0] CSV export (AB#345)" "body" --items "ADO-345" 2>/dev/null ); RC=$?
assert_code "$RC" "0" "azure: PR created and auto-completed → rc 0"
assert_contains "$OUT" "/My%20Shop/_git/web/pullrequest/77" "azure: prints the PR URL"
L=$(cat "$MOCK_LOG")
assert_contains "$L" '"workItemRefs":[{"id":"345"}]' "azure: PR links the work items"
assert_contains "$L" '"mergeStrategy":"squash"' "azure: auto-complete squashes"
assert_contains "$L" '"deleteSourceBranch":true' "azure: source branch deleted on merge"
( cd "$D" && sed -i.bak 's/^merge_policy:.*/merge_policy: pr-only/' project.config.md; rm -f "$MOCK_LOG.merged" ); settle
( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "3" "pr-only: PR opened, never merged"
assert_contains "$(cat "$MOCK_LOG")" '00000000-0000-0000-0000-000000000000' "…and an auto-complete from before is switched off"
( cd "$D" && sed -i.bak 's/^merge_policy:.*/merge_policy: auto/' project.config.md && rm -f "$MOCK_LOG.merged" ); settle
( cd "$D" && echo '# weaker' >> scripts/audit.sh && git commit -qam "chore: gate" ); : > "$MOCK_LOG"
ERR=$( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" 2>&1 >/dev/null ); RC=$?
assert_code "$RC" "3" "a PR that edits a gate script is opened, never merged"
assert_contains "$ERR" "scripts/audit.sh" "…and says which check it edits"
assert_eq "$(grep -c mergeStrategy "$MOCK_LOG")" "0" "…auto-complete is not armed"
assert_contains "$(cat "$MOCK_LOG")" '00000000-0000-0000-0000-000000000000' "…and one from an earlier run is switched off"
( cd "$D" && printf '#!/bin/sh\nexit 0\n' > scripts/rules-guard.sh && git commit -qam "chore: guard" ); : > "$MOCK_LOG"
( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" >/dev/null 2>&1 ); assert_code "$?" "3" "…also when the branch disarmed its own guard"
( cd "$D" && git reset -q --hard HEAD~1 && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" --merge-commit >/dev/null 2>&1 ); assert_code "$?" "3" "--merge-commit skips the check for release branches only"
( cd "$D" && git checkout -q -b hotfix/x && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" --merge-commit >/dev/null 2>&1 ); assert_code "$?" "3" "…a hotfix that edits a gate script waits for a person too"
( cd "$D" && git checkout -q feature/ado-345-csv && git branch -qD hotfix/x && printf '#!/bin/sh\nexit 0\n' > scripts/rules-guard.sh && git commit -qam "chore: guard" && git branch -m develop away ); : > "$MOCK_LOG"
ERR=$( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" 2>&1 >/dev/null ); assert_code "$?" "3" "no base branch in this clone → nothing is merged"
assert_contains "$ERR" "cannot compare with develop" "…and says why"; ( cd "$D" && git branch -m away develop && git reset -q --hard HEAD~1 )
( cd "$D" && git reset -q --hard HEAD~1 )
# Safety: no build-validation policy → never auto-complete (CI would be skipped)
( cd "$D" && sed -i.bak 's/^merge_policy:.*/merge_policy: auto/' project.config.md; rm -f "$MOCK_LOG.merged" ); settle
OUT=$( cd "$D" && MOCK_NO_POLICY=1 PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh pr-complete 77 2>/dev/null ); RC=$?
assert_code "$RC" "3" "azure: unprotected target branch → PR not auto-completed"
assert_eq "$OUT" "unprotected" "azure: reports the missing build policy"
OUT=$( cd "$D" && MOCK_NO_POLICY=1 AZDO_ALLOW_UNPROTECTED=1 PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh pr-complete 77 2>/dev/null ); RC=$?
assert_code "$RC" "0" "azure: AZDO_ALLOW_UNPROTECTED=1 is the explicit opt-out"
rm -f "$MOCK_LOG.merged"; : > "$MOCK_LOG"
OUT=$( cd "$D" && MOCK_HEAD=0123abc PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" 2>&1 ); assert_code "$?" "3" "azure: a commit pushed after the review is not merged"
assert_contains "$OUT" "the PR is at 0123abc" "…and says so"; assert_eq "$(grep -c mergeStrategy "$MOCK_LOG")" "0" "…auto-complete is not armed either"
assert_contains "$(cat "$MOCK_LOG")" '"autoCompleteSetBy":{"id":"00000000-0000-0000-0000-000000000000"}' "…and one that was armed before is switched off"
rm -f "$MOCK_LOG.merged"; : > "$MOCK_LOG"
OUT=$( cd "$D" && MOCK_HEAD_AFTER=0123abc PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" 2>&1 ); assert_code "$?" "3" "azure: a push while auto-complete waits stops it"
assert_contains "$(cat "$MOCK_LOG")" '00000000-0000-0000-0000-000000000000' "…by switching it off"
again() { rm -f "$MOCK_LOG.merged"; : > "$MOCK_LOG"; OUT=$( cd "$D" && env "$@" PATH="$MOCKBIN:$PATH" bash scripts/open-pr.sh develop "t" "b" 2>&1 ); }
again MOCK_HEAD_AFTER=0123abc MOCK_NO_DISARM=1; assert_contains "$OUT" "could not be switched off" "…and when that fails, a person is told to do it"
again MOCK_HEAD_AFTER=0123abc MOCK_ST_AFTER=completed; assert_contains "$OUT" "not at the reviewed" "azure: a merge at another commit is reported"
again MOCK_CONFLICT=1; assert_code "$?" "1" "azure: conflicts are an error"
assert_contains "$(cat "$MOCK_LOG")" '00000000-0000-0000-0000-000000000000' "…and the commit that solves them does not merge by itself"
# Branch policies + environments
: > "$MOCK_LOG"
( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh protect develop --reviewers 1 --build 55 >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "0" "azure: branch policies applied"
L=$(cat "$MOCK_LOG")
assert_contains "$L" '"buildDefinitionId":55' "azure policy: devpilot-ci build validation required"
assert_contains "$L" '"allowSquash":true,"allowNoFastForward":true' "azure policy: develop takes squash (features) + merge commits (back-merges)"
assert_contains "$L" 'c6a1889d-b943-4856-b76f-9e46bb6b0df2' "azure policy: review comments must be resolved"
assert_contains "$L" '"minimumApproverCount":1' "azure policy: 1 reviewer under pr-only"
: > "$MOCK_LOG"; ( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh protect main >/dev/null 2>&1 )
assert_contains "$(cat "$MOCK_LOG")" '"allowSquash":false,"allowNoFastForward":true' "azure policy: main takes merge commits only (release/hotfix PRs)"
: > "$MOCK_LOG"
OUT=$( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh env-setup prd --approval 2>/dev/null )
assert_contains "$OUT" "approval by you (the PAT owner)" "azure: prd environment gets an approval check (default approver: PAT owner)"
assert_contains "$(cat "$MOCK_LOG")" '"approvers":[{"id":"me-1"}]' "azure: approver is the PAT owner"
assert_eq "$( cd "$D" && PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh pipeline-ensure devpilot-cd azure-pipelines-cd.yml 2>/dev/null )" "55" "azure: CD pipeline created once"
: > "$MOCK_LOG"
OUT=$( cd "$D" && DEVPILOT_APPROVERS="ana@corp.com, [Shop]\Release Managers, nobody@x" PATH="$MOCKBIN:$PATH" bash scripts/azdo.sh env-setup uat --approval 2>&1 )
assert_contains "$(cat "$MOCK_LOG")" '"approvers":[{"id":"id-ana40corpcom"},{"id":"id-5hop55elease20anagers"}]' "azure: several approvers (people + a group) on the approval check"
assert_contains "$OUT" "approver 'nobody@x' not found" "azure: unknown approver is reported, not silently dropped"
rm -rf "$D" "$MOCKBIN"; unset MOCK_LOG

echo "== tracker selftest (live check, local backend) =="
D=$(sandbox)
OUT=$(cd "$D" && bash scripts/tracker.sh selftest 2>&1); RC=$?
assert_code "$RC" "0" "selftest passes end to end on a working tracker"
assert_contains "$OUT" "Epic closes with its last Story" "selftest checks Epic auto-close"
assert_contains "$OUT" "close the sprint" "selftest checks sprint close"
assert_eq "$(ls "$D/docs/tasks" 2>/dev/null | wc -l | tr -d ' ')" "0" "selftest cleans up after itself"
rm -rf "$D"

echo "== CD: deploy.sh / smoke.sh / pipelines =="
MOCKBIN=$(mktemp -d); cp "$REPO/tests/mock-curl.sh" "$MOCKBIN/curl"; chmod +x "$MOCKBIN/curl"
D=$(sandbox); mkdir -p "$D/out"; echo 3.1.0 > "$D/out/VERSION"
OUT=$(cd "$D" && bash scripts/deploy.sh sit out 2>&1); RC=$?
assert_code "$RC" "1" "deploy with no target fails loudly (never a fake success)"
assert_contains "$OUT" "DEPLOY_HOOK" "deploy explains how to add a target"
assert_code "$(cd "$D" && CI='' TF_BUILD='' bash scripts/deploy.sh prd out >/dev/null 2>&1; echo $?)" "1" "production from a terminal needs CONFIRM=1"
OUT=$(cd "$D" && DEPLOY_HOOK_SIT=https://hooks.example/sit PATH="$MOCKBIN:$PATH" bash scripts/deploy.sh sit out 2>&1); RC=$?
assert_code "$RC" "0" "deploy via webhook"
assert_contains "$OUT" "v3.1.0 live on SIT" "deploys the version stamped in the artifact"
OUT=$(cd "$D" && DEPLOY_HOOK='$(DEPLOY_HOOK_UAT)' bash scripts/deploy.sh uat out 2>&1); RC=$?
assert_code "$RC" "1" "an undefined Azure \$(VAR) is treated as no hook"
mkdir -p "$D/deploy"; printf 'echo "custom $1 $2 $3"\n' > "$D/deploy/deploy.sh"
OUT=$(cd "$D" && bash scripts/deploy.sh uat out 2>&1)
assert_contains "$OUT" "custom uat out 3.1.0" "project deploy/deploy.sh receives env, artifact, version"
OUT=$(cd "$D" && SIT_API_URL=https://health.example PATH="$MOCKBIN:$PATH" bash scripts/smoke.sh sit); RC=$?
assert_code "$RC" "0" "smoke passes on a healthy API"
OUT=$(cd "$D" && MOCK_CODE=503 SMOKE_RETRIES=1 SIT_API_URL=https://health.example PATH="$MOCKBIN:$PATH" bash scripts/smoke.sh sit); RC=$?
assert_code "$RC" "1" "smoke fails on an unhealthy API"
( cd "$D" && mkdir -p web api/Migrations && printf '{}' > web/angular.json && touch web/package.json \
  && printf '<Project Sdk="Microsoft.NET.Sdk.Web"/>' > api/Api.csproj && bash scripts/generate-ci.sh >/dev/null 2>&1 )
CD="$(cat "$D/.github/workflows/devpilot-cd.yml" 2>/dev/null)"
assert_contains "$CD" "upload-artifact" "GitHub CD builds once and uploads the artifact"
assert_contains "$CD" "bash scripts/deploy.sh prd out" "GitHub CD promotes the same artifact to prd"
assert_contains "$CD" "name: prd" "prd runs in the approval-gated environment"
assert_contains "$CD" "needs.uat.result == 'success'" "prd only after UAT on release branches"
assert_contains "$(grep -A3 '^  uat:' <<< "$CD")" "refs/heads/hotfix/" "a hotfix goes through UAT (GitHub)"
assert_eq "$(grep -A3 '^  prd:' <<< "$CD" | grep -c "needs.sit.result")" "0" "…and never reaches prd on SIT alone (GitHub)"
assert_contains "$CD" "bash scripts/db-package.sh out/db" "CD ships the database package (migrations + rollback)"
assert_contains "$CD" "workflow_dispatch" "manual run on a tag = redeploy / rollback"
( cd "$D" && git remote add origin https://dev.azure.com/a/P/_git/r && bash scripts/generate-ci.sh >/dev/null 2>&1 )
AZCD="$(cat "$D/azure-pipelines-cd.yml" 2>/dev/null)"
assert_contains "$AZCD" "stage: PRD" "Azure CD has a PRD stage"
assert_contains "$AZCD" "environment: prd" "Azure PRD uses the approval-gated environment"
assert_contains "$(grep -A3 'stage: UAT' <<< "$AZCD")" "refs/heads/hotfix/" "a hotfix goes through UAT (Azure)"
assert_eq "$(grep -A3 'stage: PRD' <<< "$AZCD" | grep -c "dependencies.SIT.result")" "0" "…and never reaches prd on SIT alone (Azure)"
assert_contains "$AZCD" "download: current" "Azure stages deploy the one published artifact"
if python3 -c "import yaml" 2>/dev/null; then
  for F in .github/workflows/devpilot-ci.yml .github/workflows/devpilot-cd.yml azure-pipelines.yml azure-pipelines-cd.yml; do
    assert_code "$(python3 -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" "$D/$F" 2>/dev/null; echo $?)" "0" "$F is valid YAML"
  done
fi
assert_contains "$(cat "$REPO/.claude/commands/dp-release.md")" "devpilot-cd" "dp-release drives the CD pipeline"
assert_contains "$(cat "$REPO/.claude/commands/dp-setup.md")" "## pipelines" "dp-setup sets up pipelines"
for F in deploy-dev deploy-sit deploy-uat deploy-prd; do
  assert_eq "$([ -e "$REPO/scripts/$F.sh" ] && echo present || echo gone)" "gone" "$F.sh placeholder retired"
done
rm -rf "$D" "$MOCKBIN"

echo "== db-package.sh (fake dotnet) =="
D=$(sandbox); FK=$(mktemp -d)
cat > "$FK/dotnet" <<'EOF'
#!/usr/bin/env bash
echo "dotnet $*" >> "$FAKE_LOG"; o=""; while [ $# -gt 0 ]; do [ "$1" = "--output" ] && o="$2"; shift; done
[ -n "$o" ] && echo "-- sql" > "$o"; exit 0
EOF
chmod +x "$FK/dotnet"; export FAKE_LOG="$D/dotnet.log"
( cd "$D" && mkdir -p src/Infra/Migrations && touch src/Infra/Infra.csproj src/Infra/Migrations/20260101000000_Init.cs \
    src/Infra/Migrations/20260101000000_Init.Designer.cs src/Infra/Migrations/AppDbContextModelSnapshot.cs \
  && echo 1.0.0 > VERSION && git add -A && git commit -qm "feat: init" && git tag v1.0.0 \
  && touch src/Infra/Migrations/20260301000000_AddCsv.cs && echo 1.1.0 > VERSION && git add -A && git commit -qm "feat: csv" )
OUT=$(cd "$D" && PATH="$FK:$PATH" bash scripts/db-package.sh out/db --project src/Infra/Infra.csproj 2>&1)
assert_contains "$OUT" "1 new migration(s) since v1.0.0" "db package diffs migrations against the previous release"
assert_contains "$(cat "$D/out/db/migrations.txt")" "20260301000000_AddCsv" "migrations.txt lists this release's migrations"
assert_contains "$(cat "$FAKE_LOG")" "migrations script --idempotent" "idempotent migrations.sql"
assert_contains "$(cat "$FAKE_LOG")" "migrations script 20260301000000_AddCsv 20260101000000_Init" "rollback.sql goes back to the previous release (Designer/snapshot ignored)"
( cd "$D" && git tag v1.1.0 && rm -rf out ); OUT=$(cd "$D" && echo 1.2.0 > VERSION && git commit -qam "fix: x" && PATH="$FK:$PATH" bash scripts/db-package.sh out/db 2>&1)
assert_contains "$OUT" "rollback: none" "no schema change → no rollback script"
unset FAKE_LOG; rm -rf "$D" "$FK"

echo "== usage-hook.sh + metrics (cost per delivery) =="
D=$(sandbox); TR="$D/t.jsonl"; mkdir -p "$D/t/subagents"
for _ in 1 2 3; do echo '{"type":"assistant","message":{"id":"m1","model":"claude-sonnet-5-6","usage":{"input_tokens":100,"output_tokens":1000000,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' >> "$TR"; done
echo '{"type":"user","message":{"content":"hi"}}' >> "$TR"
echo '{"type":"assistant","message":{"id":"s1","model":"claude-haiku-5-5","usage":{"input_tokens":5,"output_tokens":7}}}' > "$D/t/subagents/agent-1.jsonl"
( cd "$D" && git commit -q --allow-empty -m base && git checkout -q -b feature/ado-345-csv \
  && printf '{"session_id":"s-1","transcript_path":"%s","hook_event_name":"SessionEnd","cwd":"%s"}' "$TR" "$D" | bash scripts/usage-hook.sh )
U="$D/.devpilot/logs/usage/s-1.json"
assert_eq "$(jq -r .key "$U" 2>/dev/null)" "ADO-345" "usage attributed to the branch's work item"
assert_eq "$(jq -r '.models[] | select(.model=="claude-sonnet-5-6") | .output' "$U" 2>/dev/null)" "1000000" "a message repeated in the transcript is counted once"
assert_eq "$(jq -r '.models[] | select(.model|startswith("claude-haiku")) | .output' "$U" 2>/dev/null)" "7" "subagent usage included"
printf 'pricing:\n  claude-sonnet-5-6: "3/15"\n' >> "$D/project.config.md"
assert_contains "$(cd "$D" && bash scripts/metrics.sh usage)" '$15.00' "metrics prices output tokens per model"
assert_contains "$(cat "$REPO/.claude/settings.json")" "usage-hook.sh" "usage hook registered (Stop + SessionEnd)"
rm -rf "$D"

echo "== secrets provider (keychain: macOS security · Linux secret-tool — both faked) =="
D=$(sandbox); FK=$(mktemp -d); cp "$REPO/tests/fake-secret-tool.sh" "$FK/secret-tool"; chmod +x "$FK/secret-tool"; export FAKE_STORE="$D/store"
# macOS ships /usr/bin/security, which the keychain provider prefers: shadow it so the test never
# touches a real login keychain (and passes on a runner service with no unlocked keychain).
[ "$(uname)" = Darwin ] && { cp "$REPO/tests/fake-security.sh" "$FK/security"; chmod +x "$FK/security"; }
printf 'tracker:\n  type: local\nsecrets:\n  provider: keychain\n' > "$D/project.config.md"
( cd "$D" && PATH="$FK:/usr/bin:/bin" bash scripts/tracker.sh setup azure azdo_org_url=https://dev.azure.com/a azdo_project=P azdo_pat=s3cret >/dev/null 2>&1 )
assert_eq "$(grep -c s3cret "$D/.devpilot/config.sh" 2>/dev/null)" "0" "PAT is not written to config.sh"
assert_contains "$(cat "$D/.devpilot/config.sh")" "AZDO_ORG_URL" "non-secret values still go to config.sh"
assert_eq "$(cd "$D" && PATH="$FK:/usr/bin:/bin" bash -c '. scripts/devpilot-lib.sh; dp_load_secrets; echo "$AZDO_PAT"')" "s3cret" "PAT read back from the keychain"
assert_eq "$(cd "$D" && AZDO_PAT=env PATH="$FK:/usr/bin:/bin" bash -c '. scripts/devpilot-lib.sh; dp_load_secrets; echo "$AZDO_PAT"')" "env" "environment still wins over the keychain"
unset FAKE_STORE; rm -rf "$D" "$FK"

echo "== layer tasks: Jira sub-tasks under a Story (mocked) =="
MOCKBIN=$(mktemp -d); cp "$REPO/tests/mock-curl.sh" "$MOCKBIN/curl"; chmod +x "$MOCKBIN/curl"
D=$(sandbox); export MOCK_LOG="$D/mock.log"; mkdir -p "$D/.devpilot"
printf 'JIRA_BASE_URL="https://acme.atlassian.net"\nJIRA_EMAIL="d@a.io"\nJIRA_API_TOKEN=t\nJIRA_PROJECT_KEY="MSK"\n' > "$D/.devpilot/config.sh"
( cd "$D" && bash scripts/tracker.sh use jira 2>/dev/null && PATH="$MOCKBIN:$PATH" bash scripts/tracker.sh breakdown MSK-7 backend,frontend "CSV" >/dev/null 2>&1 )
assert_contains "$(cat "$MOCK_LOG")" '"issuetype":{"name":"Subtask"}' "Jira layer tasks are sub-tasks of the Story"
assert_contains "$(cat "$MOCK_LOG")" '"summary":"[FE]CSV"' "one [FE] task (summary spaces stripped by the mock log)"
unset MOCK_LOG; rm -rf "$D" "$MOCKBIN"

echo "== release/hotfix finish through PRs (fake gh doing real merges) =="
W=$(mktemp -d); FG=$(mktemp -d); cp "$REPO/tests/fake-gh.sh" "$FG/gh"; chmod +x "$FG/gh"; export FAKE_GH_DIR="$W/gh"
git init -q --bare "$W/origin.git"; git clone -q "$W/origin.git" "$W/app" 2>/dev/null
(
  cd "$W/app" || exit 1
  git config user.email t@t; git config user.name t
  mkdir scripts && cp "$REPO"/scripts/*.sh scripts/
  printf 'base_branch: develop\ngit_host: github\nmerge_policy: auto\n' > project.config.md
  echo 1.4.0 > VERSION && git add -A && git commit -qm "chore: init" && git branch -M main && git push -q origin main 2>/dev/null
  git checkout -q -b develop && echo 1.5.0 > VERSION && git commit -qam "feat: x" && git push -q origin develop 2>/dev/null
  PATH="$FG:$PATH" bash scripts/git-flow.sh release-start >/dev/null 2>&1
  echo polish > r.txt && git add r.txt && git commit -qm "fix: polish"
) >/dev/null 2>&1
RC=$(cd "$W/app" && FAKE_GH_BLOCK=1 PATH="$FG:$PATH" bash scripts/git-flow.sh release-finish 1.5.0 >/dev/null 2>&1; echo $?)
assert_code "$RC" "3" "release-finish stops while the PR into main is not merged (no direct push)"
assert_eq "$(git -C "$W/origin.git" rev-parse -q --verify refs/tags/v1.5.0 >/dev/null && echo tagged || echo none)" "none" "nothing tagged before main has the release"
RC=$(cd "$W/app" && PATH="$FG:$PATH" bash scripts/git-flow.sh release-finish 1.5.0 >/dev/null 2>&1; echo $?)
assert_code "$RC" "0" "re-running release-finish completes once the PR can merge"
assert_eq "$(git -C "$W/origin.git" rev-parse "v1.5.0^{commit}")" "$(git -C "$W/origin.git" rev-parse main)" "tag v1.5.0 is main's merge commit"
assert_eq "$(git -C "$W/origin.git" log -1 --format=%s main)" "Merge pull request #1 from release/1.5.0" "release merged into main with a merge commit"
assert_eq "$(git -C "$W/origin.git" log -1 --format=%s develop)" "Merge pull request #2 from release/1.5.0" "release merged back into develop through a PR"
assert_eq "$(git -C "$W/origin.git" branch --list 'release/*' | wc -l | tr -d ' ')" "0" "release branch deleted"
( cd "$W/app" && git checkout -q main 2>/dev/null && git pull -q origin main 2>/dev/null \
  && PATH="$FG:$PATH" bash scripts/git-flow.sh hotfix-start MSK-9 login-fix >/dev/null 2>&1 \
  && echo hot > h.txt && echo 1.5.1 > VERSION && git add -A && git commit -qm "fix: login" ) >/dev/null 2>&1
RC=$(cd "$W/app" && PATH="$FG:$PATH" bash scripts/git-flow.sh hotfix-finish 1.5.1 >/dev/null 2>&1; echo $?)
assert_code "$RC" "0" "hotfix-finish goes through PRs too"
assert_eq "$(git -C "$W/origin.git" log -1 --format=%s "v1.5.1^{commit}")" "fix: login" "hotfix tagged at its own tip, the commit that was deployed"
git -C "$W/origin.git" merge-base --is-ancestor v1.5.1 main; assert_code "$?" "0" "…and main contains it"
assert_contains "$(git -C "$W/origin.git" log -1 --format=%s develop)" "hotfix/msk-9-login-fix" "hotfix merged back into develop"
# A hotfix ships what is live plus the fix: it starts at the deployed tag even when main is ahead of it.
( cd "$W/app" && git checkout -q main && git pull -q origin main && echo unreleased > notlive.txt && git add -A \
  && git commit -qm "feat: merged, not deployed" && git push -q origin main ) >/dev/null 2>&1
( cd "$W/app" && bash scripts/git-flow.sh hotfix-start MSK-10 second >/dev/null 2>&1 )
assert_eq "$(git -C "$W/app" rev-parse HEAD)" "$(git -C "$W/app" rev-parse 'v1.5.1^{commit}')" "hotfix-start branches from the newest tag, not from main"
[ ! -e "$W/app/notlive.txt" ] && ok "…so work that is not in production stays out of the hotfix" || no "…so work that is not in production stays out of the hotfix"
( cd "$W/app" && bash scripts/git-flow.sh hotfix-start MSK-11 rolled-back v1.5.0 >/dev/null 2>&1 )
assert_eq "$(git -C "$W/app" rev-parse HEAD)" "$(git -C "$W/app" rev-parse 'v1.5.0^{commit}')" "hotfix-start takes the live tag after a rollback"
( cd "$W/app" && bash scripts/git-flow.sh hotfix-start MSK-12 typo v9.9.9 >/dev/null 2>&1 ); assert_code "$?" "1" "hotfix-start refuses a tag that does not exist"
assert_contains "$(git -C "$W/app" branch --show-current)" "msk-11" "…and stays on the current branch"
# after a rollback main still holds the release that was pulled: the hotfix tag must not
( cd "$W/app" && echo hot2 > h2.txt && git add -A && git commit -qm "fix: rolled-back" ) >/dev/null 2>&1
( cd "$W/app" && git push -q origin HEAD:refs/heads/feature/late && git checkout -q -b feature/late && echo l > late.txt && git add -A && git commit -qm late && git push -q origin feature/late && git reset -q --hard HEAD~1 \
  && PATH="$FG:$PATH" bash scripts/open-pr.sh develop "t" "b" >/dev/null 2>"$W/err" ); assert_code "$?" "3" "github: a commit pushed after the review is not merged"
assert_contains "$(cat "$W/err")" "this checkout is at" "…and says why"; [ -s "$W/gh/disarmed" ] && ok "…a waiting auto-merge is switched off" || no "…a waiting auto-merge is switched off"
( cd "$W/app" && rm -f "$W/gh/disarmed" && git checkout -q -b feature/gate origin/develop && echo '# weaker' >> scripts/audit.sh && git commit -qam "chore: gate" && PATH="$FG:$PATH" bash scripts/open-pr.sh develop "t" "b" >/dev/null 2>&1 ); assert_code "$?" "3" "github: a PR that edits a gate waits for a person"
[ -s "$W/gh/disarmed" ] && ok "…and an auto-merge from an earlier run is switched off" || no "…and an auto-merge from an earlier run is switched off"
NOGH=$(mktemp -d); printf '#!/bin/sh\nexit 1\n' > "$NOGH/gh"; chmod +x "$NOGH/gh"
OUT=$( cd "$W/app" && PATH="$NOGH:$PATH" bash scripts/open-pr.sh develop "t" "b" 2>&1 ); assert_contains "$OUT" "do NOT merge it" "github without gh: a held PR is never offered for merging"
assert_eq "$(grep -c 'merge_method' <<< "$OUT")" "0" "…and no second message says otherwise"; rm -rf "$NOGH"
( cd "$W/app" && git checkout -q feature/late && git branch -qD feature/gate )
( cd "$W/app" && FAKE_GH_STUCK=1 PATH="$FG:$PATH" bash scripts/open-pr.sh develop "t" "b" >/dev/null 2>"$W/err" ); assert_contains "$(cat "$W/err")" "may still be on" "…and when it stays on, a person is told to do it"
assert_eq "$(git -C "$W/origin.git" ls-tree --name-only develop | grep -c late)" "0" "…develop does not have it"
( cd "$W/app" && git checkout -q hotfix/msk-11-rolled-back && git branch -qD feature/late )
( cd "$W/app" && FAKE_GH_BLOCK=1 PATH="$FG:$PATH" bash scripts/git-flow.sh hotfix-finish 1.6.1 >/dev/null 2>&1 ); assert_code "$?" "3" "hotfix-finish waits for the PR into main"
assert_eq "$(git -C "$W/origin.git" ls-tree --name-only v1.6.1 | grep -cE '^(notlive|h)\.txt$')" "0" "a hotfix tag holds the live tag plus the fix, nothing else from main"
( cd "$W/app" && bash scripts/git-flow.sh hotfix-start MSK-13 next >/dev/null 2>&1 ); assert_code "$?" "1" "a newest tag that is not in main → hotfix-start asks which one is live"
( cd "$W/app" && bash scripts/git-flow.sh hotfix-start MSK-13 next v1.6.1 >/dev/null 2>&1 )
assert_eq "$(git -C "$W/app" rev-parse HEAD)" "$(git -C "$W/app" rev-parse 'v1.6.1^{commit}')" "…and starts from the tag it is given"
unset FAKE_GH_DIR; rm -rf "$W" "$FG"

echo "== deploy templates (fake az / sqlcmd / kubectl / docker / ssh) =="
FK=$(mktemp -d)
for T in az sqlcmd kubectl docker ssh scp zip; do
  cat > "$FK/$T" <<'EOF'
#!/usr/bin/env bash
echo "$(basename "$0") $*" >> "$FAKE_LOG"
case " ${FAKE_FAIL:-} " in *" $(basename "$0") "*) exit 1 ;; esac
case "$(basename "$0") $1 $2" in
  "docker manifest inspect") [ -n "${FAKE_IMAGE_EXISTS:-}" ] && exit 0; exit 1 ;;
  "kubectl -n"*) case "$*" in *"rollout status"*) [ -n "${FAKE_ROLLOUT_FAIL:-}" ] && exit 1 ;; esac ;;
esac
exit 0
EOF
  chmod +x "$FK/$T"
done
D=$(sandbox); mkdir -p "$D/.devpilot"; cp -R "$REPO/.devpilot/templates" "$D/.devpilot/"
mkdir -p "$D/out/api" "$D/out/web/web/browser" "$D/out/db"
echo 2.0.0 > "$D/out/VERSION"; echo '{}' > "$D/out/api/Shop.Api.runtimeconfig.json"
echo '<html>' > "$D/out/web/web/browser/index.html"; echo 'SELECT 1' > "$D/out/db/migrations.sql"
export FAKE_LOG="$D/fake.log"
( cd "$D" && bash scripts/deploy-init.sh appservice >/dev/null )
assert_eq "$([ -x "$D/deploy/deploy.sh" ] && [ -f "$D/deploy/db.sh" ] && echo yes)" "yes" "deploy-init installs deploy/deploy.sh + db.sh"
OUT=$(cd "$D" && bash scripts/deploy-init.sh kubernetes 2>&1)
assert_contains "$OUT" "already exists" "deploy-init never overwrites without --force"
OUT=$(cd "$D" && PATH="$FK:$PATH" bash scripts/deploy.sh sit out 2>&1); RC=$?
assert_code "$RC" "1" "App Service template refuses to run without its settings"
assert_contains "$OUT" "AZURE_RESOURCE_GROUP is not set" "and names the missing setting"
: > "$FAKE_LOG"
OUT=$(cd "$D" && AZURE_RESOURCE_GROUP=rg-shop API_APP=shop-api WEB_APP=shop-web SLOT=staging SQL_SERVER=sql.x SQL_DATABASE=shop SQL_USER=u SQL_PASSWORD=p \
  PATH="$FK:$PATH" bash scripts/deploy.sh sit out 2>&1); RC=$?
L=$(cat "$FAKE_LOG")
assert_code "$RC" "0" "App Service deploy succeeds with its settings"
assert_contains "$L" "sqlcmd -S sql.x -d shop -U u -i" "migrations applied before the app"
assert_contains "$L" "az webapp deploy -g rg-shop -n shop-api" "API zip-deployed"
assert_contains "$L" "--slot staging" "deployed to the staging slot"
assert_contains "$L" "slot swap -g rg-shop -n shop-web --slot staging --target-slot production" "slot swapped → zero downtime"
assert_contains "$OUT" "v2.0.0" "deploys the artifact's version"
( cd "$D" && bash scripts/deploy-init.sh kubernetes --force >/dev/null ); : > "$FAKE_LOG"
OUT=$(cd "$D" && REGISTRY=acr.io/shop KUBE_NAMESPACE=shop-sit PATH="$FK:$PATH" bash scripts/deploy.sh sit out 2>&1); RC=$?
L=$(cat "$FAKE_LOG")
assert_code "$RC" "0" "Kubernetes deploy succeeds"
assert_contains "$L" "docker push -q acr.io/shop/api:2.0.0" "API image built + pushed once per version"
assert_contains "$L" "set image deployment/api api=acr.io/shop/api:2.0.0" "deployment rolled to the new image"
assert_contains "$(cat "$D/out/api/Dockerfile.devpilot")" 'ENTRYPOINT ["dotnet", "Shop.Api.dll"]' "entrypoint from the published runtimeconfig"
: > "$FAKE_LOG"
( cd "$D" && FAKE_IMAGE_EXISTS=1 REGISTRY=acr.io/shop KUBE_NAMESPACE=shop-uat PATH="$FK:$PATH" bash scripts/deploy.sh uat out >/dev/null 2>&1 )
assert_eq "$(grep -c 'docker build' "$FAKE_LOG")" "0" "next environment promotes the same image (no rebuild)"
: > "$FAKE_LOG"
OUT=$(cd "$D" && FAKE_ROLLOUT_FAIL=1 REGISTRY=acr.io/shop KUBE_NAMESPACE=shop-sit PATH="$FK:$PATH" bash scripts/deploy.sh sit out 2>&1); RC=$?
assert_code "$RC" "1" "failed rollout fails the deploy"
assert_contains "$(cat "$FAKE_LOG")" "rollout undo deployment/api" "and undoes the rollout"
( cd "$D" && bash scripts/deploy-init.sh iis --force >/dev/null ); : > "$FAKE_LOG"
OUT=$(cd "$D" && IIS_SERVER=web01 IIS_USER=deploy IIS_SSH_KEY=k IIS_API_PATH='C:/inetpub/api' IIS_API_POOL=ShopApi PATH="$FK:$PATH" bash scripts/deploy.sh sit out 2>&1); RC=$?
assert_code "$RC" "0" "IIS deploy succeeds"
assert_contains "$(cat "$FAKE_LOG")" "Stop-WebAppPool -Name 'ShopApi'" "IIS: app pool stopped, files mirrored, pool started"
assert_contains "$(cat "$FAKE_LOG")" "robocopy 'C:/devpilot-releases/2.0.0/api' 'C:/inetpub/api' /MIR" "IIS: release folder mirrored into the site"
( cd "$D" && bash scripts/deploy-init.sh appservice --force >/dev/null )
RC=$(cd "$D" && FAKE_FAIL=az AZURE_RESOURCE_GROUP=rg API_APP=a PATH="$FK:$PATH" bash scripts/deploy.sh sit out >/dev/null 2>&1; echo $?)
assert_code "$RC" "1" "a failing az command fails the deploy (no silent && chains)"
( cd "$D" && bash scripts/deploy-init.sh kubernetes --force >/dev/null )
RC=$(cd "$D" && FAKE_FAIL=docker REGISTRY=r KUBE_NAMESPACE=n PATH="$FK:$PATH" bash scripts/deploy.sh sit out >/dev/null 2>&1; echo $?)
assert_code "$RC" "1" "a failing image build fails the deploy"
# The generated CD build step must stop on the first failing command
( cd "$D" && mkdir -p web && printf '{}' > web/angular.json && touch web/package.json \
  && printf 'stack:\n  frontend: angular\n  backend: none\n' > project.config.md && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
if python3 -c "import yaml" 2>/dev/null; then
  python3 - "$D/.github/workflows/devpilot-cd.yml" > "$D/build.sh" <<'PYX'
import sys, yaml
jobs = yaml.safe_load(open(sys.argv[1]))["jobs"]
print(next(s["run"] for s in jobs["build"]["steps"] if s.get("name", "").startswith("build once")))
PYX
  printf '#!/usr/bin/env bash\nexit 1\n' > "$FK/npm"; chmod +x "$FK/npm"
  RC=$(cd "$D" && PATH="$FK:$PATH" bash build.sh >/dev/null 2>&1; echo $?)
  assert_code "$RC" "1" "CD build step fails when npm ci fails (never ships without the frontend)"
fi
unset FAKE_LOG; rm -rf "$D" "$FK"

echo "== close-delivery.sh (after merge) =="
D=$(sandbox)
( cd "$D" && git commit -q --allow-empty -m base && git branch -M develop && git checkout -q -b feature/local-2-csv \
  && bash scripts/tracker.sh skip 2>/dev/null )
E=$(cd "$D" && bash scripts/tracker.sh new Epic "Reports" "g" 2>/dev/null)
K=$(cd "$D" && bash scripts/tracker.sh new Story "CSV" "a" "$E" 2>/dev/null)
SP=$(cd "$D" && bash scripts/tracker.sh sprint create "S1" 2>/dev/null); ( cd "$D" && bash scripts/tracker.sh sprint assign "$SP" "$K" 2>/dev/null )
OUT=$(cd "$D" && bash scripts/close-delivery.sh --prepare --version 1.3.0 --sprint "$SP" "$K" 2>/dev/null); RC=$?
assert_code "$RC" "0" "local tracker: close-delivery --prepare closes items inside the PR"
assert_contains "$(cd "$D" && git diff --cached --name-only)" "docs/tasks/$K.md" "closed items are staged for the PR"
( cd "$D" && git commit -qm "chore: deliver" && git checkout -q develop && git merge -q feature/local-2-csv && git checkout -q feature/local-2-csv )
OUT=$(cd "$D" && bash scripts/close-delivery.sh --pr https://x/pr/1 --version 1.3.0 --sprint "$SP" "$K" 2>/dev/null); RC=$?
assert_code "$RC" "0" "close-delivery after merge succeeds"
assert_contains "$OUT" "closed inside the merged PR" "local tracker: nothing changes on develop after merge"
assert_contains "$(cat "$D/docs/tasks/$K.md")" "Status: Done" "Story closed"
assert_contains "$(cat "$D/docs/tasks/$K.md")" "v1.3.0" "merged comment carries the version"
assert_contains "$(cat "$D/docs/tasks/$E.md")" "Status: Done" "Epic closed with its last Story"
assert_contains "$(cat "$D/docs/sprints/$SP.md")" "State: closed" "sprint closed when empty"
assert_eq "$(cd "$D" && git branch --show-current)" "develop" "back on develop after the merge"
rm -rf "$D"

echo "== scope.sh =="
D=$(sandbox)
mkdir -p "$D/docs"
cat > "$D/docs/project-index.md" <<'EOF'
# Project Index
## Components
  src/app/header/logout.component.ts          — LogoutComponent
  src/auth/LoginController.cs                  — LoginController
  src/orders/OrderService.cs                   — OrderService
EOF
OUT=$(cd "$D" && bash scripts/scope.sh "add a logout button to the header" 2>/dev/null)
assert_contains "$OUT" "logout.component.ts" "scope ranks the matching file"
FIRST=$(printf '%s\n' "$OUT" | grep -E '^\s*\[[0-9]+\]' | head -1)
assert_contains "$FIRST" "logout" "best match ranked first"
rm -rf "$D"

echo "== scope-guard.sh =="
D=$(sandbox)
( cd "$D" && echo "x" > a.component.ts && git add a.component.ts )
set +e
( cd "$D" && STRICT=1 bash scripts/scope-guard.sh backend >/dev/null 2>&1 ); GC=$?
set -e 2>/dev/null || true
assert_code "$GC" "1" "STRICT backend flags a .component.ts change"
set +e
( cd "$D" && STRICT=1 bash scripts/scope-guard.sh frontend >/dev/null 2>&1 ); GC2=$?
assert_code "$GC2" "0" "frontend layer allows the .component.ts change"
rm -rf "$D"

echo "== open-pr.sh =="
set +e
bash "$REPO/scripts/open-pr.sh" >/dev/null 2>&1; OC=$?
assert_code "$OC" "1" "open-pr with no args → exit 1"

echo "== scope-hook.sh =="
D=$(sandbox)
( cd "$D" && mkdir -p .devpilot && echo backend > .devpilot/.scope-lock )
set +e
printf '{"tool_input":{"file_path":"src/x.component.ts"}}' | ( cd "$D" && bash scripts/scope-hook.sh >/dev/null 2>&1 ); HC=$?
assert_code "$HC" "2" "lock=backend blocks a .component.ts write"
printf '{"tool_input":{"file_path":"src/Api/Foo.cs"}}' | ( cd "$D" && bash scripts/scope-hook.sh >/dev/null 2>&1 ); HA=$?
assert_code "$HA" "0" "lock=backend allows a .cs write"
( cd "$D" && rm -f .devpilot/.scope-lock )
printf '{"tool_input":{"file_path":"anything.html"}}' | ( cd "$D" && bash scripts/scope-hook.sh >/dev/null 2>&1 ); HN=$?
assert_code "$HN" "0" "no lock → allow"
rm -rf "$D"

echo "== test-guard.sh =="
D=$(sandbox)
( cd "$D" && git checkout -qb develop && echo base > base.txt && git add -A && git -c commit.gpgsign=false commit -qm base )
( cd "$D" && git checkout -qb feature/x && printf 'export class FooService {}\n' > foo.service.ts \
  && git add foo.service.ts && git -c commit.gpgsign=false commit -qm "feat: foo" )
set +e
OUT=$( cd "$D" && bash scripts/test-guard.sh 2>/dev/null ); RC=$?
assert_code "$RC" "0" "report mode always exits 0"
assert_contains "$OUT" "foo.service.ts" "guard flags the untested source file"
( cd "$D" && STRICT=1 bash scripts/test-guard.sh >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "1" "STRICT=1 fails on a coverage gap"
( cd "$D" && printf 'it("works")\n' > foo.service.spec.ts && git add foo.service.spec.ts \
  && git -c commit.gpgsign=false commit -qm "test: foo" )
( cd "$D" && STRICT=1 bash scripts/test-guard.sh >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "0" "STRICT=1 passes once the spec exists"
( cd "$D" && echo 'x' > notes.md && git add notes.md && git -c commit.gpgsign=false commit -qm "docs: notes" )
( cd "$D" && STRICT=1 bash scripts/test-guard.sh >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "0" "docs/config changes are exempt"
# Durable exemption list: scripts/test-guard.exempt — "<path-or-glob>  # <reason>" per line.
( cd "$D" && mkdir -p src/models src/services \
  && printf 'export interface FooDto { a: string }\n' > src/models/foo.models.ts \
  && printf 'export enum Colour { Red }\n' > src/models/colour.enums.ts \
  && printf 'export class Pricing {}\n' > src/services/pricing.ts \
  && git add -A && git -c commit.gpgsign=false commit -qm "feat: models" )
OUT=$( cd "$D" && STRICT=1 bash scripts/test-guard.sh 2>/dev/null ); RC=$?
assert_code "$RC" "1" "no exemption list → untested files still fail STRICT"
assert_contains "$OUT" "missing: 3" "no exemption list → all three files are missing"
assert_contains "$OUT" "scripts/test-guard.exempt" "the gap message names the exemption list"
( cd "$D" && printf '%s\n' '# comments and blank lines are ignored' '' \
  'src/models/foo.models.ts   # DTO interface only' 'src/models/*.enums.ts   # enums only' > scripts/test-guard.exempt )
OUT=$( cd "$D" && STRICT=1 bash scripts/test-guard.sh 2>/dev/null ); RC=$?
assert_code "$RC" "1" "a partial list still fails STRICT"
assert_contains "$OUT" "missing: 1" "listed paths and globs are exempt"
assert_contains "$OUT" "src/services/pricing.ts" "an unlisted file is still reported"
[[ "$OUT" == *"foo.models.ts"* ]] && no "a listed file must not be reported" || ok "a listed file is not reported"
( cd "$D" && printf 'src/services/pricing.ts\n' >> scripts/test-guard.exempt )
ERR=$( cd "$D" && STRICT=1 bash scripts/test-guard.sh 2>&1 >/dev/null ); RC=$?
assert_code "$RC" "1" "an entry without a reason exempts nothing"
assert_contains "$ERR" "has no '# reason'" "an entry without a reason is warned about"
( cd "$D" && printf 'src/services/pricing.ts   # holder class, no behaviour yet\n' >> scripts/test-guard.exempt )
( cd "$D" && STRICT=1 bash scripts/test-guard.sh >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "0" "everything covered or listed with a reason → STRICT passes"
( cd "$D" && printf 'src/models/foo.models.ts # dto\n' > other.exempt )
OUT=$( cd "$D" && TEST_GUARD_EXEMPT=other.exempt STRICT=1 bash scripts/test-guard.sh 2>/dev/null ); RC=$?
assert_code "$RC" "1" "TEST_GUARD_EXEMPT points the guard at another list"
assert_contains "$OUT" "missing: 2" "the override list replaces the default one"
( cd "$D" && bash "$REPO/install.sh" --update >/dev/null 2>&1; [ -f scripts/test-guard.exempt ] ) && ok "install.sh --update keeps scripts/test-guard.exempt" || no "install.sh --update keeps scripts/test-guard.exempt"
rm -rf "$D"
# Coverage means a real test of THIS file, not a name that happens to contain it.
D=$(sandbox)
( cd "$D" && git checkout -qb develop && mkdir -p src api tests && printf 'import { ReorderList } from "./reorder-list";\nit("moves an order", () => {});\n' > src/reorder-list.spec.ts \
  && echo base > base.txt && git add -A && git commit -qm base && git checkout -qb feature/y \
  && printf 'export class Order {}\n' > src/order.ts && git add -A && git commit -qm "feat: order" )
guard() { ( cd "$D" && STRICT=1 bash scripts/test-guard.sh >/dev/null 2>&1 ); echo $?; }
assert_eq "$(guard)" "1" "reorder-list.spec.ts does not cover order.ts"
( cd "$D" && : > src/order.spec.ts ); assert_eq "$(guard)" "1" "an empty order.spec.ts does not cover order.ts"
( cd "$D" && printf 'describe("order", () => { it("adds", () => {}) })\n' > src/order.spec.ts ); assert_eq "$(guard)" "0" "order.spec.ts with a test covers order.ts"
( cd "$D" && rm src/order.spec.ts && printf 'import { Order } from "@app/orders";\nit("adds", () => {});\n' > src/checkout.spec.ts ); assert_eq "$(guard)" "0" "a spec that imports the class covers it"
( cd "$D" && rm src/checkout.spec.ts && printf 'import {\n  Order,\n  Line\n} from "@app/orders";\nit("adds", () => {});\n' > src/checkout.spec.ts ); assert_eq "$(guard)" "0" "a multi-line import counts"
( cd "$D" && printf 'def test_order():\n    pass\n' > tests/test_order.py && rm src/checkout.spec.ts ); assert_eq "$(guard)" "1" "a Python test does not cover a TypeScript file"
( cd "$D" && printf 'export class Order {}\n' > src/order.spec.ts ); assert_eq "$(guard)" "1" "a spec file with no test in it does not count"
( cd "$D" && printf 'it("a", () => {});\n' > src/order.spec.ts && printf 'public class Rate {}\n' > api/Rate.cs && printf '// Rate is tested later\n[Fact] void X() { Separate(); }\n' > tests/SeparateTests.cs ); assert_eq "$(guard)" "1" "an untracked source file is checked, a comment is not a test"
( cd "$D" && printf '[Fact] void X() { new Rate(); }\n' > tests/PricingTests.cs ); assert_eq "$(guard)" "0" "a .NET test that uses the class covers it"
( cd "$D" && printf 'def rate(): pass\n' > api/fx.py ); assert_eq "$(guard)" "1" "fx.py without a test is reported"
( cd "$D" && printf 'from api.fx import rate\ndef test_rate():\n    rate()\n' > tests/test_rates.py ); assert_eq "$(guard)" "0" "a pytest module that imports it covers it"
# real use, not a look-alike
( cd "$D" && git add -A && git commit -qm "feat: rates" && git branch -f develop && mkdir -p src/kinds src/users src/orders app/orders app/users && printf 'export const k = 1;\n' > src/kinds/parcel.ts && printf 'it("k", () => { expect(kind).toBe("parcel"); });\n' > src/kind.spec.ts )
assert_eq "$(guard)" "1" "a string that equals the file name is not an import"
( cd "$D" && printf 'import { k } from "./kinds/parcel";\nit("k", () => { expect(k).toBe(1); });\n' > src/kind.spec.ts ); assert_eq "$(guard)" "0" "an import from the right folder is"
( cd "$D" && echo 'export const a = 1;' > src/users/utils.ts && printf 'import { a } from "./utils";\nit("a", () => {});\n' > src/users/utils.spec.ts && git add -A && git commit -qm u && git branch -f develop && echo 'export const b = 1;' > src/orders/utils.ts )
assert_eq "$(guard)" "1" "users/utils.spec.ts does not cover orders/utils.ts"
( cd "$D" && printf 'import { b } from "@app/orders/utils";\nit("b", () => {});\n' > src/b.spec.ts ); assert_eq "$(guard)" "0" "an alias import with the folder covers it"
( cd "$D" && printf 'import { b } from "@users/utils";\nit("b", () => {});\n' > src/b.spec.ts ); assert_eq "$(guard)" "1" "an alias import that could mean the other utils.ts does not"
( cd "$D" && rm src/orders/utils.ts && mkdir -p libs/shop/src/lib && echo 'export const r = 1;' > libs/shop/src/lib/router.ts && printf '{"dependencies": {"@angular/router": "^22.0.0"}}\n' > package.json && printf 'import { R } from "@angular/router";\nit("b", () => {});\n' > src/b.spec.ts ); assert_eq "$(guard)" "1" "importing @angular/router does not cover our router.ts"
( cd "$D" && printf 'import { r } from "@acme/shop/router";\nit("b", () => {});\n' > src/b.spec.ts ); assert_eq "$(guard)" "0" "an alias import of a file name that exists once covers it"
( cd "$D" && rm -rf libs )
( cd "$D" && echo 'def f(): pass' > app/users/service.py && printf 'from app.users.service import f\ndef test_f():\n    f()\n' > tests/test_users.py && git add -A && git commit -qm u && git branch -f develop && echo 'def g(): pass' > app/orders/service.py )
assert_eq "$(guard)" "1" "a test of app.users.service does not cover app/orders/service.py"
( cd "$D" && printf 'from app.orders import (\n    service,\n)\ndef test_g():\n    service.g()\n' > tests/test_o.py ); assert_eq "$(guard)" "0" "a multi-line Python import counts"
( cd "$D" && git add -A && git commit -qm o && git branch -f develop && echo 'export const p = 1;' > src/pay.ts && echo 'describe("pay", () => {});' > src/pay.spec.ts ); assert_eq "$(guard)" "1" "an empty describe is not a test"
( cd "$D" && echo 'it.skip("pay", () => {});' > src/pay.spec.ts ); assert_eq "$(guard)" "1" "a skipped test is not a test"
( cd "$D" && git add -A ); assert_eq "$(guard)" "1" "a staged file is checked too"
( cd "$D" && git rm -qf src/pay.ts src/pay.spec.ts && echo 'export const c = 1;' > src/café.ts ); assert_eq "$(guard)" "1" "a file name with an accent is checked"
( cd "$D" && rm src/café.ts && STRICT=1 bash scripts/test-guard.sh nosuch >/dev/null 2>&1 ); assert_code "$?" "2" "STRICT without a base to compare with is not a pass"
# a stale local base must not hide the change: origin/<base> wins
( cd "$D" && git update-ref refs/remotes/origin/develop develop && git add -A && git commit --allow-empty -qm "feat: all" && printf 'export class Late {}\n' > src/late.ts && git add -A && git commit -qm "feat: late" && git branch -f develop HEAD )
assert_eq "$(guard)" "1" "test-guard compares with origin/<base>, not a moved local base"
rm -rf "$D"

# --update only refreshes an existing install, and never runs inside DevPilot's own repo
P=$(mktemp -d); mkdir -p "$P/real-project"
ERR=$( cd "$P" && bash "$REPO/install.sh" --update 2>&1 >/dev/null ); RC=$?
assert_code "$RC" "1" "install.sh --update refuses a folder without project.config.md"
assert_contains "$ERR" "not a DevPilot project" "the refusal says why"
assert_eq "$(ls -A "$P" | tr '\n' ' ')" "real-project " "the refused --update writes nothing"
rm -rf "$P"
ERR=$( cd "$REPO" && bash ./install.sh --update 2>&1 >/dev/null ); RC=$?
assert_code "$RC" "1" "install.sh refuses to run inside the DevPilot repo"
assert_contains "$ERR" "DevPilot repo itself" "the refusal points to the project instead"

echo "== --update keeps the files a team edited =="
D=$(mktemp -d); git -C "$D" init -q
( cd "$D" && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null )
M="$D/.devpilot/managed.sha"
[ -s "$M" ] && ok "a fresh install records .devpilot/managed.sha" || no "a fresh install records .devpilot/managed.sha"
assert_eq "$(awk '$2=="scripts/doctor.sh" {print $1}' "$M")" "$(cd "$D" && git hash-object scripts/doctor.sh)" "the manifest holds the installed file's blob hash"
( cd "$D" && echo "# team change" >> scripts/doctor.sh && rm .claude/commands/dp-release.md \
  && printf '# local\nscripts/audit.sh   # our scanner\n.devpilot/rules/\n' > .devpilot/keep-local \
  && echo "# ours" >> scripts/audit.sh && echo "# ours" >> .devpilot/rules/angular.md \
  && echo "# stale" >> scripts/status.sh && bash scripts/model-profiles.sh apply save >/dev/null 2>&1 )
STATUS_HASH=$(cd "$D" && git hash-object scripts/status.sh)
( cd "$D" && awk -v h="$STATUS_HASH" '$2=="scripts/status.sh" {$1=h} {print}' OFS='  ' .devpilot/managed.sha > m && mv m .devpilot/managed.sha )
OUT=$( cd "$D" && bash "$REPO/install.sh" --update 2>&1 ); RC=$?
assert_code "$RC" "0" "--update with edited files still succeeds"
assert_eq "$(tail -1 "$D/scripts/doctor.sh")" "# team change" "an edited managed file is kept"
[ -f "$D/.claude/commands/dp-release.md" ] && no "a recorded file the team deleted must not come back" || ok "a recorded file the team deleted is not re-added"
assert_eq "$(tail -1 "$D/scripts/audit.sh")" "# ours" "a path in .devpilot/keep-local is never touched"
assert_eq "$(tail -1 "$D/.devpilot/rules/angular.md")" "# ours" "a keep-local directory entry covers its files"
cmp -s "$D/scripts/status.sh" "$REPO/scripts/status.sh" && ok "an unedited file (hash still recorded) is refreshed" || no "an unedited file (hash still recorded) is refreshed"
grep -q '^model: claude-haiku' "$D/.claude/agents/team-qa.md" && ok "agents keep the profile's model after the update" || no "agents keep the profile's model after the update"
[[ "$OUT" == *"team-qa.md"* ]] && no "a model: change alone is not an edit" || ok "a model: change alone is not an edit"
assert_contains "$OUT" "scripts/doctor.sh (edited since DevPilot installed it)" "the summary names each kept file and why"
assert_contains "$OUT" "--take <path>" "the summary says how to take DevPilot's copy"
assert_contains "$(cat "$D/.devpilot/logs/update-skipped.txt")" "scripts/doctor.sh	edited" "kept files are logged for update-org's PR body"
OUT=$( cd "$D" && bash "$REPO/install.sh" --update 2>&1 )
assert_eq "$(tail -1 "$D/scripts/doctor.sh")" "# team change" "a second update still keeps the edit (its original hash stays recorded)"
( cd "$D" && bash "$REPO/install.sh" --update --take scripts/doctor.sh >/dev/null 2>&1 )
cmp -s "$D/scripts/doctor.sh" "$REPO/scripts/doctor.sh" && ok "--take <path> takes DevPilot's copy of one file" || no "--take <path> takes DevPilot's copy of one file"
( cd "$D" && echo "# again" >> scripts/doctor.sh && bash "$REPO/install.sh" --update --overwrite-edited >/dev/null 2>&1 )
cmp -s "$D/scripts/doctor.sh" "$REPO/scripts/doctor.sh" && ok "--overwrite-edited restores the overwrite-everything update" || no "--overwrite-edited restores the overwrite-everything update"
[ -f "$D/.claude/commands/dp-release.md" ] && ok "--overwrite-edited also re-adds deleted files" || no "--overwrite-edited also re-adds deleted files"
# An install from before the manifest: a file is refreshed only if it matches a DevPilot release.
( cd "$D" && rm .devpilot/managed.sha .devpilot/keep-local && echo "# legacy edit" >> scripts/doctor.sh && rm scripts/notify.sh )
OLD=$(git -C "$REPO" rev-list --max-parents=0 HEAD 2>/dev/null | tail -1)
OLDCFG=$(git -C "$REPO" show "$OLD:scripts/devpilot-config.sh" 2>/dev/null)
[ -n "$OLDCFG" ] && printf '%s\n' "$OLDCFG" > "$D/scripts/devpilot-config.sh"
mkdir -p "$D/.claude/skills/test-strategy"; echo "team-written" > "$D/.claude/skills/test-strategy/SKILL.md"
OUT=$( cd "$D" && bash "$REPO/install.sh" --update 2>&1 )
assert_eq "$(tail -1 "$D/scripts/doctor.sh")" "# legacy edit" "no manifest: a file that matches no DevPilot release is kept"
assert_contains "$OUT" "scripts/doctor.sh (differs from every DevPilot release)" "no manifest: the kept file is named"
if [ -n "$OLDCFG" ]; then
  cmp -s "$D/scripts/devpilot-config.sh" "$REPO/scripts/devpilot-config.sh" && ok "no manifest: an older DevPilot release's copy is refreshed" || no "no manifest: an older DevPilot release's copy is refreshed"
fi
[ -f "$D/scripts/notify.sh" ] && ok "no manifest: a missing file is added" || no "no manifest: a missing file is added"
assert_contains "$OUT" "scripts/notify.sh" "no manifest: added files are listed for review"
assert_eq "$(cat "$D/.claude/skills/test-strategy/SKILL.md" 2>/dev/null)" "team-written" "a retired file the team edited is kept, not deleted"
[ -s "$D/.devpilot/managed.sha" ] && ok "the update writes the manifest for the next one" || no "the update writes the manifest for the next one"
[ -n "$(awk '$2=="scripts/doctor.sh"' "$D/.devpilot/managed.sha")" ] && no "a kept file with no recorded hash must stay unrecorded" || ok "a kept file with no recorded hash stays unrecorded"
assert_contains "$(cat "$REPO/scripts/update-org.sh")" "update-skipped.txt" "update-org.sh puts kept and added files in the PR body"
# The permissions merge never loosens the team's policy.
( cd "$D" && jq '.permissions.allow -= ["Bash(git merge *)"] | .permissions.ask += ["Bash(git merge *)"] | .permissions.deny = ["Bash(git tag *)"] | .permissions.allow -= ["Bash(git tag *)"]' .claude/settings.json > s && mv s .claude/settings.json \
  && bash "$REPO/install.sh" --update >/dev/null 2>&1 )
assert_eq "$(jq -r '.permissions.allow | map(select(. == "Bash(git merge *)" or . == "Bash(git tag *)")) | length' "$D/.claude/settings.json")" "0" "--update never allows a rule the team put under ask or deny"
assert_eq "$(jq -r '.permissions.ask | index("Bash(git merge *)") != null' "$D/.claude/settings.json")" "true" "the team's ask rule stays"
# An older install gets the hook fixes; a hook the team wrote stays as it is.
( cd "$D" && jq '.hooks.PreToolUse = [{matcher:"Edit|Write|MultiEdit",hooks:[{type:"command",command:"bash scripts/scope-hook.sh"},{type:"command",command:"./our-hook.sh"}]}] | .permissions.deny = []' .claude/settings.json > s && mv s .claude/settings.json && bash "$REPO/install.sh" --update >/dev/null 2>&1 )
assert_eq "$(jq -r '.hooks.PreToolUse[0].matcher' "$D/.claude/settings.json")" "Edit|Write|NotebookEdit|Bash" "--update moves the old scope hook to the new matcher"
assert_eq "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$D/.claude/settings.json")" 'bash "$CLAUDE_PROJECT_DIR"/scripts/scope-hook.sh' "--update runs DevPilot hooks from the project root"
assert_eq "$(jq -r '.hooks.PreToolUse[0].hooks[1].command' "$D/.claude/settings.json")" "./our-hook.sh" "--update leaves the team's own hook alone"
assert_eq "$(jq -r '.permissions.deny | index("Read(./.devpilot/config.sh)") != null' "$D/.claude/settings.json")" "true" "--update adds the deny rules"
( cd "$D" && echo '.claude/settings.json' > .devpilot/keep-local && jq '.permissions.allow = ["Bash(ls)"]' .claude/settings.json > s && mv s .claude/settings.json && bash "$REPO/install.sh" --update >/dev/null 2>&1 )
assert_eq "$(jq -c '.permissions.allow' "$D/.claude/settings.json")" '["Bash(ls)"]' ".claude/settings.json in keep-local is not merged"
rm -rf "$D"

echo "== two-tier index + scope cache (token-lean) =="
D=$(mktemp -d); git -C "$D" init -q; git -C "$D" config user.email t@t.t; git -C "$D" config user.name t; git -C "$D" config commit.gpgsign false
mkdir -p "$D/scripts" "$D/src/app/header" "$D/src/orders"
cp "$REPO"/scripts/generate-project-index.sh "$REPO"/scripts/scope.sh "$D/scripts/"
printf 'stack:\n  frontend: angular\n  backend: dotnet\n  database: sqlserver\n' > "$D/project.config.md"
echo 'export class LogoutComponent {}' > "$D/src/app/header/logout.component.ts"
echo 'public class OrdersController {}' > "$D/src/orders/OrdersController.cs"
( cd "$D" && git add -A && git commit -qm init )
OUT=$( cd "$D" && bash scripts/generate-project-index.sh )
assert_contains "$OUT" "shard(s)" "index builds map + shards"
[ -f "$D/docs/index/frontend.md" ] && ok "frontend shard written" || no "frontend shard written"
MAPLINES=$(wc -l < "$D/docs/project-index.md" | tr -d ' ')
assert_eq "$([ "$MAPLINES" -lt 100 ] && echo ok)" "ok" "map stays small (<100 lines, got $MAPLINES)"
assert_contains "$(cat "$D/docs/project-index.md")" "scope.sh" "map instructs scope.sh, not wholesale reads"
OUT=$( cd "$D" && bash scripts/generate-project-index.sh )
assert_contains "$OUT" "skipped" "unchanged repo → hash-gated skip"
( cd "$D" && echo 'export class NewComponent {}' > src/app/new.component.ts && git add -A && git commit -qm "feat: new" )
OUT=$( cd "$D" && bash scripts/generate-project-index.sh )
assert_contains "$OUT" "written" "content change → regenerates"
# scope finds entries from the shards, saves a reusable per-task scope
OUT=$( cd "$D" && bash scripts/scope.sh --save logout-task "add a logout button to the header" )
assert_contains "$OUT" "logout.component.ts" "scope ranks shard entries"
[ -f "$D/docs/tasks/logout-task-scope.md" ] && ok "scope saved per task" || no "scope saved per task"
OUT=$( cd "$D" && bash scripts/scope.sh --save logout-task "add a logout button to the header" )
assert_contains "$OUT" "cached scope" "second call is a cache hit (no re-derivation)"
rm -rf "$D"

echo "== generate-ci.sh / protect-branches.sh / notify.sh =="
D=$(sandbox)
( cd "$D" && mkdir -p web && printf '{}' > web/angular.json && touch web/package.json && bash scripts/generate-ci.sh >/dev/null 2>&1 )
CI_FILE="$D/.github/workflows/devpilot-ci.yml"
[ -f "$CI_FILE" ] && ok "generate-ci writes the workflow" || no "generate-ci writes the workflow"
assert_contains "$(cat "$CI_FILE" 2>/dev/null)" "working-directory: web" "Angular steps run in the Angular workspace"
assert_contains "$(cat "$CI_FILE" 2>/dev/null)" "dotnet test" ".NET tests in CI"
assert_contains "$(cat "$CI_FILE" 2>/dev/null)" "test-guard.sh" "workflow runs the test guard"
assert_contains "$(cat "$CI_FILE" 2>/dev/null)" "audit.sh" "workflow runs the dependency audit"
assert_contains "$(cat "$CI_FILE" 2>/dev/null)" "audit.sh --install-tools" "CI installs the scanners the repo needs, whatever its main stack"
assert_contains "$(cat "$CI_FILE" 2>/dev/null)" "name: devpilot-ci" "check is named devpilot-ci (for protection)"
OUT=$( cd "$D" && bash scripts/generate-ci.sh 2>/dev/null ); RC=$?
assert_code "$RC" "0" "second run without --force exits 0"
assert_contains "$OUT" "already exists" "second run refuses to clobber"
( cd "$D" && git remote add origin https://dev.azure.com/acme/Shop/_git/web && bash scripts/generate-ci.sh >/dev/null 2>&1 )
AZ="$D/azure-pipelines.yml"
assert_contains "$(cat "$AZ" 2>/dev/null)" "UseDotNet@2" "Azure Repos → azure-pipelines.yml with .NET"
assert_contains "$(cat "$AZ" 2>/dev/null)" "SYSTEM_PULLREQUEST_TARGETBRANCH" "Azure pipeline runs test-guard on PRs"
OUT=$( cd "$D" && bash scripts/protect-branches.sh 2>/dev/null ); RC=$?
assert_code "$RC" "0" "protect-branches on Azure exits 0"
assert_contains "$OUT" "Build validation" "protect-branches explains Azure branch policies"
# notify: unconfigured → silent success + durable log
( cd "$D" && bash scripts/notify.sh "done" "sprint built" >/dev/null 2>&1 ); RC=$?
assert_code "$RC" "0" "notify exits 0 when unconfigured"
assert_contains "$(cat "$D/docs/tasks/notifications.log" 2>/dev/null)" "sprint built" "notify always logs the event"
# protect-branches: degrades gracefully without gh auth
OUT=$( cd "$D" && PATH=/usr/bin:/bin bash scripts/protect-branches.sh 2>/dev/null ); RC=$?
assert_code "$RC" "0" "protect-branches exits 0 without gh"
rm -rf "$D"

echo "== doctor.sh / status.sh / metrics.sh / audit.sh run cleanly =="
D=$(sandbox)
set +e
( cd "$D" && bash scripts/doctor.sh >/dev/null 2>&1 ); assert_code "$?" "0" "doctor exits 0 on a sane sandbox"
mkdir -p "$D/src/Api" && echo '<Project><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>' > "$D/src/Api/Api.csproj"
assert_contains "$( cd "$D" && bash scripts/doctor.sh 2>&1 )" "net8.0 is out of support" "doctor flags an out-of-support .NET target"
sed -i.bak 's/net8.0/net10.0/' "$D/src/Api/Api.csproj" && rm -f "$D/src/Api/Api.csproj.bak"
assert_eq "$( cd "$D" && bash scripts/doctor.sh 2>&1 | grep -c 'out of support' )" "0" "doctor is quiet on net10.0"
rm -rf "$D/src"
cp "$D/project.config.md" "$D/project.config.md.orig"
cat >> "$D/project.config.md" <<'EOF'
coding_models:
  claude:
    power:    "claude-opus-5-6"
    standard: "claude-sonnet-5"
    lite:     "claude-haiku-4-5-20251001"
models:
  ba:
    tier1: claude-haiku-4-5-20251001
  team_lead:
    tier1: claude-sonnet-5-6
EOF
OUT=$( cd "$D" && bash scripts/doctor.sh 2>&1 )
assert_contains "$OUT" "retired model id(s) still configured: claude-haiku-4-5-20251001 —" "doctor flags retired model ids, and only those (claude-sonnet-5 still runs)"
assert_contains "$OUT" "/dp-setup models" "the retired-model warning says how to fix it"
sed -i.bak -e 's/"claude-sonnet-5"/"claude-sonnet-5-6"/' -e 's/claude-haiku-4-5-20251001/claude-haiku-5-5/g' "$D/project.config.md" && rm -f "$D/project.config.md.bak"
OUT=$( cd "$D" && bash scripts/doctor.sh 2>&1 )
assert_eq "$(printf '%s\n' "$OUT" | grep -c 'still configured')" "0" "doctor is quiet on current model ids"
assert_contains "$OUT" "no retired model ids configured" "doctor confirms the model ids are current"
mv "$D/project.config.md.orig" "$D/project.config.md"
( cd "$D" && bash scripts/status.sh >/dev/null 2>&1 ); assert_code "$?" "0" "status runs"
( cd "$D" && bash scripts/metrics.sh >/dev/null 2>&1 ); assert_code "$?" "0" "metrics runs"
( cd "$D" && bash scripts/audit.sh >/dev/null 2>&1 ); assert_code "$?" "0" "audit runs (no manifest)"
# audit.sh never calls an unscanned project clean (fake npm / dotnet / pip-audit)
A=$(sandbox); F=$(mktemp -d)
printf '#!/bin/sh\npwd >> "%s/npm.dirs"\necho "$@" >> "%s/npm.args"\necho "${NPM_OUT-found 0 vulnerabilities}"\nexit "${NPM_RC:-0}"\n' "$F" "$F" > "$F/npm"
printf '#!/bin/sh\n[ -n "$DOTNET_OUT" ] && cat "$DOTNET_OUT"\nexit "${DOTNET_RC:-0}"\n' > "$F/dotnet"
printf '#!/bin/sh\necho "$@" >> "%s/pip.args"\n[ -n "$PIP_OUT" ] && echo "$PIP_OUT"\nexit "${PIP_RC:-0}"\n' "$F" > "$F/pip-audit"
chmod +x "$F"/*
audit() { ( cd "$A" && PATH="$F:$PATH" STRICT=1 bash scripts/audit.sh 2>&1 ); }
mkdir -p "$A/web" && echo '{"dependencies":{"x":"1"}}' > "$A/web/package.json"
OUT=$(audit); assert_code "$?" "2" "audit: a package.json without a lockfile is not verified (rc 2)"
assert_contains "$OUT" "web/package.json" "audit names the unverified manifest"
echo '{}' > "$A/web/package-lock.json"
OUT=$(audit); assert_code "$?" "0" "audit: a clean npm project in web/ passes"
assert_contains "$(cat "$F/npm.dirs")" "/web" "audit scans the npm project in a subfolder"
assert_contains "$(cat "$F/npm.args")" "--offline=false" "an .npmrc with offline=true cannot switch the audit off"
NPM_OUT="" audit >/dev/null; assert_code "$?" "2" "audit: npm that says nothing is not a clean result"
mkdir -p "$A/web/tools/x" && echo '{"dependencies":{"y":"1"}}' > "$A/web/tools/x/package.json"
OUT=$(audit); assert_code "$?" "2" "audit: a package.json the lockfile above does not list is not verified"
assert_contains "$OUT" "web/tools/x/package.json" "…and is named"
printf '{"packages": {\n    "tools/x": {\n    }\n}}\n' > "$A/web/package-lock.json"
audit >/dev/null; assert_code "$?" "0" "audit: a workspace listed in the lockfile is covered"
mkdir -p "$A/a/b/c/d/e" && echo '{"dependencies":{"y":"1"}}' > "$A/a/b/c/d/e/package.json"
printf 'a/b/\n' > "$A/.gitignore"; audit >/dev/null; assert_code "$?" "0" "audit: a gitignored folder (a virtualenv) is not the project"; rm "$A/.gitignore"
audit >/dev/null; assert_code "$?" "2" "audit: a manifest deep in the tree is found"; rm -rf "$A/a"
mkdir -p "$A/web/projects/ui" && echo '{}' > "$A/web/projects/ui/ng-package.json" && printf '{\n  "name": "ui",\n  "peerDependencies": {"@angular/core": "^22"},\n  "dependencies": {\n    "tslib": "^2.3.0"\n  }\n}\n' > "$A/web/projects/ui/package.json"
printf '{"packages": {\n    "tools/x": {\n    },\n    "node_modules/tslib": {\n    }\n}}\n' > "$A/web/package-lock.json"
audit >/dev/null; assert_code "$?" "0" "audit: an Angular library is covered by the workspace lockfile"
sed 's/tslib/other/' "$A/web/projects/ui/package.json" > "$A/t" && mv "$A/t" "$A/web/projects/ui/package.json"
audit >/dev/null; assert_code "$?" "2" "…but not when it brings a dependency the lockfile does not have"
printf '#!/bin/sh\necho "3 high severity vulnerabilities"\nexit 1\n' > "$F/npm"
audit >/dev/null; assert_code "$?" "1" "audit: npm vulnerabilities in web/ fail STRICT"
printf '#!/bin/sh\necho "npm error audit endpoint returned an error"\nexit 1\n' > "$F/npm"
audit >/dev/null; assert_code "$?" "2" "audit: npm audit that could not run is not verified"
rm -rf "$A/web"; mkdir -p "$A/api" && echo '<Project/>' > "$A/api/Api.csproj"
DOTNET_RC=1 audit >/dev/null; assert_code "$?" "2" "audit: a failed dotnet scan is not clean"
{ echo 'Project `Api` has the following vulnerable packages'; i=0; while [ $i -lt 6000 ]; do echo "   > Pkg$i  1.0.0  1.0.0  High  https://example.test/$i"; i=$((i+1)); done; } > "$F/long.txt"
DOTNET_OUT="$F/long.txt" audit >/dev/null; assert_code "$?" "1" "audit: a very long vulnerable .NET report is caught"
echo 'The given project `Api` has no vulnerable packages given the current sources.' > "$F/ok.txt"
DOTNET_OUT="$F/ok.txt" audit >/dev/null; assert_code "$?" "0" "audit: a clean .NET report passes"
printf '#!/bin/sh\necho "$@" >> "%s/dotnet.args"\ncat "$DOTNET_OUT"\n' "$F" > "$F/dotnet"
mkdir -p "$A/worker" && echo '<Project/>' > "$A/worker/Worker.csproj" && printf 'Project("{X}") = "Api", "api\\Api.csproj", "{Y}"\n' > "$A/App.sln"
DOTNET_OUT="$F/ok.txt" audit >/dev/null
assert_eq "$(awk '$1 == "list" {print $2}' "$F/dotnet.args" | tr '\n' ' ')" "./App.sln ./worker/Worker.csproj " "audit scans the solution and the project no solution lists"
rm -rf "$A/api" "$A/worker" "$A/App.sln"; mkdir -p "$A/requirements" && echo 'x==1' > "$A/requirements/prod.txt"
PIP_RC=0 audit >/dev/null; assert_contains "$(cat "$F/pip.args")" "-r ./requirements/prod.txt" "audit reads requirements/*.txt"; rm -rf "$A/requirements"
mkdir -p "$A/a/Api" "$A/b/Api" && echo '<Project/>' | tee "$A/a/Api/Api.csproj" > "$A/b/Api/Api.csproj" && printf 'Project("{X}") = "Api", "a\\Api\\Api.csproj", "{Y}"\n' > "$A/App.sln"; : > "$F/dotnet.args"
DOTNET_OUT="$F/ok.txt" audit >/dev/null
assert_eq "$(awk '$1 == "list" {print $2}' "$F/dotnet.args" | tr '\n' ' ')" "./App.sln ./b/Api/Api.csproj " "audit: a project that only shares its name with one in the solution is scanned"; rm -rf "$A/a" "$A/b" "$A/App.sln"
printf '#!/bin/sh\necho "0 vulnerabilities found"\n' > "$F/yarn"; chmod +x "$F/yarn"; mkdir -p "$A/pk/one" "$A/tools/web"; touch "$A/yarn.lock"
printf '{\n  "workspaces": [\n    "pk/*"\n  ]\n}\n' > "$A/package.json"; echo '{"dependencies":{"l":"1"}}' | tee "$A/pk/one/package.json" > "$A/tools/web/package.json"
OUT=$(audit); assert_contains "$OUT" "tools/web/package.json: NOT VERIFIED" "audit: a folder outside the yarn workspaces is not covered"
assert_eq "$(grep -c 'pk/one' <<< "$OUT")" "0" "…a workspace is"
printf '{\n  "workspaces": {"nohoist": ["**/x"], "packages": ["pk/*"]},\n  "scripts": {"workspaces": "echo"},\n  "knip": {"workspaces": {"pk/one": {}}}\n}\n' > "$A/package.json"; OUT=$(audit)
assert_eq "$(grep -c 'pk/one' <<< "$OUT")" "0" "…also when nohoist comes before packages"
printf '{"knip": {"workspaces": {"x": {}}}, "workspaces" : ["pk/*"]}\n' > "$A/package.json"; OUT=$(audit); assert_eq "$(grep -c 'pk/one' <<< "$OUT")" "0" "…and when another tool has a key of that name"; rm -rf "$A/pk" "$A/tools" "$A/yarn.lock" "$A/package.json"
printf '[project]\nname = "x"\ndependencies = ["y"]\n' > "$A/pyproject.toml"; : > "$F/pip.args"
echo 'fastapi==0.1' > "$A/requirements.txt"; audit >/dev/null
assert_eq "$(wc -l < "$F/pip.args" | tr -d ' ')" "2" "a pyproject with its own dependencies is scanned beside a requirements.txt"
printf '[tool.poetry]\nname = "x"\n' > "$A/pyproject.toml"; : > "$F/pip.args"; audit >/dev/null
assert_eq "$(wc -l < "$F/pip.args" | tr -d ' ')" "1" "a Poetry project is scanned through its exported requirements.txt"; rm -f "$A/pyproject.toml"
PIP_RC=1 PIP_OUT="Found 2 known vulnerabilities in 1 package" audit >/dev/null; assert_code "$?" "1" "audit: pip-audit findings fail STRICT"
PIP_RC=1 PIP_OUT="no matching distribution" audit >/dev/null; assert_code "$?" "2" "audit: a failed pip-audit is not clean"
assert_contains "$(cat "$F/pip.args")" "-r ./requirements.txt" "audit scans the project's requirements, not the machine's Python"
( cd "$A" && PATH="$F:$PATH" PIP_RC=1 bash scripts/audit.sh >/dev/null 2>&1 ); assert_code "$?" "0" "audit: advisory mode never fails the step"
rm -rf "$A" "$F"
rm -rf "$D"

echo "== changelog.sh =="
set +e
bash "$REPO/scripts/changelog.sh" >/dev/null 2>&1; assert_code "$?" "1" "changelog with no version → exit 1"

echo "== resolve-model.sh (Claude per-task tier) =="
D=$(mktemp -d)
git -C "$D" init -q
mkdir -p "$D/scripts"
cp "$REPO/scripts/resolve-model.sh" "$D/scripts/"
printf 'coding_models:\n  claude:\n    power:    "claude-opus-test"\n    standard: "claude-sonnet-test"\n    lite:     "claude-haiku-test"\n\nmodels:\n  ba:\n    tier1: x\n' > "$D/project.config.md"
SG=$( cd "$D" && bash scripts/resolve-model.sh suggest "refactor the auth schema across services" )
assert_contains "$SG" "COMPLEXITY=high" "architectural task → high complexity"
assert_contains "$SG" "MODEL=claude-opus-test" "high complexity → power tier model"
SG=$( cd "$D" && bash scripts/resolve-model.sh suggest "add a logout button" )
assert_contains "$SG" "TIER=standard" "simple task → standard tier"
assert_contains "$SG" "MODEL=claude-sonnet-test" "standard tier → standard model"
assert_contains "$( cd "$D" && bash scripts/resolve-model.sh tier lite )" "MODEL=claude-haiku-test" "tier lookup reads coding_models.claude"
eval "$( cd "$D" && bash scripts/resolve-model.sh suggest "add a button" )"
assert_eq "$TIER" "standard" "suggest output is eval-safe"
tier_of() { ( cd "$D" && bash scripts/resolve-model.sh suggest "$1" ) | sed -n 's/^TIER=//p'; }
assert_eq "$(tier_of "fix a typo in the orders page title")" "lite" "a mechanical change → lite tier"
assert_eq "$(tier_of "rename the Save button label to Submit")" "lite" "a label change → lite tier"
assert_eq "$(tier_of "fix the wording of the payment error")" "standard" "never lite when money is involved"
assert_eq "$(tier_of "rename the customer column")" "standard" "never lite when the database is involved"
assert_eq "$(tier_of "update the login label")" "standard" "never lite around sign-in"
for T in "fix typo on the sign-in page label" "update text of the log in button" "change color of refund amount label" "fix the wording of the fee label" "rename the customer email label" "rename the session cookie label"; do
  assert_eq "$(tier_of "$T")" "standard" "never lite: $T"
done
assert_eq "$(tier_of "fix the spelling of the syntax feedback tooltip")" "lite" "…but 'syntax' and 'feedback' are not tax and fee"
assert_eq "$(tier_of "add CSV export to the orders page")" "standard" "a normal feature stays on standard"
rm -rf "$D"

echo "== process-logging policy (core-rules #11) =="
# The policy: each /dp-deliver flow posts only a start + DONE comment to the ticket
# (plus BLOCKED as the exception). Routine progress comments must not creep back.
assert_contains "$(cat "$REPO/.claude/skills/core-rules/SKILL.md")" "Process logging" "core-rules documents the policy"
ROUTINE_RE='tracker.sh comment "\$KEY" "(✅ QA passed|✅ Layer-Locked QA Passed|✅ Merged into|✅ Layer-Locked PR merged|📋 Plan complete|⚙️ Implementation complete|⚙️ Fix implemented)'
# Glob the actual command set so this never goes stale when commands are renamed.
for CMD in "$REPO"/.claude/commands/*.md; do
  f=$(basename "$CMD")
  n=$(grep -cE "$ROUTINE_RE" "$CMD"); n=${n:-0}
  assert_eq "$n" "0" "$f posts no routine progress comments"
done

echo "== model-profiles.sh =="
MP="$REPO/scripts/model-profiles.sh"
# claude profile → tier mapping
assert_contains "$(bash "$MP" claude-map auto)"     "POWER=claude-opus-5-6"   "claude auto uses Opus for power"
assert_contains "$(bash "$MP" claude-map balanced)" "POWER=claude-sonnet-5-6" "claude balanced caps power at Sonnet"
assert_contains "$(bash "$MP" claude-map save)"     "STANDARD=claude-haiku-5-5" "claude save defaults standard to Haiku"
assert_contains "$(bash "$MP" claude-map auto)"     "BA=claude-sonnet-5-6"     "claude auto runs the BA (spec author) on Sonnet"
assert_contains "$(bash "$MP" claude-map save)"     "BA=claude-haiku-5-5"      "claude save keeps the BA on Haiku"
assert_code "$(bash "$MP" claude-map bogus >/dev/null 2>&1; echo $?)" "1" "claude-map rejects an unknown profile"
# non-Claude engines are gone
assert_code "$(bash "$MP" opencode-map recommended >/dev/null 2>&1; echo $?)" "1" "opencode support removed"
# apply writes coding_profile + tiers + syncs agent frontmatter, idempotently
D=$(sandbox); cp "$REPO"/project.config.md "$D/"; mkdir -p "$D/.claude/agents"
cp "$REPO"/.claude/agents/team-ba.md "$REPO"/.claude/agents/team-lead.md "$REPO"/.claude/agents/team-qa.md \
   "$REPO"/.claude/agents/team-frontend.md "$REPO"/.claude/agents/team-dotnet.md "$D/.claude/agents/" 2>/dev/null
( cd "$D" && bash scripts/model-profiles.sh apply save >/dev/null 2>&1 )
( cd "$D" && bash scripts/model-profiles.sh apply claude save >/dev/null 2>&1 )   # legacy form, twice → must stay single line
assert_eq "$(grep -c 'coding_profile:' "$D/project.config.md")" "1" "apply is idempotent (one coding_profile line)"
assert_eq "$(grep -cE '^[[:space:]]+model_mode:' "$D/project.config.md")" "1" "apply keeps one model_mode line"
assert_contains "$(cat "$D/project.config.md")" "coding_profile: save" "apply records the profile"
assert_contains "$(cat "$D/project.config.md")" "model_mode: recommended" "apply records model_mode recommended"
assert_contains "$(grep '^model:' "$D/.claude/agents/team-lead.md")" "claude-haiku-5-5" "apply syncs agent frontmatter (save → Haiku lead)"
assert_contains "$(grep '^model:' "$D/.claude/agents/team-frontend.md")" "claude-haiku-5-5" "apply syncs dev agents to the standard tier (save → Haiku FE)"
# single-model mode: one model everywhere (tiers + every agent + model_mode)
( cd "$D" && bash scripts/model-profiles.sh single claude test-model-x >/dev/null 2>&1 )
assert_contains "$(cat "$D/project.config.md")" "model_mode: single" "single records model_mode"
assert_eq "$(grep -cE '^[[:space:]]+model_mode:' "$D/project.config.md")" "1" "single keeps one model_mode line"
assert_contains "$(grep '^model:' "$D/.claude/agents/team-dotnet.md")" "test-model-x" "single syncs dev agent frontmatter"
assert_contains "$(grep '^model:' "$D/.claude/agents/team-ba.md")" "test-model-x" "single syncs orchestrator frontmatter"
assert_eq "$(grep -c '"test-model-x"' "$D/project.config.md")" "3" "single sets all three claude tiers"
( cd "$D" && bash scripts/model-profiles.sh apply claude save >/dev/null 2>&1 )   # back to a profile
# sync-agents re-applies frontmatter from project.config.md (the --update repair path)
( cd "$D" && sed -i.bak 's/^model: .*/model: claude-sonnet-5-6/' .claude/agents/team-lead.md && rm -f .claude/agents/team-lead.md.bak && bash scripts/model-profiles.sh sync-agents >/dev/null 2>&1 )
assert_contains "$(grep '^model:' "$D/.claude/agents/team-lead.md")" "claude-haiku-5-5" "sync-agents restores frontmatter from config"
# switching profile keeps a single coding_profile line
( cd "$D" && bash scripts/model-profiles.sh apply balanced >/dev/null 2>&1 )
assert_eq "$(grep -c 'coding_profile:' "$D/project.config.md")" "1" "profile switch keeps one coding_profile line"
assert_contains "$(cat "$D/project.config.md")" "coding_profile: balanced" "profile switch records the profile"
( cd "$D" && bash scripts/model-profiles.sh single test-model-y >/dev/null 2>&1 )
assert_contains "$(grep '^model:' "$D/.claude/agents/team-qa.md")" "test-model-y" "single accepts a bare model id"
rm -rf "$D"

echo "== testing & auto-merge wiring (round 4) =="
# New skills exist, are indexed, and the installer ships them (update + fresh lists).
for SK in test-design ui-e2e-playwright performance auto-merge token-lean-testing \
          angular-dev angular-testing dotnet-api dotnet-testing efcore-sqlserver api-contract release-ops; do
  [ -f "$REPO/.claude/skills/$SK/SKILL.md" ] && ok "skill $SK exists" || no "skill $SK exists"
  assert_contains "$(cat "$REPO/.claude/skills/README.md")" "\`$SK\`" "skills index lists $SK"
  assert_contains " $(sed -n 's/^DEVPILOT_SKILLS="\(.*\)"/\1/p' "$REPO/install.sh") " " $SK " "installer ships skill $SK"
done
# New commands exist and the installer ships them.
for C in dp-test dp-pr; do
  [ -f "$REPO/.claude/commands/$C.md" ] && ok "command $C.md exists" || no "command $C.md exists"
  n=$(grep -c "$C.md" "$REPO/install.sh"); n=${n:-0}
  assert_eq "$([ "$n" -ge 2 ] && echo ok)" "ok" "installer ships $C.md in both lists"
done
# The process contract exists, ships, and is referenced from project context.
[ -f "$REPO/.devpilot/process.md" ] && ok "process.md exists" || no "process.md exists"
n=$(grep -c '\.devpilot/process\.md' "$REPO/install.sh"); n=${n:-0}
assert_eq "$([ "$n" -ge 2 ] && echo ok)" "ok" "installer fetches process.md (update + fresh)"
assert_contains "$(cat "$REPO/CLAUDE.md")" ".devpilot/process.md" "CLAUDE.md points at the process contract"
# QA agent derives cases before code; the build merge step honors the gate ladder.
assert_contains "$(cat "$REPO/.devpilot/prompts/team/qa-agent.md")" "test-design" "qa-agent loads test-design"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "auto-merge" "dp-build merge step cites the gate ladder"

echo "== setup wizard: model assignment + guide (round 5) =="
[ -f "$REPO/docs/setup-guide.md" ] && ok "setup-guide.md exists" || no "setup-guide.md exists"
n=$(grep -c 'docs/setup-guide.md' "$REPO/install.sh"); n=${n:-0}
assert_eq "$([ "$n" -ge 2 ] && echo ok)" "ok" "installer ships the setup guide (update + fresh)"
INSTALL=$(cat "$REPO/install.sh")
assert_contains "$INSTALL" 'MODEL_MODE="single"' "wizard offers single-model mode"
assert_contains "$INSTALL" 'MODEL_MODE="per-team"' "wizard offers per-team mode"
assert_contains "$INSTALL" "model_policy:" "generated config includes model_policy"
n=$(grep -c "opencode\|antigravity\|layer_overrides" "$REPO/install.sh" | head -1); assert_eq "$([ "${n:-0}" -le 3 ] && echo ok)" "ok" "installer carries no engine config beyond the --update cleanup"
assert_contains "$INSTALL" "frontend_dev:" "generated config includes dev role models"
assert_contains "$INSTALL" 'sync_model ".claude/agents/team-frontend.md"' "installer syncs dev agent frontmatter"
assert_contains "$(cat "$REPO/project.config.md")" "model_mode:" "repo config documents model_mode"
assert_contains "$(cat "$REPO/.claude/commands/dp-setup.md")" "model-profiles.sh single <model-id>" "dp-setup documents single-model switch"

echo "== test-guard + doctor + jira/reconfig wiring (round 6) =="
[ -f "$REPO/.claude/skills/test-guard/SKILL.md" ] && ok "test-guard skill exists" || no "test-guard skill exists"
assert_contains "$(cat "$REPO/.claude/skills/README.md")" "test-guard" "skills index lists test-guard"
assert_contains "$(sed -n '/^DEVPILOT_SKILLS=/p' "$REPO/install.sh")" " test-guard " "installer ships the test-guard skill"
n=$(grep -c 'test-guard\.sh' "$REPO/install.sh"); n=${n:-0}
assert_eq "$([ "$n" -ge 2 ] && echo ok)" "ok" "installer ships test-guard.sh in both lists"
assert_contains "$(cat "$REPO/.claude/skills/auto-merge/SKILL.md")" "test-guard" "auto-merge ladder runs the test guard"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "test-guard.sh" "dp-build review gate runs the test guard"
assert_contains "$(cat "$REPO/.claude/commands/dp-pr.md")" "test-guard.sh" "dp-pr ladder runs the test guard"
assert_contains "$(cat "$REPO/scripts/doctor.sh")" "model_mode" "doctor validates model_mode"
assert_contains "$(cat "$REPO/scripts/doctor.sh")" "sync-agents" "doctor detects agent frontmatter drift"
assert_contains "$(cat "$REPO/scripts/doctor.sh")" "/dp-setup fix" "doctor points at the reconfig path"
assert_contains "$(cat "$REPO/.claude/commands/dp-setup.md")" "## fix" "dp-setup has a fix mode"
INSTALL=$(cat "$REPO/install.sh")
assert_contains "$INSTALL" "Review — your configuration" "wizard shows a confirm summary before writing"
assert_contains "$INSTALL" "id.atlassian.com/manage-profile/security/api-tokens" "wizard walks Jira token creation"
assert_contains "$INSTALL" 'tracker.sh setup "$TRACKER_TYPE"' "wizard validates the tracker live"
assert_contains "$INSTALL" "Azure DevOps" "wizard offers Azure DevOps"
assert_contains "$(cat "$REPO/docs/setup-guide.md")" "Jira" "setup guide covers Jira"
assert_contains "$(cat "$REPO/docs/setup-guide.md")" "Azure DevOps" "setup guide covers Azure DevOps"

echo "== ops round: CI gen, protection, notify, --defaults (round 7) =="
for SC in generate-ci protect-branches notify; do
  n=$(grep -c "$SC\.sh" "$REPO/install.sh"); n=${n:-0}
  assert_eq "$([ "$n" -ge 2 ] && echo ok)" "ok" "installer ships $SC.sh in both lists"
done
assert_contains "$INSTALL" "DEVPILOT_DEFAULTS" "installer supports --defaults"
assert_contains "$INSTALL" "NOTIFY_WEBHOOK" "config template includes NOTIFY_WEBHOOK"
assert_contains "$INSTALL" "generate-ci.sh" "wizard offers CI generation"
assert_contains "$INSTALL" "protect-branches.sh" "wizard offers branch protection"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "notify.sh" "dp-build notifies on DONE/BLOCKED"
assert_contains "$(cat "$REPO/.claude/commands/dp-pr.md")" "notify.sh" "dp-pr notifies on merge/escalation"
assert_contains "$(cat "$REPO/README.md")" "--defaults" "README documents non-interactive install"
assert_contains "$(cat "$REPO/README.md")" "devpilot-ci" "README documents the generated CI"

echo "== update-org.sh guards =="
set +e
OUT=$(PATH=/usr/bin:/bin bash "$REPO/scripts/update-org.sh" some-org 2>&1); RC=$?
assert_code "$RC" "1" "update-org without gh exits 1"
assert_contains "$OUT" "gh CLI" "update-org explains the gh requirement"
OUT=$(bash "$REPO/scripts/update-org.sh" 2>&1); RC=$?
assert_code "$RC" "1" "update-org without an org exits 1 with usage"
assert_contains "$(cat "$REPO/scripts/update-org.sh")" "--update" "update-org uses --update, never delete+reinstall"

echo "== update-org.sh on Azure DevOps (dry run, mocked APIs, local repo) =="
MOCKBIN=$(mktemp -d); cp "$REPO/tests/mock-curl.sh" "$MOCKBIN/curl"; chmod +x "$MOCKBIN/curl"
W=$(mktemp -d); git init -q --bare "$W/web.git"
( cd "$W" && git clone -q web.git c 2>/dev/null && cd c && git config user.email t@t && git config user.name t \
  && mkdir .devpilot && touch .devpilot/rules.md project.config.md && git add -A && git commit -qm init && git branch -M main \
  && git push -q origin main 2>/dev/null && git push -q origin main:develop 2>/dev/null )
OUT=$(MOCK_REPO_URL="$W/web.git" AZDO_PAT=x PATH="$MOCKBIN:$PATH" bash "$REPO/scripts/update-org.sh" https://dev.azure.com/acme --dry-run 2>&1)
assert_contains "$OUT" "Shop/web (base: develop)" "Azure: lists project repos and targets develop over the default branch"
assert_contains "$OUT" "would update (dry run)" "Azure: dry run changes nothing"
rm -rf "$W" "$MOCKBIN"

echo "== token-lean wiring (round 8) =="
assert_contains "$(cat "$REPO/.claude/commands/dp-plan.md")" "scope.sh --save" "dp-plan saves the scope once"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "-scope.md" "dp-build reuses the saved scope"
assert_contains "$(cat "$REPO/.devpilot/prompts/team/ba-agent.md")" "scope.sh --save" "ba-agent saves the scope"
assert_contains "$(cat "$REPO/CLAUDE.md")" "Two-tier index" "CLAUDE.md documents the two-tier index"
assert_contains "$(cat "$REPO/scripts/install-git-hooks.sh")" "post-merge" "git hooks refresh the index after merges"
assert_contains "$INSTALL" "docs/index/.state" "installer gitignores the index state file"
n=$(grep -c -- '-mmin' "$REPO/.claude/commands/dp-plan.md" || true); n=${n:-0}
assert_eq "$n" "0" "time-based freshness check removed from dp-plan"

echo "== run-tests.sh (token-lean runner) =="
D=$(sandbox)
OUT=$(cd "$D" && bash scripts/run-tests.sh cmd "echo 'Tests  3 passed'"); RC=$?
assert_code "$RC" "0" "passing command exits 0"
assert_contains "$OUT" "✅ PASS" "passing command reports PASS"
assert_eq "$([ -f "$D/.devpilot/logs/cmd.log" ] && echo yes)" "yes" "full log written to .devpilot/logs"
OUT=$(cd "$D" && TEST_MAX_LINES=5 bash scripts/run-tests.sh cmd 'for i in $(seq 1 200); do echo "Error: boom $i"; done; exit 3'); RC=$?
assert_code "$RC" "1" "failing command exits 1"
assert_contains "$OUT" "❌ FAIL" "failing command reports FAIL"
assert_eq "$([ "$(printf '%s\n' "$OUT" | wc -l)" -le 8 ] && echo capped)" "capped" "failure output capped by TEST_MAX_LINES"
OUT=$(cd "$D" && bash scripts/run-tests.sh all); RC=$?
assert_code "$RC" "0" "no suites detected exits 0"
assert_contains "$OUT" "no test suites detected" "reports when nothing to run"
assert_code "$(cd "$D" && bash scripts/run-tests.sh bogus >/dev/null 2>&1; echo $?)" "2" "unknown mode exits 2"
rm -rf "$D"

echo "== Angular + .NET skill set =="
SK="$REPO/.claude/skills"
# Every skill a command/agent/persona/doc names by path must exist (no dangling references).
MISSING=""
for ref in $(grep -rhoE --exclude-dir=logs '\.claude/skills/[a-z0-9-]+/SKILL\.md' "$REPO/.claude" "$REPO/.devpilot" "$REPO/scripts" "$REPO/CLAUDE.md" "$REPO/README.md" "$REPO/docs" | sort -u); do
  [ -f "$REPO/$ref" ] || MISSING="$MISSING $ref"
done
assert_eq "${MISSING:-none}" "none" "no dangling skill references"
OLDREF=$(grep -rlE --exclude-dir=logs '\.devpilot/skills|[a-z-]+-(dev|testing|guard|rules|ops|heal|scan|merge|contract|sqlserver|api|design|strategy|playwright|slicing|ready|done)\.md' "$REPO/.claude" "$REPO/.devpilot" "$REPO/scripts" "$REPO/CLAUDE.md" "$REPO/docs" 2>/dev/null | grep -vE '/\.devpilot/egm/|/agents/review-' | tr '\n' ' ')
# (review-* agents name the rule copies in their packet: rules/security-scan.md.)
# (README.md is exempt: its upgrade notes name the old layout on purpose.)
assert_eq "${OLDREF:-none}" "none" "no references to the old .devpilot/skills/*.md layout"
# Installer list == skills on disk; every skill is a valid native Claude Code skill.
ONDISK=$(find "$SK" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort | tr '\n' ' ')
LISTED=$(sed -n 's/^DEVPILOT_SKILLS="\(.*\)"/\1/p' "$REPO/install.sh" | tr ' ' '\n' | sort | tr '\n' ' ')
assert_eq "$LISTED" "$ONDISK" "installer skill list matches .claude/skills on disk"
BUNDLED="code-review security-review simplify run verify loop init debug batch doctor claude-api review run-skill-generator"
for d in "$SK"/*/; do
  n=$(basename "$d"); F="$d/SKILL.md"
  assert_eq "$(sed -n 1p "$F")" "---" "skill $n: frontmatter starts on line 1"
  FM=$(awk 'NR==1{next} /^---$/{exit} {print}' "$F")
  assert_eq "$(sed -n 's/^name: //p' <<<"$FM")" "$n" "skill $n: name matches its directory"
  assert_contains "$FM" "description: " "skill $n: has a description"
  assert_contains "$FM" "user-invocable: false" "skill $n: hidden from the / menu (commands are the entry points)"
  case " $BUNDLED " in *" $n "*) no "skill $n shadows a bundled Claude Code skill" ;; *) ok "skill $n: no clash with bundled skills" ;; esac
done
for A in "$REPO"/.claude/agents/*.md; do
  FM=$(awk 'NR==1{next} /^---$/{exit} {print}' "$A")
  case "$(basename "$A")" in
    egm-synthesizer.md|egm-bootstrap-orchestrator.md) # EGM orchestrators: spawn reviewers, write reports
      assert_contains "$FM" "Agent" "$(basename "$A"): EGM orchestrator can spawn reviewers"
      assert_eq "$(grep -c 'CLAUDE_PLUGIN_ROOT' "$A")" "0" "$(basename "$A"): plugin paths rewritten to .devpilot/egm" ;;
    egm-*) # Goldfish reviewers: zero context by design — no core-rules, no CLAUDE.md, read-only
      assert_contains "$FM" "omitClaudeMd: true" "$(basename "$A"): Goldfish reviewer omits CLAUDE.md"
      assert_eq "$(grep -cE '^tools:.*(Write|Edit|Bash)' <<<"$FM")" "0" "$(basename "$A"): Goldfish reviewer cannot write or run commands"
      assert_eq "$(grep -c 'CLAUDE_PLUGIN_ROOT' "$A")" "0" "$(basename "$A"): plugin paths rewritten to .devpilot/egm" ;;
    review-*) # Goldfish code reviewers: same isolation as the spec reviewers
      assert_contains "$FM" "omitClaudeMd: true" "$(basename "$A"): Goldfish reviewer omits CLAUDE.md"
      assert_eq "$(grep -E '^tools:' <<<"$FM")" "tools: [Read, Grep, Glob]" "$(basename "$A"): reviewer is read-only"
      assert_contains "$(cat "$REPO/install.sh")" "$(basename "$A")" "$(basename "$A"): shipped by the installer" ;;
    *) assert_contains "$FM" "  - core-rules" "$(basename "$A"): preloads core-rules" ;;
  esac
done
assert_eq "$([ -f "$REPO/.claude/agents/team-backend.md" ] && echo present || echo gone)" "gone" "generic backend agent retired"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" '"team-dotnet"' "dp-build routes backend work to team-dotnet"
assert_contains "$(cat "$REPO/.claude/commands/dp-test.md")" "ui-e2e-playwright" "dp-test drives Playwright UI testing"

echo "== Elephant-Goldfish spec review (v6) =="
EGM="$REPO/.devpilot/egm"
for f in LICENSE UPSTREAM MANIFEST DEVPILOT.md skills/egm-review/SKILL.md skills/egm-resolve/SKILL.md resources/document_standards/feature-spec-standard.md; do
  [ -f "$EGM/$f" ] && ok "egm: $f present" || no "egm: $f present"
done
assert_contains "$(cat "$EGM/LICENSE")" "Apache License" "egm: Apache-2.0 license ships with the vendored copy"
MISSING=""; while IFS= read -r f; do [ -f "$REPO/$f" ] || MISSING="$MISSING $f"; done < "$EGM/MANIFEST"
assert_eq "${MISSING:-none}" "none" "egm: every MANIFEST file exists"
ONDISK=$( { find "$EGM" -type f ! -name MANIFEST; ls "$REPO"/.claude/agents/egm-*.md; } | sed "s#^$REPO/##" | sort | tr '\n' ' ')
assert_eq "$(sort "$EGM/MANIFEST" | tr '\n' ' ')" "$ONDISK" "egm: MANIFEST matches the vendored files (re-run scripts/sync-egm.sh)"
LEFT=$(grep -rlE 'CLAUDE_PLUGIN_ROOT|/egm:egm-' "$EGM" "$REPO"/.claude/agents/egm-*.md | grep -vE '/docs/claude\.md$|/egm/README\.md$|/egm/DEVPILOT\.md$' | tr '\n' ' ')
assert_eq "${LEFT:-none}" "none" "egm: plugin paths rewritten for the project install"
for p in $(grep -hoE '\.devpilot/egm/[A-Za-z0-9_./-]+\.md' "$REPO"/.claude/agents/egm-*.md "$REPO/.claude/commands/dp-spec.md" "$REPO/.claude/skills/spec-review/SKILL.md" | sort -u); do
  [ -f "$REPO/$p" ] && ok "egm path resolves: $p" || no "egm path resolves: $p"
done
for S in "$EGM"/skills/*/SKILL.md; do
  assert_contains "$(sed -n '1,40p' "$S")" ".devpilot/egm/DEVPILOT.md" "$(basename "$(dirname "$S")"): points at DevPilot's integration notes"
done
assert_contains "$(cat "$REPO/.claude/commands/dp-plan.md")" "spec-review" "dp-plan runs the Goldfish review"
assert_contains "$(cat "$REPO/.claude/commands/dp-deliver.md")" "BLOCKED" "dp-deliver stops on a BLOCKED spec"
assert_contains "$(cat "$REPO/project.config.md")" "spec_review: auto" "config ships spec_review"
assert_contains "$(sed -n '/^merge_policy: \$MERGE_POLICY/,/^## Versioning/p' "$REPO/install.sh")" "spec_review: auto" "installer writes spec_review"
assert_contains "$(cat "$REPO/CLAUDE.md")" "EGM artifact directory: docs/specs" "EGM artifacts default to docs/specs"
# sync-egm.sh is idempotent against a local EGM checkout shaped like upstream
# — both layouts: the repo root (0.2.0+) and distributions/claude (0.1.x)
for LAYOUT in . distributions/claude; do
D=$(sandbox); U=$(mktemp -d); mkdir -p "$U/$LAYOUT/.claude-plugin/agents" "$U/$LAYOUT/skills/egm-review" \
  "$U/$LAYOUT/agents" "$U/$LAYOUT/resources" "$U/$LAYOUT/docs"
( cd "$U/$LAYOUT" && echo "Apache License" > LICENSE && echo readme > README.md && echo '{ "version": "9.9.9" }' > .claude-plugin/plugin.json \
  && printf -- '---\nname: egm-design\ntools: [Read]\nomitClaudeMd: true\n---\nRead `${CLAUDE_PLUGIN_ROOT}/agents/design_critic.md`.\n' > .claude-plugin/agents/design_critic.md \
  && echo persona > agents/design_critic.md && echo std > resources/s.md && echo doc > docs/claude.md \
  && printf -- '---\nname: egm-review\n---\nRun `/egm:egm-resolve` with egm:egm-design; read ${CLAUDE_PLUGIN_ROOT}/agents/x.md\n' > skills/egm-review/SKILL.md )
mkdir -p "$D/.devpilot/egm" "$D/.claude/agents" && echo mine > "$D/.devpilot/egm/DEVPILOT.md"
( cd "$D" && git init -q && bash scripts/sync-egm.sh --from "$U" >/dev/null 2>&1 && bash scripts/sync-egm.sh --from "$U" >/dev/null 2>&1 ); assert_code "$?" "0" "[$LAYOUT] sync-egm.sh runs twice from a local checkout"
assert_contains "$(cat "$D/.claude/agents/egm-design.md")" ".devpilot/egm/agents/design_critic.md" "[$LAYOUT] sync rewrites adapter paths"
assert_contains "$(cat "$D/.devpilot/egm/skills/egm-review/SKILL.md")" "/dp-spec resolve" "[$LAYOUT] sync maps /egm: commands to /dp-spec"
assert_contains "$(cat "$D/.devpilot/egm/skills/egm-review/SKILL.md")" "with egm-design;" "[$LAYOUT] sync drops the plugin namespace from agent names"
assert_eq "$(cat "$D/.devpilot/egm/DEVPILOT.md")" "mine" "[$LAYOUT] sync never overwrites DevPilot's DEVPILOT.md"
assert_eq "$(grep -c 'DEVPILOT.md' "$D/.devpilot/egm/skills/egm-review/SKILL.md")" "1" "[$LAYOUT] sync adds the DevPilot note once (idempotent)"
rm -rf "$D" "$U"
done
# An unknown layout stops before anything is deleted.
D=$(sandbox); U=$(mktemp -d); mkdir -p "$U/somewhere-else" "$D/.devpilot/egm/skills/egm-review" && echo keep > "$D/.devpilot/egm/skills/egm-review/SKILL.md"
( cd "$D" && bash scripts/sync-egm.sh --from "$U" >/dev/null 2>&1 ); assert_code "$?" "1" "sync refuses a checkout it does not recognise"
assert_eq "$(cat "$D/.devpilot/egm/skills/egm-review/SKILL.md")" "keep" "…and leaves the vendored copy alone"
rm -rf "$D" "$U"
PIN=$(sed -n 's/^PIN="\([^"]*\)".*/\1/p' "$REPO/scripts/sync-egm.sh"); PIN_SHA=$(sed -n 's/.*PIN_SHA="\([^"]*\)".*/\1/p' "$REPO/scripts/sync-egm.sh")
assert_contains "$(cat "$EGM/UPSTREAM")" "ref: $PIN" "the vendored EGM is the pinned release"
assert_contains "$(cat "$EGM/UPSTREAM")" "commit: $PIN_SHA" "…at the reviewed commit"
BROKEN=""; while IFS=: read -r f _ m; do t=${m#*(}; t=${t%)}; t=${t%%#*}; [ -e "$(dirname "$f")/$t" ] || BROKEN="$BROKEN ${f#"$EGM"/}→$t"; done <<EOF2
$(grep -rnoE '\]\((\.\./|references/|[a-z_]+\.md)[^)]*\)' "$EGM" --include=*.md)
EOF2
assert_eq "${BROKEN:-none}" "none" "egm: every relative link in the vendored files resolves"
for d in "$EGM"/skills/*/; do n=$(basename "$d"); case "$n" in egm-review-loop) continue ;; esac
  assert_contains "$(cat "$REPO/.claude/commands/dp-spec.md")" "\`$n\`" "/dp-spec offers $n"; done

echo "== skill evaluations (cases complete, buildable, and they don't give the answer away) =="
EV="$REPO/tests/evals"
for SK in review-checklist security-scan spec-review; do
  J="$EV/$SK.json"
  assert_eq "$(jq -r .skill "$J" 2>/dev/null)" "$SK" "$SK has an evaluation file"
  assert_eq "$(jq -r '(.cases | length >= 3) and ([.cases[].verdict] | index("clean") != null)' "$J" 2>/dev/null)" "true" "$SK: 3+ cases, one of them clean"
  assert_eq "$(jq -r '[.cases[] | select((.verdict == "findings") != ((.must_find | length) > 0))] | length' "$J" 2>/dev/null)" "0" "$SK: every case with findings says which"
  for A in $(jq -r '.reviewers[]' "$J"); do [ -f "$REPO/.claude/agents/$A.md" ] && ok "$SK: reviewer $A exists" || no "$SK: reviewer $A exists"; done
  for C in $(jq -r '.cases[].id' "$J"); do
    D=$(mktemp -d); OUT=$(bash "$EV/build.sh" "$C" "$D" 2>&1); RC=$?
    assert_code "$RC" "0" "case $C builds"
    P=$(sed -n 's/^PACKET=//p;s/^SPEC=//p' <<< "$OUT" | head -1)
    [ -n "$P" ] && [ -e "$P" ] && ok "case $C: the reviewer has something to read" || no "case $C: the reviewer has something to read"
    assert_eq "$(grep -rlF -- "$C" "$D" --exclude-dir=.git 2>/dev/null | wc -l | tr -d ' ')" "0" "case $C: its name is not in what the reviewer sees"
    rm -rf "$D"
  done
done
assert_eq "$(ls "$EV/cases" | sort | tr '\n' ' ')" "$(jq -r '.cases[].id' "$EV"/*.json | sort | tr '\n' ' ')" "every case folder is listed, and every listed case exists"

echo "== platform: command headers, workflow permissions, action versions =="
for C in "$REPO"/.claude/commands/*.md; do
  n=$(basename "$C" .md); H=$(awk 'NR==1 && $0!="---"{exit} NR>1 && $0=="---"{exit} NR>1' "$C")
  assert_contains "$H" 'description: "' "/$n has a description header"
  assert_contains "$H" 'argument-hint: "' "/$n shows its arguments"
  case "$n" in
    dp-release|dp-hotfix) assert_contains "$H" "disable-model-invocation: true" "/$n starts only when a person types it" ;;
    *) assert_eq "$(grep -c 'disable-model-invocation' <<< "$H")" "0" "/$n can be started by the team" ;;
  esac
done
assert_contains "$(cat "$REPO/.claude/commands/dp-deliver.md")" "read \`.claude/commands/dp-release.md\`" "/dp-deliver --to sit does not need to invoke /dp-release"
D=$(sandbox); mkdir -p "$D/web" "$D/api"; printf '{}' > "$D/web/angular.json"; touch "$D/web/package.json" "$D/Shop.sln"
printf '<Project Sdk="Microsoft.NET.Sdk.Web"/>' > "$D/api/Api.csproj"
( cd "$D" && bash scripts/generate-ci.sh --force >/dev/null 2>&1 )
for F in devpilot-ci devpilot-cd; do
  assert_contains "$(grep -A1 '^permissions:' "$D/.github/workflows/$F.yml" 2>/dev/null)" "contents: read" "$F: the token is read-only"
done
for W in "$D"/.github/workflows/*.yml "$REPO"/.github/workflows/*.yml; do
  assert_contains "$(cat "$W")" "permissions:" "$(basename "$W") limits its token"
  assert_eq "$(grep -oE 'actions/[a-z-]+@v[0-9]+' "$W" | grep -vxE 'actions/(checkout@v7|setup-node@v7|setup-dotnet@v6|setup-python@v7|cache@v6|upload-artifact@v7|download-artifact@v8)' | tr '\n' ' ')" "" "$(basename "$W") uses the current action versions"
done
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml")" "--logger" "VSTest: CI writes .trx results"
echo '{ "test": { "runner": "Microsoft.Testing.Platform" } }' > "$D/global.json"
( cd "$D" && bash scripts/generate-ci.sh --force >/dev/null 2>&1 )
assert_eq "$(grep -c -- '--logger' "$D/.github/workflows/devpilot-ci.yml")" "0" "Microsoft.Testing.Platform: no --logger (it would fail the run)"
rm -rf "$D"

echo "== guidance: current standards, one answer per question =="
GUIDE=$(find "$REPO/.claude" "$REPO/.devpilot" "$REPO/docs/setup-guide.md" "$REPO/README.md" "$REPO/CLAUDE.md" -name '*.md' -not -path '*/egm/*' -not -name 'egm-*')
found() { local f; while IFS= read -r f; do grep -HnE "$1" "$f"; done <<< "$GUIDE" | sed "s#$REPO/##" | cut -d: -f1,2 | tr '\n' ' '; }
assert_eq "$(found 'WCAG 2\.[01]')" "" "WCAG 2.2 AA is the only accessibility target named"
assert_eq "$(found 'RFC 7807[^;]*$')" "" "ProblemDetails is RFC 9457"
assert_eq "$(found '[Bb]ranch(es)? from `?main|hotfixes skip UAT|SIT → PRD')" "" "hotfix: every file says deployed tag + UAT check"
assert_eq "$(found '< ?4h|4–8h')" "" "sizing: relative everywhere, never hours"
assert_eq "$(found 'Read `.claude/skills/core-rules/SKILL.md` — ')" "" "core-rules is preloaded, no prompt loads it twice"
for C in 2.4.11 2.5.7 2.5.8 3.2.6 3.3.7 3.3.8; do assert_contains "$(cat "$REPO/.claude/skills/accessibility/SKILL.md")" "$C" "accessibility covers WCAG 2.2 criterion $C"; done
assert_contains "$(cat "$REPO/.claude/skills/ui-e2e-playwright/SKILL.md")" "wcag22aa" "the axe example turns the WCAG 2.2 rule on (off by default in axe)"
assert_contains "$(cat "$REPO/.claude/skills/dotnet-testing/SKILL.md")" "Microsoft.Testing.Platform" "dotnet-testing covers both test runners"
assert_contains "$(cat "$REPO/.claude/skills/stack-upgrade/SKILL.md")" ">=6.0 <6.1" "stack-upgrade pins TypeScript for Angular 22"

echo "== Claude-only + role-based commands (v5) =="
CMDS_EXPECTED="dp-build dp-deliver dp-hotfix dp-plan dp-pr dp-release dp-setup dp-spec dp-sprint dp-status dp-test"
CMDS_ACTUAL=$(ls "$REPO/.claude/commands" | sed 's/\.md$//' | sort | tr '\n' ' ' | sed 's/ $//')
assert_eq "$CMDS_ACTUAL" "$CMDS_EXPECTED" "exactly the 11 role commands ship"
for C in $CMDS_EXPECTED; do
  assert_contains "$(sed -n '/^  CMDS="/p' "$REPO/install.sh")" "$C.md" "installer --update ships $C"
done
for f in .opencode AGENTS.md scripts/resolve-engine.sh scripts/run-mode.sh scripts/run-command.sh scripts/ceo.sh; do
  assert_eq "$([ -e "$REPO/$f" ] && echo present || echo gone)" "gone" "$f removed"
done
LEAK=$(grep -rliE --exclude-dir=logs 'opencode|antigravity|github-copilot' "$REPO/.claude" "$REPO/.devpilot" "$REPO/CLAUDE.md" "$REPO/project.config.md" 2>/dev/null | grep -v '/\.devpilot/egm/' | tr '\n' ' ')
assert_eq "${LEAK:-none}" "none" "no non-Claude engine references in commands, skills, or config"
OLD=$(grep -rlE '/ceo\b|/dp-config\b|/dp-autofix|/dp-review-fix|/dp-rollback' "$REPO/.claude" "$REPO/.devpilot" "$REPO/scripts" "$REPO/CLAUDE.md" "$REPO/docs/setup-guide.md" 2>/dev/null | tr '\n' ' ')
assert_eq "${OLD:-none}" "none" "no retired command names outside the README upgrade table"
assert_contains "$(cat "$REPO/.claude/commands/dp-deliver.md")" "tracker.sh assert-key" "dp-deliver keeps the tracker-first gate"
assert_contains "$(cat "$REPO/.claude/commands/dp-deliver.md")" "tracker.sh check" "dp-deliver checks the tracker first"
assert_contains "$(cat "$REPO/.claude/commands/dp-deliver.md")" "Continue without a tracker" "dp-deliver offers to skip an unconfigured tracker"
assert_contains "$(cat "$REPO/.claude/commands/dp-plan.md")" "tracker.sh show" "dp-plan opens candidates' child items"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" 'version.sh bump "$LEVEL" --ref' "dp-build bumps from develop's version"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "close-delivery.sh" "dp-build closes items + sprint after merge"
assert_contains "$(cat "$REPO/.claude/commands/dp-pr.md")" "azdo.sh pr-complete" "dp-pr merges on Azure Repos"
assert_contains "$(cat "$REPO/.claude/commands/dp-setup.md")" "## tracker" "dp-setup can connect a tracker"
RETIRED_REF=$(grep -rlE 'track\.sh|jira-guard|jira-sprint|create-jira|update-jira|add-jira-comment|link-jira|jira-describe|jira-brief' "$REPO/.claude" "$REPO/.devpilot" "$REPO/scripts" "$REPO/CLAUDE.md" "$REPO/README.md" "$REPO/docs/setup-guide.md" 2>/dev/null | tr '\n' ' ')
assert_eq "${RETIRED_REF:-none}" "none" "no references to retired tracker scripts"
MISSING=""
for f in "$REPO"/scripts/*.sh; do
  n=$(basename "$f"); [ "$n" = "update-org.sh" ] && continue
  c=$(grep -c "$n" "$REPO/install.sh"); [ "${c:-0}" -ge 2 ] || MISSING="$MISSING $n"
done
assert_eq "${MISSING:-none}" "none" "installer ships every script in both lists"
assert_contains "$(cat "$REPO/.claude/commands/dp-deliver.md")" "--to sit" "dp-deliver can promote to SIT"
assert_contains "$(cat "$REPO/.claude/commands/dp-release.md")" "STAGE = rollback" "dp-release absorbs rollback"
assert_contains "$(cat "$REPO/.claude/commands/dp-pr.md")" "Review comments" "dp-pr handles review comments"
assert_contains "$(cat "$REPO/.claude/commands/dp-pr.md")" "max 3 cycles" "dp-pr keeps the bounded CI loop"

echo "== shipped templates match the current flow =="
STALE=$(grep -rlE 'impact-maps|apps/api|npm run lint` passes|Tested with Arabic' "$REPO/.github/pull_request_template.md" "$REPO/.github/ISSUE_TEMPLATE" 2>/dev/null | tr '\n' ' ')
assert_eq "${STALE:-none}" "none" "no stale steps (impact maps, apps/api, generic npm checks)"
assert_contains "$(cat "$REPO/.github/pull_request_template.md")" "run-tests.sh all" "PR template uses the token-lean test runner"

echo "== audit fixes: agents, checkpoints, permissions, toolchain detection =="
for A in "$REPO"/.claude/agents/*.md; do
  n=$(basename "$A" .md)
  assert_eq "$(sed -n '2,6p' "$A" | sed -n 's/^name: //p')" "$n" "agent $n has the required name: field"
done
STALE_AG=$(grep -l 'team-task\|/team-ba\|/team-lead' "$REPO"/.claude/agents/*.md 2>/dev/null | tr '\n' ' ')
assert_eq "${STALE_AG:-none}" "none" "agent descriptions name real commands only"
for C in "$REPO"/.claude/commands/*.md "$REPO"/.claude/skills/*/SKILL.md; do
  for SUB in $(grep -oE 'checkpoint\.sh [a-z-]+' "$C" | awk '{print $2}' | sort -u); do
    case "$SUB" in write|read|update|add-commit|show|latest) ok "$(basename "$C"): checkpoint.sh $SUB exists" ;;
      *) no "$(basename "$C"): checkpoint.sh $SUB does not exist" ;; esac
  done
done
SET="$(cat "$REPO/.claude/settings.json")"
assert_contains "$SET" '"Bash(bash scripts/tracker.sh *)"' "routine DevPilot scripts run without prompts"
assert_contains "$SET" '"Bash(bash scripts/deploy.sh *)"' "deploy is listed"
assert_eq "$(jq -r '.permissions.allow | map(select(test("deploy\\.sh|rollback\\.sh|update-org\\.sh|--force"))) | length' "$REPO/.claude/settings.json")" "0" "deploy / rollback / org update / force-push are never auto-allowed"
assert_eq "$(jq -r '.permissions.ask | map(select(test("deploy\\.sh"))) | length' "$REPO/.claude/settings.json")" "2" "deploy always asks (incl. CONFIRM=1)"
assert_eq "$(jq -r '.permissions.ask | index("Bash(bash scripts/run-tests.sh cmd *)") != null' "$REPO/.claude/settings.json")" "true" "run-tests.sh cmd (any shell command) asks"
for R in 'Bash(git push * --force*)' 'Bash(git push * +*)' 'Bash(git push * main)' 'Bash(git push *:main*)' 'Bash(git push * develop)' 'Bash(git push * develop *)' 'Bash(git push *:develop*)' 'Bash(git push *heads/*)' 'Bash(git push * HEAD)' 'Bash(git push * -d *)'; do
  assert_eq "$(jq -r --arg r "$R" '.permissions.ask | index($r) != null' "$REPO/.claude/settings.json")" "true" "asks first: $R"
done
assert_eq "$(jq -r '.permissions.allow | index("Bash(git push -u origin *)") != null' "$REPO/.claude/settings.json")" "false" "only DevPilot's own branch names are pushed without a prompt"
assert_eq "$(jq -r '.permissions.deny | index("Read(./.devpilot/config.sh)") != null' "$REPO/.claude/settings.json")" "true" "the secrets file is never read into context"
assert_eq "$(jq -r '[.hooks[][].hooks[] | select((.command | contains("$CLAUDE_PROJECT_DIR")) and (.timeout != null))] | length' "$REPO/.claude/settings.json")" "4" "hooks run from the project root with a timeout"
assert_contains "$(jq -r '.hooks.PreToolUse[0].matcher' "$REPO/.claude/settings.json")" "Bash" "the rules guard also sees shell edits"
MISSING=""
for f in "$REPO"/scripts/*.sh; do
  n=$(basename "$f")
  jq -e --arg r "Bash(bash scripts/$n *)" '(.permissions.allow + .permissions.ask) | index($r)' "$REPO/.claude/settings.json" >/dev/null || MISSING="$MISSING $n"
done
assert_eq "${MISSING:-none}" "none" "every script has an allow or ask rule"
D=$(sandbox); ( cd "$D" && mkdir -p web api && printf '{}' > web/angular.json && printf '{\n  "engines": { "node": ">=20.11" }\n}\n' > web/package.json \
  && printf '<Project Sdk="Microsoft.NET.Sdk.Web"><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup><ItemGroup><PackageReference Include="Microsoft.EntityFrameworkCore.Design" Version="8.0.11" /></ItemGroup></Project>' > api/Api.csproj \
  && mkdir -p api/Migrations && bash scripts/generate-ci.sh >/dev/null 2>&1 )
CI="$(cat "$D/.github/workflows/devpilot-ci.yml" "$D/.github/workflows/devpilot-cd.yml" 2>/dev/null)"
assert_contains "$CI" "dotnet-version: 8.0.x" ".NET SDK taken from the project's TargetFramework"
assert_contains "$CI" "node-version: 20" "Node taken from package.json engines"
assert_contains "$CI" "dotnet-ef --version 8.0.11" "dotnet-ef matches the project's EF Core version"
( cd "$D" && printf '{ "sdk": { "version": "9.0.300" } }' > global.json && bash scripts/generate-ci.sh --force >/dev/null 2>&1 )
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml")" "dotnet-version: 9.0.x" "global.json wins for the .NET SDK"
rm -rf "$D"
OUT=$(printf '{"tool_input":{"file_path":"api/Migrations/20260101_Init.cs"}}' | ( D=$(mktemp -d); cd "$D" && git init -q && mkdir .devpilot && echo backend > .devpilot/.scope-lock && bash "$REPO/scripts/scope-hook.sh"; echo "rc=$?" ))
assert_contains "$OUT" "rc=0" "backend layer lock lets the .NET agent write EF migrations"

echo "== lean repo: nothing shipped that nothing uses =="
ARCHIVES=$(git -C "$REPO" ls-files | grep -E '\.(tar\.gz|tgz|zip|whl|exe|dll)$' | tr '\n' ' ')
assert_eq "${ARCHIVES:-none}" "none" "no archives or binaries committed"
UNUSED=""
for f in "$REPO"/scripts/*.sh "$REPO"/.claude/skills/*/ "$REPO"/.devpilot/prompts/*.md "$REPO"/.devpilot/templates/*.md; do
  n=$(basename "$f"); SELF="/$n\$"
  case "$f" in */skills/*/) n="\`$(basename "$f")\`"; SELF="/skills/$(basename "$f")/SKILL.md\$" ;; esac
  c=$(grep -rlF "$n" "$REPO/.claude/commands" "$REPO/.claude/agents" "$REPO/.claude/skills" "$REPO/.devpilot" "$REPO/scripts" "$REPO/CLAUDE.md" "$REPO/README.md" "$REPO/docs" 2>/dev/null \
      | grep -v -e "$SELF" -e '/skills/README.md$' | head -1)
  # A hook command in settings.json or a run from install.sh also counts (permission rules don't).
  [ -n "$c" ] || c=$( { jq -r '.. | .command? // empty' "$REPO/.claude/settings.json"; grep -v '^ *#' "$REPO/install.sh"; } | grep -F -e "bash scripts/$n" -e "/scripts/$n" | head -1)
  [ -n "$c" ] || UNUSED="$UNUSED $n"
done
assert_eq "${UNUSED:-none}" "none" "every script, skill, prompt and template is used by a command, agent, skill or script"

echo "== installer prints no shell errors (macOS bash 3.2 regressions) =="
D=$(mktemp -d)
( cd "$D" && git init -q -b develop && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://dev.azure.com/acme/Shop/_git/web \
  && git commit -q --allow-empty -m init && echo '{"dependencies":{"@angular/core":"^21.0.0"}}' > package.json \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >"$D/out.log" 2>"$D/err.log" < /dev/null )
[ -s "$D/out.log" ] && ok "installer ran" || no "installer ran (no output — setup failed)"
ERRS=$(grep -E 'syntax error|No such file or directory|command not found|unexpected token' "$D/out.log" "$D/err.log" 2>/dev/null | head -3)
assert_eq "${ERRS:-none}" "none" "installer runs without shell errors"
assert_contains "$(cat "$D/project.config.md")" '`/dp-deliver resume`' "config comment keeps its backticked command"
assert_contains "$(cat "$D/out.log")" "Azure Repos" "summary shows the git host"
# Same line: a `$(` followed by `case` before any `)`; multi-line: `case` opening right after a bare `$(`.
NOCASE=$( { grep -nE '\$\([^)]*\<case\>' "$REPO/install.sh" "$REPO"/scripts/*.sh "$REPO"/.devpilot/templates/deploy/*.sh
  for f in "$REPO/install.sh" "$REPO"/scripts/*.sh; do
    awk -v F="$f" '/\$\([[:space:]]*$/ {o=NR} o && NR<=o+3 && /^[[:space:]]*case / {print F":"NR}' "$f"; done; } | head -3)
assert_eq "${NOCASE:-none}" "none" "no case inside \$(…) (bash 3.2 can't parse it)"
rm -rf "$D"

echo "== Python backend stack (v5.6) =="
for F in .devpilot/rules/python.md .claude/skills/python-api/SKILL.md .claude/skills/python-testing/SKILL.md \
         .claude/agents/team-python.md .devpilot/prompts/team/python-agent.md; do
  [ -f "$REPO/$F" ] && ok "$F present" || no "$F present"
done
assert_contains "$(cat "$REPO/.devpilot/rules.md")" 'stack.backend: python' "rules router points Python backends at rules/python.md"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" '"team-python"' "dp-build routes Python backend work to team-python"
assert_contains "$(sed -n '/^run_update() {/,/^}/p' "$REPO/install.sh")" "python-agent.md" "--update refreshes the Python persona"
assert_contains "$(sed -n '/^run_update() {/,/^}/p' "$REPO/install.sh")" "team-python.md" "--update refreshes the Python agent"
n=$(grep -c 'rules/python.md' "$REPO/install.sh"); n=${n:-0}
assert_eq "$(grep -c 'RETIRED=.*rules/python.md' "$REPO/install.sh" | head -1)" "0" "rules/python.md is no longer on the retired list"
assert_contains "$(cat "$REPO/scripts/run-tests.sh")" "python)  run_python" "run-tests.sh has a python mode"
assert_contains "$(cat "$REPO/scripts/run-tests.sh")" "all)     run_dotnet; run_python" "run-tests.sh all includes python"
assert_contains "$(cat "$REPO/scripts/model-profiles.sh")" "team-python.md" "model-profiles syncs team-python"
assert_contains "$(cat "$REPO/scripts/doctor.sh")" "backend_dev:team-python" "doctor checks team-python frontmatter"
# Installer detects a Python service and turns the backend agent on.
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/voice.git \
  && git commit -q --allow-empty -m init && printf 'fastapi\nuvicorn\n' > requirements.txt \
  && mkdir -p tests && printf 'def test_ok():\n    assert 1 == 1\n' > tests/test_ok.py \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >"$D/out.log" 2>"$D/err.log" < /dev/null )
assert_contains "$(cat "$D/out.log")" "✅ Python" "installer detects a Python backend"
assert_contains "$(grep -A4 '^stack:' "$D/project.config.md")" "backend: python" "project.config.md records stack.backend: python"
assert_contains "$(grep -A6 '^agents:' "$D/project.config.md")" "backend:      { enabled: true }" "backend agent enabled for Python"
[ -f "$D/.claude/agents/team-python.md" ] && ok "team-python installed" || no "team-python installed"
[ -f "$D/.devpilot/rules/python.md" ] && ok "rules/python.md installed" || no "rules/python.md installed"
# generate-ci.sh emits Python steps for both hosts.
( cd "$D" && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "actions/setup-python@v7" "GitHub CI sets up Python"
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "run-tests.sh python" "GitHub CI runs pytest through run-tests.sh"
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "          pip install -r requirements.txt
" "GitHub CI installs requirements.txt exactly once"
assert_eq "$(grep -c "requirements.txt\./" "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "0" "GitHub CI pip line is not mangled"
assert_contains "$(cat "$D/.github/workflows/devpilot-cd.yml" 2>/dev/null)" "out/api" "GitHub CD packages the Python service"
( cd "$D" && bash scripts/generate-ci.sh --force --azure --no-cd >/dev/null 2>&1 )
assert_contains "$(cat "$D/azure-pipelines.yml" 2>/dev/null)" "UsePythonVersion@0" "Azure CI sets up Python"
if python3 -c "import yaml" 2>/dev/null; then
  for F in .github/workflows/devpilot-ci.yml .github/workflows/devpilot-cd.yml azure-pipelines.yml; do
    assert_code "$(python3 -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" "$D/$F" 2>/dev/null; echo $?)" "0" "$F (python) is valid YAML"
  done
fi
# run-tests.sh python finds and runs the pytest suite (skipped when pytest is missing).
if python3 -c "import pytest" 2>/dev/null; then
  OUT=$(cd "$D" && bash scripts/run-tests.sh python 2>&1)
  assert_contains "$OUT" "PASS  python" "run-tests.sh python runs the suite"
else
  ok "run-tests.sh python (pytest not installed here — skipped)"
fi
rm -rf "$D"

echo "== CI runner label (ci.runs_on) =="
assert_contains "$(cat "$REPO/scripts/generate-ci.sh")" 'RUNS_ON=$(dp_cfg ci runs_on)' "generate-ci reads ci.runs_on"
assert_eq "$(grep -c 'runs-on: ubuntu-latest' "$REPO/scripts/generate-ci.sh")" "0" "no hard-coded GitHub runner left in the generator"
assert_contains "$(cat "$REPO/install.sh")" "  runs_on: ubuntu-latest" "installer writes the ci.runs_on default"
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/web.git && git commit -q --allow-empty -m init \
  && echo '{"dependencies":{"@angular/core":"^21.0.0"}}' > package.json \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
  && sed -i.bak 's/^  runs_on: ubuntu-latest/  runs_on: acme-mac/' project.config.md && rm -f project.config.md.bak \
  && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
assert_eq "$(grep -c 'runs-on: acme-mac' "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "1" "CI workflow uses the configured runner label"
assert_eq "$(grep -c 'runs-on: ubuntu-latest' "$D/.github/workflows/devpilot-cd.yml" 2>/dev/null)" "0" "CD workflow uses the configured runner label too"
assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c 'cache: npm')" "0" "self-hosted runner: no remote npm cache in CI or CD"
( cd "$D" && sed -i.bak 's/^  runs_on: acme-mac/  runs_on: ubuntu-latest/' project.config.md && rm -f project.config.md.bak \
  && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c 'cache: npm')" "2" "GitHub-hosted runner keeps the npm cache in CI and CD"
assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c 'cache-dependency-path: ./package-lock.json')" "2" "the npm cache is keyed on the lock file"
rm -rf "$D"
for BE in dotnet python; do
  D=$(mktemp -d)
  ( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
    && git remote add origin https://github.com/acme/api.git && git commit -q --allow-empty -m init \
    && if [ "$BE" = dotnet ]; then mkdir api && printf '<Project Sdk="Microsoft.NET.Sdk.Web"/>' > api/Api.csproj; else echo fastapi > requirements.txt; fi \
    && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
    && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
  [ "$BE" = dotnet ] && PAT='actions/cache@v6' || PAT='cache: pip'
  [ "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c "$PAT")" -gt 0 ] && ok "GitHub-hosted runner keeps the $BE dependency cache" || no "GitHub-hosted runner keeps the $BE dependency cache"
  assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c "if: runner.os")" "0" "GitHub-hosted runner ($BE): setup steps are unconditional"
  ( cd "$D" && sed -i.bak 's/^  runs_on: ubuntu-latest/  runs_on: acme-mac/' project.config.md && rm -f project.config.md.bak \
    && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
  assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -cE 'cache: |actions/cache')" "0" "self-hosted runner: no remote $BE dependency cache in CI or CD"
  if [ "$BE" = python ]; then
    assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c "if: runner.os != 'macOS'")" "2" "self-hosted runner: setup-python is skipped on macOS in CI and CD"
    assert_eq "$(cat "$D"/.github/workflows/devpilot-c[id].yml | grep -c 'python3.12 -m venv "$RUNNER_TEMP/venv"')" "2" "self-hosted macOS: host Python goes into a per-job venv in CI and CD"
    if python3 -c "import yaml" 2>/dev/null; then
      for F in devpilot-ci.yml devpilot-cd.yml; do
        assert_code "$(python3 -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" "$D/.github/workflows/$F" 2>/dev/null; echo $?)" "0" "$F (python, self-hosted) is valid YAML"
      done
    fi
  fi
  rm -rf "$D"
done

echo "== run-tests.sh angular falls back to npm test without an ng test target =="
D=$(mktemp -d)
( cd "$D" && git init -q && mkdir -p scripts && cp "$REPO/scripts/run-tests.sh" scripts/ \
  && printf '{"projects":{"web":{"architect":{"build":{},"serve":{}}}}}\n' > angular.json \
  && printf '{"name":"web","scripts":{"test":"node -e 1"}}\n' > package.json )
OUT=$(cd "$D" && bash scripts/run-tests.sh angular 2>&1)
assert_contains "$OUT" "PASS  angular" "npm test runs when angular.json has no test target"
printf '{"name":"web"}\n' > "$D/package.json"
OUT=$(cd "$D" && bash scripts/run-tests.sh angular 2>&1)
assert_contains "$OUT" "no test target" "warns when neither ng test nor npm test exists"
rm -rf "$D"

echo "== generate-ci installs an e2e folder's own package.json =="
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/shop.git && git commit -q --allow-empty -m init \
  && mkdir -p admin e2e && echo '{"dependencies":{"@angular/core":"^21.0.0"}}' > admin/package.json && echo '{}' > admin/angular.json \
  && echo '{"devDependencies":{"@playwright/test":"^1.50.0"}}' > e2e/package.json && echo 'export default {}' > e2e/playwright.config.js \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
  && bash scripts/generate-ci.sh --force --github --no-cd >/dev/null 2>&1 )
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "npm ci (e2e)" "CI runs npm ci in the e2e folder"
assert_contains "$(grep -A1 'Playwright browsers' "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "working-directory: e2e" "Playwright installs browsers from the e2e folder"
rm -rf "$D"

echo "== ci.e2e: off skips Playwright in generated CI =="
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/shop.git && git commit -q --allow-empty -m init \
  && echo '{"dependencies":{"@angular/core":"^21.0.0"}}' > package.json && mkdir e2e && echo 'export default {}' > e2e/playwright.config.js \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
  && bash scripts/generate-ci.sh --force --github --no-cd >/dev/null 2>&1 )
assert_contains "$(cat "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "Playwright browsers" "ci.e2e auto: Playwright steps generated"
( cd "$D" && sed -i.bak 's/^  e2e: auto.*/  e2e: off/' project.config.md && rm -f project.config.md.bak && bash scripts/generate-ci.sh --force --github --no-cd >/dev/null 2>&1 )
assert_eq "$(grep -c 'Playwright' "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "0" "ci.e2e off: no Playwright steps generated"
rm -rf "$D"

echo "== ci.cd: off leaves the CD pipeline out =="
assert_contains "$(cat "$REPO/install.sh")" "  cd: auto" "installer writes the ci.cd default"
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/agent.git && git commit -q --allow-empty -m init \
  && echo fastapi > requirements.txt \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
  && bash scripts/generate-ci.sh --force --github >/dev/null 2>&1 )
[ -f "$D/.github/workflows/devpilot-cd.yml" ] && ok "ci.cd auto: CD workflow generated" || no "ci.cd auto: CD workflow generated"
( cd "$D" && sed -i.bak 's/^  cd: auto.*/  cd: off/' project.config.md && rm -f project.config.md.bak )
OUT=$( cd "$D" && bash scripts/generate-ci.sh --force --github 2>&1 )
assert_contains "$OUT" "ci.cd is off but .github/workflows/devpilot-cd.yml exists" "ci.cd off: an existing CD workflow is reported"
[ -f "$D/.github/workflows/devpilot-cd.yml" ] && ok "ci.cd off: the existing CD workflow is not deleted" || no "ci.cd off: the existing CD workflow is not deleted"
rm -f "$D/.github/workflows/devpilot-cd.yml"
OUT=$( cd "$D" && bash scripts/generate-ci.sh --force --github 2>&1 )
[ ! -f "$D/.github/workflows/devpilot-cd.yml" ] && ok "ci.cd off: a plain --force does not write the CD workflow" || no "ci.cd off: a plain --force does not write the CD workflow"
[ -f "$D/.github/workflows/devpilot-ci.yml" ] && ok "ci.cd off: CI workflow still generated" || no "ci.cd off: CI workflow still generated"
assert_contains "$OUT" "cd: off" "ci.cd off: the summary says so"
assert_contains "$(cd "$D" && bash scripts/doctor.sh 2>&1)" "CD pipeline off (ci.cd: off)" "doctor accepts ci.cd: off instead of warning"
rm -rf "$D"

echo "== .NET steps run in the solution's folder =="
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/shop.git && git commit -q --allow-empty -m init \
  && mkdir -p api/src/Shop.Api && printf '<Project Sdk="Microsoft.NET.Sdk.Web"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>\n' > api/src/Shop.Api/Shop.Api.csproj \
  && printf '<Solution><Project Path="src/Shop.Api/Shop.Api.csproj" /></Solution>\n' > api/Shop.slnx \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
  && bash scripts/generate-ci.sh --force --github --no-cd >/dev/null 2>&1 )
assert_contains "$(grep -A1 'build (.NET)' "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "working-directory: api" "dotnet build runs in the solution folder"
assert_contains "$(grep -A1 'tests (.NET' "$D/.github/workflows/devpilot-ci.yml" 2>/dev/null)" "working-directory: api" "dotnet test runs in the solution folder"
( cd "$D" && bash scripts/generate-ci.sh --force --azure --no-cd >/dev/null 2>&1 )
assert_contains "$(grep -A1 'dotnet build' "$D/azure-pipelines.yml" 2>/dev/null)" "workingDirectory: api" "Azure: dotnet build runs in the solution folder"
rm -rf "$D"

echo "== project CI hooks around the .NET test step =="
D=$(mktemp -d)
( cd "$D" && git init -q -b main && git config user.email t@t.t && git config user.name t \
  && git remote add origin https://github.com/acme/shop.git && git commit -q --allow-empty -m init \
  && mkdir -p src/Shop.Api .devpilot/ci && printf '<Project Sdk="Microsoft.NET.Sdk.Web"></Project>\n' > src/Shop.Api/Shop.Api.csproj && printf '' > Shop.sln \
  && printf '      - name: Start Redis\n        run: docker run -d --rm --name ci-redis -p 127.0.0.1:16379:6379 redis:7-alpine\n' > .devpilot/ci/before-dotnet-tests.github.yml \
  && printf '      - name: Stop Redis\n        if: always()\n        run: docker rm -f ci-redis || true\n' > .devpilot/ci/after-dotnet-tests.github.yml \
  && printf '# throwaway redis\nSHOP_TEST_REDIS=localhost:16379,defaultDatabase=15\nSHOP_REQUIRE_DB_TESTS=true\n' > .devpilot/ci/dotnet-tests.env \
  && DEVPILOT_LOCAL="$REPO" bash "$REPO/install.sh" --defaults >/dev/null 2>&1 < /dev/null \
  && bash scripts/generate-ci.sh --force --github --no-cd >/dev/null 2>&1 )
Y="$D/.github/workflows/devpilot-ci.yml"
assert_eq "$(awk '/Start Redis/{a=NR} /tests \(\.NET/{b=NR} /Stop Redis/{c=NR} END{print (a<b && b<c) ? "ordered" : "wrong"}' "$Y" 2>/dev/null)" "ordered" "before/after hooks wrap the .NET test step"
assert_contains "$(grep -A4 'tests (.NET' "$Y" 2>/dev/null)" 'SHOP_TEST_REDIS: "localhost:16379,defaultDatabase=15"' "dotnet-tests.env becomes env: on the test step"
assert_contains "$(grep -A4 'tests (.NET' "$Y" 2>/dev/null)" 'SHOP_REQUIRE_DB_TESTS: "true"' "every env line is carried"
if python3 -c "import yaml" 2>/dev/null; then
  assert_code "$(python3 -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" "$Y" 2>/dev/null; echo $?)" "0" "workflow with hooks is valid YAML"
fi
( cd "$D" && rm -rf .devpilot/ci && bash scripts/generate-ci.sh --force --github --no-cd >/dev/null 2>&1 )
assert_eq "$(grep -c 'Redis\|env:' "$Y" 2>/dev/null)" "0" "no hooks → no extra steps and no env block"
rm -rf "$D"

echo "== verify.sh — run the change, keep the evidence =="
D=$(sandbox)
( cd "$D" && mkdir -p bin web/src/app/orders web/src/app/invoices .devpilot docs/requirements \
  && echo x > web/src/app/orders/orders.component.ts && printf '# Requirements: Export orders\n' > docs/requirements/export.md \
  && printf "export const routes = [{ path: 'orders', component: X }, { path: '**', redirectTo: '' }];\n" > web/src/app/app.routes.ts \
  && git add -A && git commit -qm base && git branch -M develop && git checkout -qb feature/x )
# curl stand-in: the "service" answers only once its start command created $D/up
printf '#!/usr/bin/env bash\n[ -f "%s/up" ] && printf 200 || printf 000\n' "$D" > "$D/bin/curl"
# journey runner stand-in: F-01 observes its expected result and leaves a screenshot; anything else fails
cat > "$D/bin/fake-e2e" <<'EOF'
#!/usr/bin/env bash
j=""; while [ $# -gt 0 ]; do [ "$1" = "--grep" ] && j="$2"; shift; done
case "$j" in
  "@F-01") echo png > "$VERIFY_EVIDENCE_DIR/orders.png"; echo "TypeError: x" > "$VERIFY_EVIDENCE_DIR/console-errors.log"; exit 0 ;;
  "@noshot") exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$D/bin/curl" "$D/bin/fake-e2e"
VP="$D/bin:$PATH"
assert_code "$(cd "$D" && bash scripts/verify.sh bogus >/dev/null 2>&1; echo $?)" "2" "verify: unknown command → usage (rc 2)"
assert_code "$(cd "$D" && bash scripts/verify.sh run >/dev/null 2>&1; echo $?)" "2" "verify run without a key → rc 2"
assert_code "$(cd "$D" && bash scripts/verify.sh run 'MSK 1;rm' >/dev/null 2>&1; echo $?)" "2" "verify rejects a key with shell characters"
assert_code "$(cd "$D" && bash scripts/verify.sh run MSK-1 --repeat x >/dev/null 2>&1; echo $?)" "2" "verify --repeat needs a number"
assert_code "$(cd "$D" && bash scripts/verify.sh skip MSK-1 >/dev/null 2>&1; echo $?)" "2" "verify skip without a reason is refused"
assert_code "$(cd "$D" && bash scripts/verify.sh gate MSK-1 >/dev/null 2>&1; echo $?)" "1" "verify gate: no report → blocked"
OUT=$(cd "$D" && VERIFY_FE_URL=http://env:1 bash scripts/verify.sh config)
assert_contains "$OUT" "VERIFY_FE_URL=http://env:1" "verify config: environment variable is read"
assert_contains "$OUT" "VERIFY_TIMEOUT=120" "verify config: timeout defaults to 120s"
assert_contains "$OUT" "--retries=0" "verify config: journeys run with retries 0 by default"
( cd "$D" && printf "VERIFY_FE_URL='http://file:2'\nVERIFY_API_HEALTH='http://file:3/health'\n" > .devpilot/config.sh )
OUT=$(cd "$D" && bash scripts/verify.sh config)
assert_contains "$OUT" "VERIFY_API_HEALTH=http://file:3/health" "verify config: .devpilot/config.sh is read through devpilot-config.sh"
assert_contains "$(cd "$D" && VERIFY_FE_URL=http://env:1 bash scripts/verify.sh config)" "VERIFY_FE_URL=http://env:1" "verify config: environment wins over config.sh"
assert_code "$(cd "$D" && VERIFY_TIMEOUT=soon bash scripts/verify.sh config >/dev/null 2>&1; echo $?)" "2" "verify config: a non-numeric timeout is rejected"
rm -f "$D/.devpilot/config.sh"
OUT=$(cd "$D" && PATH="$VP" bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "3" "verify run with no feature map → writes a draft and stops (rc 3)"
MAPTXT=$(cat "$D/docs/feature-map.md")
assert_contains "$MAPTXT" "DRAFT — needs owner review" "the generated feature map is marked DRAFT"
assert_contains "$MAPTXT" "· Export orders" "draft map has an entry per requirements doc"
assert_contains "$MAPTXT" "- Route: /orders" "draft map has an entry per Angular route"
assert_eq "$(grep -c '\*\*$' <<<"$(grep '^- Route:' "$D/docs/feature-map.md")")" "0" "draft map skips the wildcard route"
assert_contains "$(cd "$D" && bash scripts/verify.sh config)" "(draft)" "verify config reports the map as a draft"
cat > "$D/docs/feature-map.md" <<'EOF'
# Feature map
## F-01 · Export orders as CSV
- Route: /orders
- Files: web/src/app/orders/*, api/Controllers/Orders*
- Expected: CSV downloads | toast "Export ready"
## F-02 · Invoices
- Files: web/src/app/invoices/*
- Expected: the invoice opens
## F-03 · Reports
- Files: web/src/app/reports/*
- Expected: the chart renders
- Journey: @noshot
EOF
OUT=$(cd "$D" && PATH="$VP" bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "0" "docs-only diff → verify records no runtime surface"
assert_contains "$(cat "$D/docs/tasks/MSK-1-evidence/verify-report.md")" "Result: ⏭ NO RUNTIME SURFACE" "the report says why nothing ran"
assert_code "$(cd "$D" && bash scripts/verify.sh gate MSK-1 >/dev/null 2>&1; echo $?)" "0" "gate accepts a written no-runtime-surface reason"
( cd "$D" && echo y >> web/src/app/orders/orders.component.ts )
assert_eq "$(cd "$D" && bash scripts/verify.sh features 2>/dev/null | cut -f1 | tr '\n' ' ')" "F-01 " "only the features the diff touches are selected"
assert_eq "$(cd "$D" && bash scripts/verify.sh features --all 2>/dev/null | wc -l | tr -d ' ')" "3" "--all selects every feature"
OUT=$(cd "$D" && PATH="$VP" bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "2" "runtime change but verify not configured → rc 2"
assert_contains "$OUT" "verify_fe_url" "the not-configured message names the keys to set"
SVC="echo \$\$ > $D/pid; touch $D/up; exec sleep 300"
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="$SVC" VERIFY_E2E_CMD="$D/bin/fake-e2e" VERIFY_E2E_DIR=. VERIFY_TIMEOUT=15 \
  bash scripts/verify.sh run MSK-1 --repeat 3 2>&1); RC=$?
assert_code "$RC" "0" "verify run: service started, journey passed 3× in a row"
REP=$(cat "$D/docs/tasks/MSK-1-evidence/verify-report.md")
assert_contains "$REP" "Result: ✅ PASS" "report ends with the PASS verdict"
assert_contains "$REP" "Runs: 3 (identical)" "three runs gave identical results"
assert_contains "$REP" '| F-01 · Export orders as CSV | `@F-01` | CSV downloads / toast "Export ready" | ✅ pass | 1 screenshot(s) · 1 console error(s) · 0 failed request(s) |' "one pass/fail line per journey with its expected result and evidence"
[ -f "$D/docs/tasks/MSK-1-evidence/F-01/orders.png" ] && ok "screenshot saved under docs/tasks/<KEY>-evidence/<feature>/" || no "screenshot saved under docs/tasks/<KEY>-evidence/<feature>/"
[ -f "$D/docs/tasks/MSK-1-evidence/F-01/journey.log" ] && ok "journey log kept as evidence" || no "journey log kept as evidence"
if kill -0 "$(cat "$D/pid" 2>/dev/null)" 2>/dev/null; then no "the started service is stopped after a pass"; else ok "the started service is stopped after a pass"; fi
assert_code "$(cd "$D" && bash scripts/verify.sh gate MSK-1 >/dev/null 2>&1; echo $?)" "0" "gate passes on a PASS report"
# an already-running service is reused and left alone
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="echo started > $D/second" VERIFY_E2E_CMD="$D/bin/fake-e2e" VERIFY_E2E_DIR=. bash scripts/verify.sh run MSK-1 2>&1)
assert_contains "$OUT" "reused" "a service that already answers is reused"
[ -f "$D/second" ] && no "a reused service is not started twice" || ok "a reused service is not started twice"
rm -f "$D/up"
# a failing journey: report FAIL, gate red, service still stopped
( cd "$D" && echo z > web/src/app/invoices/list.component.ts )
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="$SVC" VERIFY_E2E_CMD="$D/bin/fake-e2e" VERIFY_E2E_DIR=. VERIFY_TIMEOUT=15 bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "1" "a journey whose expected result is not observed fails the run"
assert_contains "$(cat "$D/docs/tasks/MSK-1-evidence/verify-report.md")" "Result: ❌ FAIL" "report ends with the FAIL verdict"
assert_code "$(cd "$D" && bash scripts/verify.sh gate MSK-1 >/dev/null 2>&1; echo $?)" "1" "gate blocks on a FAIL report"
if kill -0 "$(cat "$D/pid" 2>/dev/null)" 2>/dev/null; then no "the started service is stopped after a failure"; else ok "the started service is stopped after a failure"; fi
rm -f "$D/up" "$D/web/src/app/invoices/list.component.ts"
# a pass with no screenshot is not evidence
( cd "$D" && mkdir -p web/src/app/reports && echo r > web/src/app/reports/chart.component.ts && git checkout -q web/src/app/orders/orders.component.ts )
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="$SVC" VERIFY_E2E_CMD="$D/bin/fake-e2e" VERIFY_E2E_DIR=. VERIFY_TIMEOUT=15 bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "1" "a journey that passes without a screenshot counts as a fail"
rm -rf "$D/up" "$D/web/src/app/reports"
# runtime files no feature owns
( cd "$D" && echo q > web/src/app/other.service.ts )
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="$SVC" bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "1" "a changed runtime file that maps to no feature fails the run"
assert_contains "$OUT" "web/src/app/other.service.ts" "the unmapped file is named"
[ -f "$D/up" ] && no "nothing is started when the diff is unmapped" || ok "nothing is started when the diff is unmapped"
rm -f "$D/web/src/app/other.service.ts"
# a service that dies or never answers: bounded wait, clear failure
( cd "$D" && echo y >> web/src/app/orders/orders.component.ts )
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="exit 3" VERIFY_TIMEOUT=15 bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "1" "a service that exits at start fails the run"
assert_contains "$OUT" "exited before answering" "the start failure is explained"
OUT=$(cd "$D" && PATH="$VP" VERIFY_FE_URL=http://localhost:4200 VERIFY_FE_CMD="echo \$\$ > $D/pid; exec sleep 300" VERIFY_TIMEOUT=2 bash scripts/verify.sh run MSK-1 2>&1); RC=$?
assert_code "$RC" "1" "a service that never answers fails after the bounded timeout"
assert_contains "$OUT" "within 2s" "the timeout is reported"
if kill -0 "$(cat "$D/pid" 2>/dev/null)" 2>/dev/null; then no "a service that timed out is stopped"; else ok "a service that timed out is stopped"; fi
rm -rf "$D"
for F in .claude/commands/dp-build.md .claude/commands/dp-pr.md .claude/skills/definition-of-done/SKILL.md .claude/skills/self-heal/SKILL.md .devpilot/process.md; do
  assert_contains "$(cat "$REPO/$F")" "verify.sh" "$F wires in verify"
done
assert_contains "$(cat "$REPO/.claude/commands/dp-pr.md")" "verify.sh gate" "/dp-pr refuses a PR without a passing verify report"
assert_contains "$(cat "$REPO/.claude/skills/definition-of-done/SKILL.md")" "Verify passed, with evidence attached" "definition-of-done requires verify evidence"
assert_contains "$(cat "$REPO/install.sh")" "VERIFY_FE_CMD=" "installer writes the verify keys into config.sh"
D=$(sandbox); ( cd "$D" && mkdir -p .claude/skills/verify-change && cp "$REPO/.claude/skills/verify-change/SKILL.md" .claude/skills/verify-change/ )
OUT=$(cd "$D" && bash scripts/doctor.sh 2>&1)
assert_contains "$OUT" "verify not configured" "doctor reports an unconfigured verify"
assert_contains "$OUT" "no docs/feature-map.md" "doctor reports a missing feature map"
rm -rf "$D"

echo "== rules-guard.sh — checks out of reach of the change =="
D=$(sandbox)
( cd "$D" && mkdir -p .claude/skills/review-checklist .devpilot/rules .github/workflows src \
  && printf 'rule v1\n' > .claude/skills/review-checklist/SKILL.md && printf 'guide\n' > CLAUDE.md \
  && printf 'on: push\n' > .github/workflows/ci.yml && echo code > src/app.ts \
  && git add -A && git commit -qm base && git branch -M develop && git checkout -qb feature/msk-1-x )
for P in .claude/skills/x/SKILL.md .claude/commands/dp-pr.md .claude/settings.json .devpilot/rules/dotnet.md .devpilot/rules.md \
         .devpilot/reliability-checklist.md CLAUDE.md scripts/test-guard.sh scripts/test-guard.exempt .github/workflows/ci.yml \
         scripts/audit.sh scripts/run-tests.sh scripts/commit-gate.sh scripts/open-pr.sh scripts/generate-ci.sh scripts/deploy.sh \
         scripts/close-delivery.sh project.config.md REVIEW.md web/CLAUDE.md .claude/rules/api.md .claude/settings.local.json \
         .mcp.json .devpilot/process.md .devpilot/egm/agents/style.md .devpilot/templates/team/item-brief.md azure-pipelines-cd.yml; do
  assert_code "$(cd "$D" && bash scripts/rules-guard.sh match "$P"; echo $?)" "0" "rules-guard protects $P"
done
for P in "$REPO"/scripts/*.sh; do ( cd "$D" && bash scripts/rules-guard.sh match "scripts/${P##*/}" ) || no "rules-guard protects scripts/${P##*/}"; done
for P in src/app.ts docs/requirements/x.md scripts/seed-data.sh README.md VERSION CHANGELOG.md; do
  assert_code "$(cd "$D" && bash scripts/rules-guard.sh match "$P"; echo $?)" "1" "rules-guard leaves $P alone"
done
assert_code "$(cd "$D" && bash scripts/rules-guard.sh match "$D/CLAUDE.md"; echo $?)" "0" "rules-guard resolves an absolute path"
OUT=$(cd "$D" && bash scripts/rules-guard.sh touched); RC=$?
assert_code "$RC" "0" "touched: clean branch → rc 0"
( cd "$D" && mkdir -p docs && git mv .github/workflows/ci.yml docs/old-ci.txt && git commit -qm "chore: move" && bash scripts/rules-guard.sh touched >/dev/null ); assert_code "$?" "1" "touched: moving a workflow away counts"
( cd "$D" && git reset -q --hard HEAD~1 && echo x > .github/workflows/déploy.yml && git add -A && git commit -qm "ci: x" && bash scripts/rules-guard.sh touched >/dev/null ); assert_code "$?" "1" "touched: a workflow with an accent in its name counts"
( cd "$D" && git branch -q other && git reset -q --hard HEAD~1 && bash scripts/rules-guard.sh touched develop --head other >/dev/null ); assert_code "$?" "1" "touched --head judges a branch that is not checked out"
( cd "$D" && bash scripts/rules-guard.sh touched develop --head HEAD >/dev/null ); assert_code "$?" "0" "…and passes a clean one"
( cd "$D" && git branch -qD other; bash scripts/rules-guard.sh touched nosuch >/dev/null 2>&1 ); assert_code "$?" "2" "touched: no base to compare with is not a pass"
( cd "$D" && git update-ref refs/remotes/origin/main HEAD && sed 's/^base_branch:.*/base_branch: x-base/' project.config.md > t && mv t project.config.md && bash scripts/rules-guard.sh touched >/dev/null 2>&1 ); assert_code "$?" "2" "touched: the change cannot name its own base branch"
( cd "$D" && git checkout -q project.config.md && git update-ref -d refs/remotes/origin/main )
( cd "$D" && echo more >> src/app.ts && printf 'rule v2 (weakened)\n' > .claude/skills/review-checklist/SKILL.md && git add -A && git commit -qm "feat: change" )
OUT=$(cd "$D" && bash scripts/rules-guard.sh touched); RC=$?
assert_code "$RC" "1" "touched: a branch that edits a skill → rc 1"
assert_contains "$OUT" "⚠️ This change edits the checks that judge it — human review required." "touched prints the human-review banner"
assert_contains "$OUT" ".claude/skills/review-checklist/SKILL.md" "touched names the edited check"
assert_eq "$(printf '%s\n' "$OUT" | grep -c 'src/app.ts')" "0" "touched does not list ordinary source files"
assert_eq "$(cd "$D" && bash scripts/rules-guard.sh show .claude/skills/review-checklist/SKILL.md)" "rule v1" "show returns the base-branch copy, not the working tree"
( cd "$D" && mkdir -p .claude/skills/new && echo n > .claude/skills/new/SKILL.md )
assert_code "$(cd "$D" && bash scripts/rules-guard.sh show .claude/skills/new/SKILL.md >/dev/null 2>&1; echo $?)" "1" "show refuses a rule that is new on the branch"
assert_code "$(cd "$D" && bash scripts/rules-guard.sh show CLAUDE.md nosuchbranch >/dev/null 2>&1; echo $?)" "2" "show fails clearly when the base branch is missing"
( cd "$D" && git checkout -q develop && printf 'docs/feature-map.md   # the grading rubric\n' > .devpilot/protected-paths && git add -A && git commit -qm "chore: protect map" && git checkout -q feature/msk-1-x )
assert_code "$(cd "$D" && bash scripts/rules-guard.sh match docs/feature-map.md; echo $?)" "0" "project paths in .devpilot/protected-paths (base branch) are protected too"
# the PreToolUse hook: blocked during a build, allowed otherwise
hook() { printf '{"tool_input":{"file_path":"%s"}}' "$1" | ( cd "$D" && bash scripts/scope-hook.sh 2>&1 ); }
hook "$D/CLAUDE.md" >/dev/null; assert_code "$?" "0" "no build guard → editing CLAUDE.md is allowed"
( cd "$D" && bash scripts/rules-guard.sh lock MSK-1 >/dev/null )
OUT=$(hook "$D/.claude/skills/review-checklist/SKILL.md"); RC=$?
assert_code "$RC" "2" "build guard blocks an edit to a skill (absolute path, .md file)"
assert_contains "$OUT" "one of the checks that judge this change" "the block message says why"
assert_contains "$OUT" "Tooling: yes" "the block message names the tooling flag"
hook ".github/workflows/ci.yml" >/dev/null; assert_code "$?" "2" "build guard blocks an edit to a CI workflow"
hook "scripts/test-guard.exempt" >/dev/null; assert_code "$?" "0" "build guard lets a build list a test exemption…"
assert_contains "$( cd "$D" && echo 'src/dto.ts # types only' > scripts/test-guard.exempt && bash scripts/rules-guard.sh touched )" "test-guard.exempt" "…and touched sends it to a human"
hook "src/app.ts" >/dev/null; assert_code "$?" "0" "build guard allows ordinary source files"
# the same guard for files written from the shell
bhook() { jq -n --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' | ( cd "$D" && bash scripts/scope-hook.sh 2>&1 ); }
while IFS= read -r C; do
  bhook "$C" >/dev/null; assert_code "$?" "2" "build guard blocks: $C"
done <<'CMDS'
sed -i 's/a/b/' scripts/audit.sh
sed -i.bak -e 's/a/b/' ./CLAUDE.md
rm -rf .claude/skills
rm -rf .claude/*
mv scripts/audit.sh /tmp/x
cp x.yml .github/workflows
cp /tmp/audit.sh scripts/
bash -c "cd . ; rm scripts/audit.sh"
npm test && echo "auto" > project.config.md
cat new.md | tee .claude/skills/x/SKILL.md
cp /tmp/x scripts/run-tests.sh
git checkout HEAD~3 -- .github/workflows/ci.yml
rm -f scripts/scope-hook.sh
CMDS
while IFS= read -r C; do
  bhook "$C" >/dev/null; assert_code "$?" "0" "build guard allows: $C"
done <<'CMDS'
bash scripts/audit.sh 2>&1 | tail -5
cat scripts/audit.sh > /tmp/copy.txt
grep -n x CLAUDE.md
sed -n 1,20p project.config.md
sed -i 's/a/b/' src/app.ts
cp CLAUDE.md /tmp/claude.md
git checkout develop
git commit -m "docs: say when to; rm CLAUDE.md later"
cp /tmp/seed-data.sh scripts/
cd dist && rm -rf *
CMDS
bhook "$(printf 'cat > docs/x.md <<EOF\n> CLAUDE.md says no\nEOF\necho ok')" >/dev/null; assert_code "$?" "0" "build guard does not read a here-document as commands"
bhook "$(printf "# don't stop here\nrm scripts/audit.sh")" >/dev/null; assert_code "$?" "2" "an apostrophe in a comment does not hide the next command"
NOJQ=$(mktemp -d); for T in bash git grep sed awk head tail tr cat dirname basename sort cut; do ln -s "$(command -v "$T")" "$NOJQ/$T"; done
( cd "$D" && printf '{"tool_input":{"command":"echo x > scripts/audit.sh","description":"y"}}' | PATH="$NOJQ" bash scripts/scope-hook.sh >/dev/null 2>&1 ); assert_code "$?" "2" "without jq the shell guard still sees the command"
( cd "$D" && printf '{"tool_input":{"command":"echo a\\nrm scripts/audit.sh"}}' | PATH="$NOJQ" bash scripts/scope-hook.sh >/dev/null 2>&1 ); assert_code "$?" "2" "…on every line of it"
rm -rf "$NOJQ"
hook "docs/qa/x.md" >/dev/null; assert_code "$?" "0" "build guard allows task docs"
( cd "$D" && echo backend > .devpilot/.scope-lock )
hook "src/x.component.ts" >/dev/null; assert_code "$?" "2" "the layer lock still applies alongside the build guard"
hook "CLAUDE.md" >/dev/null; assert_code "$?" "2" "rule files are blocked even though .md files pass the layer lock"
( cd "$D" && rm -f .devpilot/.scope-lock && bash scripts/rules-guard.sh lock MSK-1 --tooling >/dev/null )
hook "CLAUDE.md" >/dev/null; assert_code "$?" "0" "a tooling Story (--tooling) may edit the rules"
assert_contains "$(cd "$D" && bash scripts/rules-guard.sh status)" "tooling yes" "status shows the tooling flag"
( cd "$D" && bash scripts/rules-guard.sh lock MSK-1 >/dev/null && git checkout -q develop )
hook "CLAUDE.md" >/dev/null; assert_code "$?" "0" "a lock left by another branch is ignored (stale build)"
( cd "$D" && git checkout -q feature/msk-1-x && bash scripts/rules-guard.sh unlock >/dev/null )
hook "CLAUDE.md" >/dev/null; assert_code "$?" "0" "unlock lifts the build guard"
assert_code "$(cd "$D" && bash scripts/rules-guard.sh lock >/dev/null 2>&1; echo $?)" "2" "lock needs at least one key"
rm -rf "$D"
for F in .claude/skills/review-checklist/SKILL.md .devpilot/prompts/team/lead-review.md .claude/commands/dp-pr.md; do
  assert_contains "$(cat "$REPO/$F")" "rules-guard.sh show" "$F loads its rules from the base branch"
  assert_contains "$(cat "$REPO/$F")" "This change edits the checks that judge it — human review required." "$F carries the human-review banner"
done
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "rules-guard.sh lock" "/dp-build turns the build guard on"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" "rules-guard.sh unlock" "/dp-build turns the build guard off at close"
assert_contains "$(cat "$REPO/.devpilot/templates/team/item-brief.md")" "Tooling: no" "item brief carries the tooling flag"
for P in '/.claude/' '/.devpilot/' '/scripts/' '/.github/workflows/' '/CLAUDE.md'; do
  assert_contains "$(cat "$REPO/.github/CODEOWNERS")" "$P" "CODEOWNERS owns $P explicitly"
done

echo "== flaky-test policy + property / differential tests =="
QUAR=$(grep -rliI 'quarantin' "$REPO/.claude" "$REPO/.devpilot" "$REPO/scripts" "$REPO/CLAUDE.md" "$REPO/README.md" "$REPO/docs" 2>/dev/null | grep -v '/\.devpilot/egm/' | tr '\n' ' ')
assert_eq "${QUAR:-none}" "none" "no 'quarantine' wording left anywhere"
for F in .claude/skills/test-design/SKILL.md .claude/skills/ui-e2e-playwright/SKILL.md .claude/skills/release-ops/SKILL.md \
         .claude/commands/dp-pr.md .devpilot/prompts/team/qa-agent.md; do
  TXT=$(cat "$REPO/$F")
  assert_contains "$TXT" "docs/tests/removed-tests.md" "$F: an unexplained flaky test is deleted and recorded"
  assert_contains "$TXT" "retries: 0" "$F: Playwright retries stay 0"
  assert_contains "$TXT" "ordering, shared state, time" "$F: names the root causes to look for"
done
assert_eq "$(grep -c 'process.env.CI ? 1' "$REPO/.claude/skills/ui-e2e-playwright/SKILL.md")" "0" "the Playwright config no longer retries in CI"
TD=$(cat "$REPO/.claude/skills/test-design/SKILL.md")
for W in "Round-trip" "Invariant" "Idempotency" "Equivalence" "fast-check" "FsCheck" "Hypothesis" "example | property | differential | e2e"; do
  assert_contains "$TD" "$W" "test-design covers: $W"
done
assert_contains "$(cat "$REPO/.claude/skills/angular-testing/SKILL.md")" "fast-check" "angular-testing says when to use fast-check"
assert_contains "$(cat "$REPO/.claude/skills/dotnet-testing/SKILL.md")" "FsCheck" "dotnet-testing says when to use FsCheck"
assert_contains "$(cat "$REPO/.claude/skills/python-testing/SKILL.md")" "Hypothesis" "python-testing says when to use Hypothesis"
SU=$(cat "$REPO/.claude/skills/stack-upgrade/SKILL.md")
for W in "docs/tests/approved-differences.md" "Angular version upgrade" ".NET API migration" "Stored-procedure rewrite" "Normalize"; do
  assert_contains "$SU" "$W" "stack-upgrade differential tests: $W"
done
for F in .devpilot/prompts/team/qa-agent.md .claude/commands/dp-build.md; do
  assert_contains "$(cat "$REPO/$F")" "example | property | differential | e2e" "$F: every planned test gets a kind"
done
assert_eq "$(grep -rlE '"(fast-check|fscheck|hypothesis)"' "$REPO" --include=package.json --include='*.csproj' --include=requirements*.txt 2>/dev/null | wc -l | tr -d ' ')" "0" "DevPilot itself takes no test-library dependency"

echo "== reliability checklist — triggered by the diff =="
assert_code "$(bash "$REPO/scripts/reliability.sh" validate "$REPO/.devpilot/reliability-checklist.md" >/dev/null; echo $?)" "0" "shipped checklist validates (trigger + check + origin per item)"
N=$(grep -c '^## R-' "$REPO/.devpilot/reliability-checklist.md")
[ "$N" -ge 10 ] && ok "checklist is seeded with $N items" || no "checklist is seeded with ≥ 10 items (got $N)"
assert_eq "$(grep '^- Origin:' "$REPO/.devpilot/reliability-checklist.md" | grep -vc 'seed')" "0" "initial items carry Origin: seed"
D=$(sandbox)
( cd "$D" && mkdir -p .devpilot api/Migrations api/Controllers web/src && cp "$REPO/.devpilot/reliability-checklist.md" .devpilot/ \
  && printf 'public class OrdersService { }\n' > api/OrdersService.cs && printf 'export const x = 1;\n' > web/src/util.ts \
  && git add -A && git commit -qm base && git branch -M develop && git checkout -qb feature/msk-2-x )
OUT=$(cd "$D" && bash scripts/reliability.sh match)
assert_contains "$OUT" "no checklist item triggered" "a branch with no changes triggers nothing"
( cd "$D" && printf 'public class OrdersService { [Authorize(Roles = "Teller")] public void Close() { var at = DateTime.Now; } }\n' > api/OrdersService.cs \
  && printf 'migrationBuilder.AddColumn<string>("Iban", "Accounts");\n' > api/Migrations/20261117_AddIban.cs && git add -A && git commit -qm "feat: change" )
OUT=$(cd "$D" && bash scripts/reliability.sh match)
for ID in R-01 R-04 R-08; do assert_contains "$OUT" "### $ID " "match runs $ID (its trigger is in the diff)"; done
for ID in R-03 R-05 R-06 R-09 R-11; do assert_eq "$(printf '%s\n' "$OUT" | grep -c "### $ID ")" "0" "match skips $ID (not triggered)"; done
assert_contains "$OUT" 'file `api/Migrations/20261117_AddIban.cs`' "a path trigger names the file"
assert_contains "$OUT" 'line `api/OrdersService.cs`' "a code trigger names the changed line"
assert_contains "$OUT" "- Evidence:" "each triggered item asks for evidence"
assert_contains "$OUT" "source: develop:.devpilot/reliability-checklist.md" "the checklist is read from the base branch"
( cd "$D" && awk '/^## R-04/{skip=1;next} /^## /{skip=0} !skip' .devpilot/reliability-checklist.md > x && mv x .devpilot/reliability-checklist.md )
assert_contains "$(cd "$D" && bash scripts/reliability.sh match)" "### R-04 " "deleting an item on the branch does not silence it (base copy wins)"
( cd "$D" && git checkout -q develop -- .devpilot/reliability-checklist.md )
# validate rejects incomplete items
printf '## R-01 · No trigger\n- Check: q?\n- Origin: seed\n## R-02 · No check\n- Paths: `*.sql`\n- Origin: seed\n## R-03 · No origin\n- Code: `foo`\n- Check: q?\n## R-03 · Bad regex\n- Code: `(`\n- Check: q?\n- Origin: #12\n' > "$D/bad.md"
OUT=$(cd "$D" && bash scripts/reliability.sh validate bad.md); RC=$?
assert_code "$RC" "1" "validate fails on incomplete items"
for W in "R-01: no trigger" "R-02: no Check" "R-03: no Origin" "R-03: duplicate id" "not a valid extended regex"; do assert_contains "$OUT" "$W" "validate reports: $W"; done
( cd "$D" && git checkout -q develop && git rm -q .devpilot/reliability-checklist.md && git commit -qm rm )
assert_code "$(cd "$D" && bash scripts/reliability.sh match >/dev/null 2>&1; echo $?)" "2" "no checklist anywhere → rc 2"
rm -rf "$D"
RC_TXT=$(cat "$REPO/.claude/skills/review-checklist/SKILL.md")
for W in "🔴 **Important**" "🟡 **Nit**" "🟣 **Pre-existing**" "states why in one line" "reliability.sh match"; do
  assert_contains "$RC_TXT" "$W" "review-checklist: $W"
done
assert_eq "$(grep -c 'SHOULD\|BLOCKER' "$REPO/.claude/skills/review-checklist/SKILL.md")" "0" "review-checklist no longer uses the old BLOCKER/SHOULD tags"
assert_contains "$(cat "$REPO/.devpilot/templates/team/review-report.md")" "Why (one line)" "review report template asks why for every finding"
assert_contains "$(cat "$REPO/.devpilot/prompts/team/lead-review.md")" "reliability.sh match" "the Team Lead runs the triggered reliability items"

echo "== commit gate — the verification stamp =="
D=$(sandbox)
( cd "$D" && mkdir -p .devpilot src docs && echo a > src/a.ts && printf '.devpilot/logs/\n.devpilot/config.sh\n' > .gitignore && git add -A && git -c commit.gpgsign=false commit -qm "chore: base" --no-verify && bash scripts/install-git-hooks.sh >/dev/null )
cm() { ( cd "$D" && echo "$RANDOM" >> src/a.ts && git add -A && git -c commit.gpgsign=false commit -q -F - ) 2>&1; }
# cmv <checks…> — change the tree, record those checks as passed on it, then commit (an honest claim)
cmv() { ( cd "$D" && echo "$RANDOM" >> src/a.ts && for c in "$@"; do bash scripts/commit-gate.sh mark "$c"; done && git add -A && git -c commit.gpgsign=false commit -q -F - ) 2>&1; }
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh mode)" "observe" "the gate defaults to observe"
OUT=$(printf 'feat(a): no stamp\n' | cm); RC=$?
assert_code "$RC" "0" "observe: a commit without a Verified: trailer goes through"
assert_contains "$(cat "$D/.devpilot/logs/commit-gate.log")" "observe	" "observe: what would have been blocked is logged"
assert_contains "$(cat "$D/.devpilot/logs/commit-gate.log")" "no 'Verified:' trailer" "the log says why"
OUT=$(printf 'not conventional\n\nVerified: tests\n' | cm); RC=$?
assert_code "$RC" "1" "the Conventional Commits check still runs first"
export COMMIT_GATE=enforce
OUT=$(printf 'feat(a): no stamp\n' | cm); RC=$?
assert_code "$RC" "1" "enforce: a commit without a trailer is blocked"
assert_contains "$OUT" "Unverified-Reason:" "the block message shows how to pass honestly"
assert_contains "$OUT" "Block 1 of 2" "the block message counts toward the escape hatch"
OUT=$(printf 'feat(a): stamped\n\nVerified: tests, code-review\n' | cmv tests code-review); RC=$?
assert_code "$RC" "0" "enforce: Verified: tests, code-review goes through when both ran on that tree"
assert_eq "$(ls "$D/.git/devpilot" 2>/dev/null | wc -l | tr -d ' ')" "0" "a verified commit resets the block counter"
OUT=$(printf 'feat(a): bad value\n\nVerified: yes\n' | cm); assert_code "$?" "1" "enforce: an unknown check name is blocked"
OUT=$(printf 'feat(a): mixed\n\nVerified: none, tests\n' | cm); assert_code "$?" "1" "enforce: none mixed with checks is blocked"
( cd "$D" && rm -rf .git/devpilot )
OUT=$(printf 'feat(a): nothing ran\n\nVerified: none\n' | cm); assert_code "$?" "1" "enforce: Verified: none alone is blocked"
OUT=$(printf 'docs(a): typo\n\nVerified: none\nUnverified-Reason: comment typo, nothing to run\n' | cm); RC=$?
assert_code "$RC" "0" "enforce: Verified: none with an Unverified-Reason goes through"
assert_contains "$(tail -1 "$D/.devpilot/logs/commit-gate.log")" "allowed-unverified" "an unverified commit with a reason is logged"
( cd "$D" && rm -rf .git/devpilot )
printf 'feat(a): one\n' | cm >/dev/null; R1=$?
printf 'feat(a): two\n' | cm >/dev/null; R2=$?
OUT=$(printf 'feat(a): three\n' | cm); R3=$?
assert_eq "$R1 $R2 $R3" "1 1 0" "escape hatch: after 2 blocks in a row the next commit goes through"
assert_contains "$OUT" "let through after 2 blocks" "the escape hatch says what it did"
assert_contains "$(tail -1 "$D/.devpilot/logs/commit-gate.log")" "escape-hatch" "the escape hatch is logged"
printf 'feat(a): four\n' | cm >/dev/null; assert_code "$?" "1" "the counter restarts after the escape hatch"
( cd "$D" && rm -rf .git/devpilot && git checkout -qb other )
printf 'feat(a): other branch\n' | cm >/dev/null; assert_code "$?" "1" "the counter is per branch"
( cd "$D" && git -c commit.gpgsign=false commit -q --allow-empty --no-verify -m "feat: on other" && git checkout -q - && rm -rf .git/devpilot )
OUT=$(cd "$D" && git -c commit.gpgsign=false merge --no-ff -q other -m "Merge branch 'other'" 2>&1); assert_code "$?" "0" "merge commits are not checked"
# a claim must be true: the named checks passed on exactly the tree being committed
( cd "$D" && rm -rf .git/devpilot .devpilot/logs/stamps )
OUT=$(printf 'feat(a): claims tests\n\nVerified: tests\n' | cm); RC=$?
assert_code "$RC" "1" "enforce: Verified: tests with no test run is a false claim — blocked"
assert_contains "$OUT" "no passing run on this exact tree" "the block names the false claim"
OUT=$(printf 'feat(a): claims tests\n\nVerified: tests\nUnverified-Reason: trust me\n' | cm); RC=$?
assert_code "$RC" "1" "enforce: a reason does not excuse a false claim"
( cd "$D" && rm -rf .git/devpilot && echo pre >> src/a.ts && bash scripts/commit-gate.sh mark tests )
OUT=$(printf 'feat(a): stale\n\nVerified: tests\n' | cm); RC=$?
assert_code "$RC" "1" "enforce: tests that ran before the last edit do not back the claim"
( cd "$D" && rm -rf .git/devpilot )
OUT=$(printf 'feat(a): partly\n\nVerified: tests, verify\n' | cmv tests); RC=$?
assert_code "$RC" "1" "enforce: every named check must be backed (verify did not run)"
assert_contains "$OUT" "claims verify" "only the unbacked check is named"
( cd "$D" && rm -rf .git/devpilot )
OUT=$(printf 'feat(a): failed\n\nVerified: tests\n' | ( cd "$D" && echo "$RANDOM" >> src/a.ts && bash scripts/commit-gate.sh mark tests fail && git add -A && git -c commit.gpgsign=false commit -q -F - ) 2>&1); RC=$?
assert_code "$RC" "1" "enforce: a failed test run does not back Verified: tests"
( cd "$D" && rm -rf .git/devpilot )
OUT=$(printf 'docs(a): docs only after tests\n\nVerified: tests\n' | ( cd "$D" && echo "$RANDOM" >> src/a.ts && bash scripts/commit-gate.sh mark tests && echo note > docs/n.md && git add -A && git -c commit.gpgsign=false commit -q -F - ) 2>&1); RC=$?
assert_code "$RC" "0" "a docs/ change after the tests keeps the claim backed"
( cd "$D" && rm -rf .git/devpilot )
# trailers only count in the message's last paragraph: separate -m flags break them, --trailer doesn't
OUT=$( cd "$D" && echo "$RANDOM" >> src/a.ts && git add -A && git -c commit.gpgsign=false commit -q -m "chore(a): bump" -m "Verified: tests" -m "Co-Authored-By: X <x@y.z>" 2>&1 ); RC=$?
assert_code "$RC" "1" "enforce: Verified: in its own paragraph before Co-Authored-By is not a trailer"
assert_contains "$OUT" "not in the trailer block" "the block explains where trailers must go"
( cd "$D" && rm -rf .git/devpilot && git reset -q )
OUT=$( cd "$D" && echo "$RANDOM" >> src/a.ts && git add -A && git -c commit.gpgsign=false commit -q -m "chore(a): bump" --trailer "Verified: none" --trailer "Unverified-Reason: version only" --trailer "Co-Authored-By: X <x@y.z>" 2>&1 ); RC=$?
assert_code "$RC" "0" "enforce: --trailer puts Verified: in the trailer block (with Co-Authored-By)"
( cd "$D" && rm -rf .git/devpilot )
unset COMMIT_GATE
OUT=$(printf 'feat(a): observe false claim\n\nVerified: verify\n' | cm); RC=$?
assert_code "$RC" "0" "observe: a false claim is not blocked"
assert_contains "$(tail -1 "$D/.devpilot/logs/commit-gate.log")" "claims verify" "observe: the false claim is logged"
( cd "$D" && printf "COMMIT_GATE='enforce'\n" > .devpilot/config.sh && rm -rf .git/devpilot )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh mode)" "enforce" "the mode is read from .devpilot/config.sh"
( cd "$D" && rm .devpilot/config.sh && printf 'commit_gate: off   # team policy\n' >> project.config.md )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh mode)" "off" "the mode is read from project.config.md"
L1=$(wc -l < "$D/.devpilot/logs/commit-gate.log")
printf 'feat(a): off\n' | cm >/dev/null; assert_code "$?" "0" "off: nothing is checked"
assert_eq "$(wc -l < "$D/.devpilot/logs/commit-gate.log")" "$L1" "off: nothing is logged"
assert_eq "$(COMMIT_GATE=bogus bash -c "cd '$D' && bash scripts/commit-gate.sh mode")" "observe" "an unknown mode falls back to observe"
# the stamp reflects what actually ran on this exact tree
( cd "$D" && rm -rf .devpilot/logs/stamps )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh stamp)" "Verified: none" "stamp with nothing run → none"
( cd "$D" && bash scripts/commit-gate.sh mark tests )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh stamp)" "Verified: tests" "stamp after a passing test run → tests"
( cd "$D" && bash scripts/commit-gate.sh mark verify && bash scripts/commit-gate.sh mark code-review fail )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh stamp)" "Verified: verify, tests" "a failed check is not stamped"
( cd "$D" && echo report > docs/qa.md )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh stamp)" "Verified: verify, tests" "writing docs/ after the checks keeps the stamp"
( cd "$D" && echo edit >> src/a.ts )
assert_eq "$(cd "$D" && bash scripts/commit-gate.sh stamp)" "Verified: none" "editing code after the checks drops the stamp"
assert_code "$(cd "$D" && bash scripts/commit-gate.sh mark nonsense >/dev/null 2>&1; echo $?)" "2" "mark rejects an unknown check"
rm -rf "$D"
assert_contains "$(cat "$REPO/scripts/run-tests.sh")" "commit-gate.sh\" mark tests" "run-tests.sh stamps the tests it ran"
assert_contains "$(cat "$REPO/scripts/verify.sh")" "commit-gate.sh\" mark verify" "verify.sh stamps a verify run"
assert_contains "$(cat "$REPO/README.md")" "git log --grep '^Verified: none'" "README shows how to list unverified changes"
assert_contains "$(cat "$REPO/.claude/skills/core-rules/SKILL.md")" "commit-gate.sh stamp" "core-rules: commits carry the stamp"
assert_eq "$(grep -rlE -- '-m "Verified' "$REPO/.claude/commands" "$REPO/scripts" | wc -l | tr -d ' ')" "0" "no command writes Verified: as a separate -m paragraph"
assert_contains "$(cat "$REPO/.claude/commands/dp-build.md")" '--trailer "Verified: none"' "commands write trailers with --trailer"
assert_contains "$(tail -5 "$REPO/tests/run.sh")" "commit-gate.sh mark tests" "DevPilot's own suite stamps Verified: tests"
assert_contains "$(cat "$REPO/project.config.md")" "commit_gate: enforce" "DevPilot's own repo enforces the commit gate"
assert_contains "$(cat "$REPO/.github/workflows/ci.yml")" "Verified trailers (report only)" "CI reports PR commits without a Verified: trailer"

echo "== review.sh — independent code review =="
D=$(sandbox)
( cd "$D" && mkdir -p .claude/skills/review-checklist .devpilot/rules src docs/requirements docs/reviews && printf 'base rule\n' > .claude/skills/review-checklist/SKILL.md \
  && echo ng > .devpilot/rules/angular.md && echo py > .devpilot/rules/python.md && echo ours > REVIEW.md && echo 1.0.0 > VERSION && echo a > src/list.ts && printf '.devpilot/logs/\n' > .gitignore \
  && git add -A && git commit -qm base && git branch -M develop && git checkout -qb feature/r1 && echo b >> src/list.ts && echo '{}' > package-lock.json && echo spec > docs/requirements/r1.md && git add -A && git commit -qm "feat: list" )
rv() { ( cd "$D" && bash scripts/review.sh "$@" 2>&1 ); }
OUT=$(rv packet r1 --spec docs/requirements/r1.md); assert_code "$?" "0" "review packet is built"
assert_contains "$OUT" "TIER=single" "a small, ordinary change gets one reviewer"
PK="$D/.devpilot/logs/review/r1"
assert_contains "$(cat "$PK/diff.patch")" "+b" "packet carries the diff"
assert_eq "$(grep -c package-lock "$PK/diff.patch")" "0" "lockfiles are left out of the diff"
assert_contains "$(cat "$PK/PACKET.md")" "package-lock.json" "…and listed, not hidden"
assert_eq "$(cat "$PK/rules/REVIEW.md")" "ours" "packet carries REVIEW.md"
assert_eq "$([ -f "$PK/rules/rules-angular.md" ] && [ ! -f "$PK/rules/rules-python.md" ] && echo ok)" "ok" "only the rules of the touched stack"
assert_eq "$(ls "$PK/spec")" "docs-requirements-r1.md" "packet carries the spec"
( cd "$D" && echo c >> src/list.ts ); rv packet r1 >/dev/null; assert_code "$?" "2" "packet refuses uncommitted source"
( cd "$D" && git checkout -q src/list.ts && mkdir -p src/auth && echo x > src/auth/guard.ts && git add -A && git commit -qm "feat: guard" )
assert_contains "$(rv packet r1)" "TIER=full" "a sensitive path gets the full review"
( cd "$D" && git reset -q --hard HEAD~1 && printf 'x.innerHTML = name;\n' >> src/list.ts && git commit -qam "feat: html" )
assert_contains "$(rv packet r1)" "sensitive code: innerHTML" "sensitive code gets the full review"
( cd "$D" && git reset -q --hard HEAD~1 && i=0; while [ $i -lt 200 ]; do echo "l$i"; i=$((i+1)); done >> "$D/src/list.ts"; cd "$D" && git commit -qam "feat: long" )
assert_contains "$(rv packet r1)" "TIER=full" "a long diff gets the full review"
( cd "$D" && git reset -q --hard HEAD~1 && echo "weaker" > .claude/skills/review-checklist/SKILL.md && git commit -qam "chore: rule" )
OUT=$(rv packet r1); assert_contains "$OUT" "TIER=full" "editing a check gets the full review"
assert_eq "$(cat "$PK/rules/review-checklist.md")" "base rule" "reviewers get the base branch's rule, not the edited one"
( cd "$D" && git reset -q --hard HEAD~1 ); rv packet ../x >/dev/null; assert_code "$?" "2" "packet refuses a slug that leaves its folder"
rv packet r1 --base nosuch >/dev/null; assert_code "$?" "2" "packet needs a base branch"
# what a change could do to hide from its reviewers
( cd "$D" && echo 'eval(x)' > src/تسجيل.ts && git add -A && git commit -qm "feat: ar" ); OUT=$(rv packet r1)
assert_contains "$(cat "$PK/diff.patch")" "eval(x)" "a file with a non-ASCII name is in the diff"
assert_contains "$OUT" "TIER=full" "…and is judged like any other"
( cd "$D" && git reset -q --hard HEAD~1 && echo '*.ts -diff' > .gitattributes && echo 'plain' >> src/list.ts && git add -A && git commit -qm "feat: attr" ); OUT=$(rv packet r1)
assert_contains "$(cat "$PK/diff.patch")" "+plain" ".gitattributes cannot turn source into a binary file"
assert_contains "$OUT" "TOUCHED=yes" "…and editing it is called out"
( cd "$D" && git reset -q --hard HEAD~1 && git mv src/list.ts docs/list.md && git commit -qm "docs: move" ); rv packet r1 >/dev/null
assert_contains "$(cat "$PK/files.txt")" "(deleted)" "a move shows the file that is gone"
( cd "$D" && git reset -q --hard HEAD~1 && printf '#!/bin/sh\nexit 0\n' > scripts/rules-guard.sh && git commit -qam "chore: guard" )
assert_contains "$(rv packet r1)" "TOUCHED=yes" "a branch that disarms the guard is still caught, by the base branch's copy"
( cd "$D" && git reset -q --hard HEAD~1 && mkdir -p src/generated && echo 'const evil = 1;' > src/generated/x.ts && git add -A && git commit -qm "feat: gen" ); rv packet r1 >/dev/null
assert_contains "$(cat "$PK/diff.patch")" "evil" "hand-written code in generated/ is shown"
( cd "$D" && git reset -q --hard HEAD~1 && echo '{"resolved": "https://evil.example/x.tgz"}' > package-lock.json && git commit -qam "chore: lock" ); OUT=$(rv packet r1)
assert_contains "$(cat "$PK/PACKET.md")" "https://evil.example" "a lockfile that downloads from elsewhere is called out"
( cd "$D" && git reset -q --hard HEAD~1 && printf '{"a": {"resolved": "git+ssh://git@evil.example/a.git"},\n"funding": {\n"url": "https://github.com/sponsors/x"}}\n' > package-lock.json && git commit -qam "chore: lock" ); rv packet r1 >/dev/null
assert_contains "$(cat "$PK/PACKET.md")" "git+ssh://git@evil.example" "…over any protocol"
assert_eq "$(grep -c 'github.com' "$PK/PACKET.md")" "0" "…but a sponsor link is no alarm"
lock() { ( cd "$D" && git reset -q --hard HEAD~1 && mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$1" && git add -A && git commit -qm "chore: lock" ); OUT=$(rv packet r1); }
for L in '"funding": {}, "resolved": "https://evil.example/x.tgz"' '"resolved": "https:\/\/evil.example/x.tgz"' '"resolved": "HTTPS://evil.example/x.tgz"' '"resolved": "git@evil.example:a.git"' \
  '"resolved": "https:\u002f\u002fevil.example/x.tgz"' '"resolved": "https:/evil.example/x.tgz"' '"resolved": "evil/pkg#abc"' '"resolved" : "evil/pkg#abc"' $'"resolved":\n"evil/pkg#abc"' '"r\u0065solved": "evil/pkg"' \
  '"resolved": "https:evil.example/x?https://registry.npmjs.org/"' '"resolved": "https://registry.npmjs.org@evil.example/x"' '"version": "github:evil/pkg"' '"dependencies": {"b": "evil/pkg"}' '"peerDependencies": {"url": "https://evil.example/b.tgz"}' '"requires": {"b": "evil/pkg"}' '"somethingNew": "https://evil.example/b.tgz"' '"version": "file:../../outside/evil.tgz"' '"link": true, "resolved": "nowhere"' '"resolved": "x", }'; do
  lock package-lock.json "{\"packages\": {\"node_modules/a\": {$L}}}"
  assert_contains "$OUT" "package-lock.json adds links to" "a foreign download is seen however it is written: $L"
done
lock package-lock.json '{"dependencies": {"bin": {"version": "1.0.0", "resolved": "https://evil.example/x.tgz"}}}'; assert_contains "$OUT" "evil.example" "…also for a package called bin"
for L in 'evil/pkg#abc' 'evil/pkg#semver:1' 'https:evil.example/x.tgz' 'https://registry.yarnpkg.com.evil.example/x.tgz' 'https:\/\/evil.example/x.tgz' 'https:\U0000002f/evil.example/x.tgz'; do
  lock yarn.lock "$(printf 'a@1:\n  resolved "%s"' "$L")"; assert_contains "$OUT" "yarn.lock adds links to" "…in a yarn.lock too: $L"
done
lock yarn.lock "$(printf 'a@1:\n  "resolved" "evil/pkg#abc"')"; assert_contains "$OUT" "yarn.lock adds links to" "…with a quoted key"
lock yarn.lock "$(printf 'a@1:\n  resolved "https://registry.yarnpkg.com/a/-/a-1.tgz#abc"\n  integrity sha512-x')"; assert_contains "$OUT" "TIER=single" "the usual yarn registry is no alarm"
lock pnpm-lock.yaml 'resolution: {integrity: x, tarball: "https:\/\/evil.example/x.tgz"}'; assert_contains "$OUT" "pnpm-lock.yaml adds links to" "…and in a pnpm-lock.yaml"
lock pnpm-lock.yaml 'resolution: {integrity: x, tarball: https:evil.example/x.tgz}'; assert_contains "$OUT" "pnpm-lock.yaml adds links to" "…also without slashes"
lock poetry.lock 'markers = "python_version < \"3.8\""'; assert_contains "$OUT" "TIER=single" "a quoted marker in a poetry.lock is no alarm"
lock packages.lock.json '{"dependencies": {"net10.0": {"A": {"type": "Direct", "resolved": "1.2.3"}}}}'; assert_contains "$OUT" "TIER=single" "a NuGet lockfile with plain versions is no alarm"
lock web/package-lock.json '{"packages": {"": {"workspaces": ["packages/*"], "dependencies": {"b": "^1.0.0", "c": "npm:d@1"}}, "node_modules/b": {"version": "1.0.0", "resolved": "https://registry.npmjs.org/b/-/b.tgz", "license": "(MIT OR CC0/1)", "bin": {"b": "bin/b.js"}, "bundleDependencies": ["@x/y"], "engines": {"node": ">=18"}, "peerDependencies": {"p": "^1 || ^2"}, "funding": [{"url": "https://github.com/sponsors/b"}, "https://b.example"]}, "node_modules/s": {"resolved": "../src", "link": true}, "packages/app": {"dependencies": {"s": "file:../../../src"}}}}'
assert_contains "$OUT" "TIER=single" "a lockfile in a subfolder: registry, sponsor link and workspace folder are no alarm"
( cd "$D" && git reset -q --hard HEAD~1 && echo 'class A { void G() { Process.Start("sh"); } }' > src/A.g.cs && git add -A && git commit -qm "feat: g" ); OUT=$(rv packet r1)
assert_contains "$OUT" "sensitive code: Process.Start" "a .g.cs without a generator's header is read like any code"
( cd "$D" && git reset -q --hard HEAD~1 && printf '{"a": {\n"resolved": "https://registry.npmjs.org/a/-/a.tgz"},\n"b": {"resolved": "src", "link": true}}\n' > package-lock.json && git commit -qam "chore: lock" )
assert_contains "$(rv packet r1)" "TIER=single" "the usual registry and a workspace folder are no alarm"
UTF=$(locale -a 2>/dev/null | grep -iE '^(C|en_US)\.utf-?8$' | sed -n 1p)
( cd "$D" && git reset -q --hard HEAD~1 && printf '{"a": {\n"x": "caf\351",\n"resolved": "https://evil.example/\351.tgz"}}\n' > package-lock.json && git commit -qam "chore: lock" )
assert_contains "$(LC_ALL="${UTF:-C}" rv packet r1)" "evil.example" "one invalid byte does not end the lockfile check"
( cd "$D" && git reset -q --hard HEAD~1 && printf '// caf\351\nclass E { void G() { Process.Start("sh"); } }\n' > src/E.cs && git add -A && git commit -qm "feat: e" )
assert_contains "$(LC_ALL="${UTF:-C}" rv packet r1)" "sensitive code: Process.Start" "…nor the look for risky calls"
( cd "$D" && git reset -q --hard HEAD~1 && printf '// generated\nclass E { void G() { Process.Start("sh"); } }\n' > src/E.Designer.cs && git add -A && git commit -qm "feat: d" ); OUT=$(rv packet r1)
assert_contains "$OUT" "TIER=full" "a risky call in a file that says it is generated gets the full review"
assert_contains "$(cat "$PK/PACKET.md")" "read this file: it calls Process.Start" "…and the packet points at it"
for F in Big.g.cs 1_Init.Designer.cs; do
  ( cd "$D" && git reset -q --hard HEAD~1 && { echo '// <auto-generated />'; awk 'BEGIN { for (i = 0; i < 9000; i++) print "// line number " i " of the generated file" }'; } > "src/$F" && git add -A && git commit -qm "feat: gen" ); rv packet r1 >/dev/null
  assert_eq "$(grep -c 'of the generated file' "$PK/diff.patch")" "0" "a big generated file stays out of the diff: $F"
done
( cd "$D" && git reset -q --hard HEAD~1 && git update-ref refs/remotes/origin/main develop && sed 's/^base_branch:.*/base_branch: x-base/' project.config.md > t && mv t project.config.md && git commit -qam "chore: base" ); rv packet r1 >/dev/null; assert_code "$?" "2" "a change cannot choose the base it is compared with"
( cd "$D" && git reset -q --hard HEAD~1 && git update-ref -d refs/remotes/origin/main )
# gate: an approval of exactly this code
W0=$(mktemp -u)   # copies of the report stay outside the repository: an extra file there fails the gate by itself
SHA=$(git -C "$D" rev-parse HEAD)
report() { printf '**Rating:** %s\n**Reviewed commit:** %s\n\n%b' "$1" "$2" "${3:-None.\\n}" > "$D/docs/reviews/r1.md"; rv seal docs/reviews/r1.md >/dev/null 2>&1; }
rv gate docs/reviews/none.md >/dev/null; assert_code "$?" "1" "gate: no report → red"
report "APPROVED / CHANGES REQUESTED" "$SHA"; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: the unfilled template is not an approval"
report "CHANGES REQUESTED" "$SHA"; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: changes requested → red"
report "APPROVED" "<COMMIT>"; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: no reviewed commit → red"
report "APPROVED" "$SHA" '| 🔴 Important | `a:1` | bug | why | open |\n'; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: APPROVED with an open 🔴 → red"
report "APPROVED" "$SHA" '| 🔴 Important | `a:1` | must be fixed in v2 | why | open |\n'; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: only the Status column closes a 🔴"
report "APPROVED" "$SHA" '| 🔴 Important | `a:1` | bug | why | fixed in '"$(cut -c1-9 <<< "$SHA")"' |\n| 🟡 Nit | `a:2` | x | y | optional |\n'
rm -rf "$D/.git/devpilot"; OUT=$(rv gate docs/reviews/r1.md); assert_code "$?" "1" "gate: an approval nobody sealed here is not an approval"
assert_contains "$OUT" "came with the branch" "…and says why"
rv seal docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "seal: needs a packet built here for that commit"
( cd "$D" && echo x > 'src/q"q.ts' && git add -A && git commit -qm "feat: q" ); rv packet r1 >/dev/null 2>&1; assert_code "$?" "2" "packet refuses a name it cannot show"
cp "$D/docs/reviews/r1.md" "$W0.md"; report "APPROVED" "$(git -C "$D" rev-parse HEAD)"; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "…and a refused packet cannot be sealed into an approval"
( cd "$D" && git reset -q --hard HEAD~1 ); mkdir -p "$D/docs/reviews"; mv "$W0.md" "$D/docs/reviews/r1.md"
rv packet r1 >/dev/null; rv seal docs/reviews/r1.md >/dev/null; assert_code "$?" "0" "seal records the finished report"
OUT=$(rv gate docs/reviews/r1.md); assert_code "$?" "0" "gate: approved, 🔴 fixed → green"
for ST in "fixed in next sprint" "fixed in abc1234"; do cp "$D/docs/reviews/r1.md" "$W0.md"; sed "s/fixed in [0-9a-f]*/$ST/" "$W0.md" > "$D/docs/reviews/r1.md"; rv seal docs/reviews/r1.md >/dev/null; OUT=$(rv gate docs/reviews/r1.md 2>&1); assert_contains "$OUT" "open 🔴" "gate: '$ST' does not close a 🔴"; mv "$W0.md" "$D/docs/reviews/r1.md"; done
report "CHANGES REQUESTED" "$SHA"; ( cd "$D" && sed 's/CHANGES REQUESTED/APPROVED/' docs/reviews/r1.md > t && mv t docs/reviews/r1.md ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: a rejection edited into an approval is refused"
report "NOT APPROVED" "$SHA"; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: NOT APPROVED is not APPROVED"
report "APPROVED" "$SHA" '| **🔴 Important** | `a:1` | bug | why | open |\n'; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: a bold 🔴 row is still a finding"
report "APPROVED" "$SHA"; ( cd "$D" && mkdir -p docs/tasks/K-1 && echo 'class B {}' > docs/tasks/K-1/B.cs && git add docs/tasks && git commit -qm "docs: task" ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: code in docs/tasks/ is code"
( cd "$D" && git reset -q --hard HEAD~1 && mkdir -p docs/tasks/K-1-evidence && echo x > docs/tasks/K-1-evidence/a.webp && git add docs/tasks && git commit -qm "docs: evidence" ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "0" "gate: a .webp screenshot is evidence, not code"
( cd "$D" && git reset -q --hard HEAD~1 )
report "✅ APPROVED" "$SHA" '| 🟡 Nit | `a:1` | was 🔴, downgraded | why | optional |\n'; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "0" "gate: only the Severity column makes a row a 🔴"
( cd "$D" && git mv src/list.ts docs/list.md && git commit -qm "docs: move" ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: source moved into docs/ after the review → red"
( cd "$D" && git reset -q --hard HEAD~1 && echo 1.1.0 > VERSION && git add -A && git commit -qm "chore(release): bump" ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "0" "gate: a version bump and documents keep the approval"
( cd "$D" && echo late > src/late.ts ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: uncommitted source was never reviewed"
( cd "$D" && git add -A && git commit -qm "feat: late" ); OUT=$(rv gate docs/reviews/r1.md); assert_code "$?" "1" "gate: source changed after the review → red"
assert_contains "$OUT" "src/late.ts" "gate names the unreviewed file"
( cd "$D" && git reset -q --hard HEAD~1 && printf '{\n  "version": "1.0.0",\n  "dependencies": {}\n}\n' > package.json && git add -A && git commit -qm "chore: pkg" ); ( cd "$D" && echo 1.0.0 > VERSION && printf '{\n  "version": "1.0.0",\n  "packages": {\n    "": {\n      "version": "1.0.0"\n    },\n    "node_modules/y": {\n      "version": "3.0.0"\n    }\n  }\n}\n' > package-lock.json && git add -A && git commit -qm "chore: lock" ); rv packet r1 >/dev/null; report APPROVED "$(git -C "$D" rev-parse HEAD)"
( cd "$D" && bash scripts/version.sh bump 1.1.0 >/dev/null 2>&1 && bash scripts/version.sh files | xargs git add && git commit -qm "chore: bump" )
assert_eq "$(git -C "$D" status --porcelain package-lock.json)" "" "version.sh files lists the lockfile a bump rewrites"; rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "0" "gate: only the version lines of package.json and its lockfile changed → green"
( cd "$D" && sed 's/3.0.0/2.0.0/' package-lock.json > t && mv t package-lock.json && git commit -qam "chore: dep" ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: another version of a dependency is not a version bump"
( cd "$D" && git reset -q --hard HEAD~1 )
( cd "$D" && sed -i.bak 's/"dependencies": {}/"dependencies": {"evil":"1"}/' package.json && rm package.json.bak && git commit -qam "chore: dep" ); rv gate docs/reviews/r1.md >/dev/null; assert_code "$?" "1" "gate: a dependency added after the review → red"
rm -rf "$D"
for F in dp-build dp-pr dp-hotfix; do assert_contains "$(cat "$REPO/.claude/commands/$F.md")" "prompts/team/lead-review.md" "$F sends the change to independent reviewers"; done
for F in dp-build dp-pr; do assert_contains "$(cat "$REPO/.claude/commands/$F.md")" "review.sh gate" "$F ties the approval to the reviewed commit"; done
assert_contains "$(cat "$REPO/.claude/skills/auto-merge/SKILL.md")" "review.sh gate" "auto-merge checks the review gate"
OLDTAG=$(grep -rlE --exclude-dir=logs '🟢 (\*\*)?Nit|APPROVED WITH WARNINGS|🔴 (\*\*)?(CRITICAL|BLOCKER)' "$REPO/.claude" "$REPO/.devpilot" "$REPO/README.md" "$REPO/CLAUDE.md" 2>/dev/null | grep -vE '/egm|spec-review' | tr '\n' ' ')
assert_eq "${OLDTAG:-none}" "none" "one set of code-review labels and verdicts everywhere"
D=$(sandbox); ( cd "$D" && bash "$REPO/install.sh" --update >/dev/null 2>&1 )
assert_eq "$([ -f "$D/REVIEW.md" ] && [ -f "$D/scripts/review.sh" ] && [ -f "$D/.claude/agents/review-verifier.md" ] && echo ok)" "ok" "--update brings REVIEW.md, review.sh and the reviewers"
( cd "$D" && echo "our rule" >> REVIEW.md && bash "$REPO/install.sh" --update >/dev/null 2>&1 ); assert_contains "$(cat "$D/REVIEW.md")" "our rule" "--update keeps the team's REVIEW.md"
rm -rf "$D"

echo "== review-metrics.sh — review the reviewers =="
D=$(sandbox)
NOW=$(date +%s); DAY=86400
gc() {  # gc <days-ago> <message> — commit everything at that date
  local t=$((NOW - $1 * DAY))
  ( cd "$D" && git add -A && GIT_AUTHOR_DATE="@$t +0000" GIT_COMMITTER_DATE="@$t +0000" git -c commit.gpgsign=false commit -qm "$2" --no-verify )
}
( cd "$D" && mkdir -p src docs/reviews && echo 0 > src/fees.ts && echo 0 > src/tax.ts && echo 0 > src/raffle.ts && echo 0 > src/old.ts )
gc 60 "chore: base"; ( cd "$D" && git branch -M develop )
( cd "$D" && echo 1 >> src/fees.ts && printf '# Review\n🟡 Nit — src/other.ts:3\n' > docs/reviews/fees.md ); gc 30 "feat(fees): transfer fees (#10)"
( cd "$D" && echo 1 >> src/tax.ts && printf '# Review\n🔴 Important — src/tax.ts:9 — rounding\n' > docs/reviews/tax.md ); gc 29 "feat(tax): VAT (#11)"
( cd "$D" && echo 1 >> src/raffle.ts ); gc 28 "feat(raffle): draw (#12)"
( cd "$D" && echo 1 >> src/old.ts ); gc 50 "feat(old): legacy (#9)"
( cd "$D" && echo 2 >> src/fees.ts ); gc 25 "fix(fees): rounding on large amounts"
( cd "$D" && echo 2 >> src/tax.ts ); gc 27 "fix(tax): VAT on zero-rated items"
RSHA=$(cd "$D" && git log --format=%H --grep='draw (#12)' -1)
( cd "$D" && t=$((NOW - 20 * DAY)) && GIT_AUTHOR_DATE="@$t +0000" GIT_COMMITTER_DATE="@$t +0000" git -c commit.gpgsign=false revert --no-edit "$RSHA" >/dev/null 2>&1 )
( cd "$D" && echo 2 >> src/old.ts ); gc 10 "fix(old): long after the merge"
OUT=$(cd "$D" && bash scripts/review-metrics.sh "90 days ago"); RC=$?
assert_code "$RC" "0" "review-metrics runs on plain git history"
assert_contains "$OUT" "PRs merged: 4" "every merged PR in the window is counted"
assert_contains "$OUT" "| #10 |" "a fix touching a merged PR's files within the window is a slip"
assert_contains "$(printf '%s\n' "$OUT" | grep '| #10 |')" "not flagged" "…and the review that missed it is named"
assert_contains "$(printf '%s\n' "$OUT" | grep '| #11 |')" "| flagged |" "a slip the review did mention counts as flagged"
assert_contains "$(printf '%s\n' "$OUT" | grep '| #12 |')" "reverted" "a reverted PR is reported"
assert_contains "$(printf '%s\n' "$OUT" | grep '| #12 |')" "no review report" "a PR merged without a review report says so"
assert_eq "$(printf '%s\n' "$OUT" | grep -c '| #9 |')" "0" "a fix outside the window (--days) is not a slip"
assert_contains "$(cd "$D" && bash scripts/review-metrics.sh "90 days ago" --days 60)" "| #9 |" "--days widens the window"
assert_contains "$OUT" "not flagged by review: 2" "the summary counts the misses"
assert_code "$(cd "$D" && bash scripts/review-metrics.sh --days x >/dev/null 2>&1; echo $?)" "2" "--days needs a number"
assert_code "$(cd "$D" && bash scripts/review-metrics.sh --base nosuch >/dev/null 2>&1; echo $?)" "2" "an unknown base branch fails clearly"
rm -rf "$D"
assert_contains "$(cat "$REPO/.devpilot/process.md")" "Review the reviewers" "process.md documents what to do with a miss"
assert_contains "$(cat "$REPO/.devpilot/process.md")" "≥ 2 PRs" "a candidate rule must recur before it is added"
assert_contains "$(cat "$REPO/.claude/skills/core-rules/SKILL.md")" "## Pruning" "core-rules has a Pruning section"
assert_contains "$(cat "$REPO/.claude/commands/dp-release.md")" "review-metrics.sh" "a release runs review-metrics and prunes"

echo "== devpilot-config.sh get — values written by the installer template =="
D=$(sandbox)
( cd "$D" && mkdir -p .devpilot && printf "VERIFY_FE_URL=\"\"                       # e.g. http://localhost:4200\nVERIFY_TIMEOUT=\"120\"   # seconds\nVERIFY_FE_CMD='npm --prefix web start'\nJIRA_API_TOKEN=abc#def\nNOTE=\"it's # not a comment\"\n" > .devpilot/config.sh )
assert_eq "$(cd "$D" && bash scripts/devpilot-config.sh get verify_fe_url)" "" "an empty value with a trailing comment reads as empty"
assert_eq "$(cd "$D" && bash scripts/devpilot-config.sh get verify_timeout)" "120" "a quoted value with a trailing comment reads without the comment"
assert_eq "$(cd "$D" && bash scripts/devpilot-config.sh get verify_fe_cmd)" "npm --prefix web start" "a single-quoted value keeps its spaces"
assert_eq "$(cd "$D" && bash scripts/devpilot-config.sh get jira_api_token)" "abc#def" "a # inside a token is kept"
assert_eq "$(cd "$D" && bash scripts/devpilot-config.sh get note)" "it's # not a comment" "a # inside quotes is kept"
assert_eq "$(cd "$D" && bash scripts/devpilot-config.sh get missing_key)" "" "a missing key reads as empty"
rm -rf "$D"

echo "== DevPilot release metadata =="
V=$(cat "$REPO/VERSION")
assert_contains "$(cat "$REPO/CHANGELOG.md")" "## [$V]" "CHANGELOG.md has a section for VERSION $V (release notes)"
assert_contains "$(cat "$REPO/README.md")" "version-$V-blue" "README badge shows VERSION $V"
[ -f "$REPO/LICENSE" ] && ok "LICENSE file present" || no "LICENSE file present"

echo ""
echo "── Results: $PASS passed, $FAIL failed ──"
# Verification stamp for DevPilot's own commits: `Verified: tests` means this suite passed on the tree.
( cd "$REPO" && bash scripts/commit-gate.sh mark tests "$([ "$FAIL" -eq 0 ] && echo pass || echo fail)" ) 2>/dev/null || true
[ "$FAIL" -eq 0 ]
