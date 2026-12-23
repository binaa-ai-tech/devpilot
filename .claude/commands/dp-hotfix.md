---
description: "Emergency production fix from the deployed tag: SIT, a quick UAT check, PRD, merge back, postmortem."
argument-hint: "[KEY] <slug> [version]"
disable-model-invocation: true
---
# /dp-hotfix — Emergency production fix

Task + version: **$ARGUMENTS**
*(e.g. `/dp-hotfix MSK-99 fix-otp-expiry 1.0.1` — key, slug, version. No key → one is created;
no version → the next PATCH above production: `bash scripts/version.sh next patch --ref origin/main`)*

Expedited flow for production-critical bugs. Branches from the **deployed tag**, ships SIT → quick
UAT check → PRD through the CD pipeline, behind its approvals. Skips the backlog/sprint machinery — this is an emergency path.

## Flow
1. **Tracker item** — reuse the key, or create it:
   `KEY=$(bash scripts/tracker.sh new Bug "<summary>" "<impact + repro>" "" "hotfix,sev-p0")`,
   then `bash scripts/tracker.sh status "$KEY" "In Progress"`.
   Write the bug down in `docs/bugs/<slug>.md`: what happens, what should happen, how to reproduce it.
   That page is the spec the reviewer gets; commit it with the fix.
2. **Branch from the deployed tag** — `main` can hold work that is not live yet:
   ```bash
   bash scripts/git-flow.sh hotfix-start "$KEY" <slug>      # newest v* tag; after a rollback, or when it asks, add the tag that is live
   TAG=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo main)
   ```
3. **Implement** the minimal fix with the `team-dotnet` / `team-python` / `team-frontend` agent for the affected layer. Minimum diff —
   no refactoring under pressure. Follow the debugging method in `.claude/skills/self-heal/SKILL.md` (Part 0) first.
4. **Review:** confirm the diff is minimal, then one independent pass — `.devpilot/prompts/team/lead-review.md`
   with `review.sh packet <slug> --base "$TAG" --spec docs/bugs/<slug>.md` (a hotfix has no QA report; skip that
   check). An emergency is when a second pair of eyes pays most; it takes minutes.
   **The tag is older than DevPilot 6.4** (`scripts/review.sh` is not there)? Give one read-only agent the text of
   `git show origin/<base_branch>:.claude/agents/review-correctness.md`, `docs/bugs/<slug>.md` and
   `git diff "$TAG"...HEAD` — nothing else, and no explanation of yours.
5. **Ship through the pipeline** — push the branch; `devpilot-cd` builds it once → **SIT** (smoke)
   → **UAT approval** → **PRD approval** (`/dp-release` → *Reading the pipeline*). Tell the user to approve
   UAT once SIT is green, repeat the failing steps **once** on UAT, then approve PRD. Only the fix is
   checked there — no full sign-off round. Red → fix on the branch, never bypass. A tag from before 6.4 also
   carries the old pipeline, which has no UAT step for a hotfix: say so before anyone approves PRD, and check the fix on SIT.
   ```bash
   VERSION=${VERSION:-$(bash scripts/version.sh next patch --ref origin/main)}
   bash scripts/version.sh bump "$VERSION" >/dev/null && bash scripts/version.sh files | xargs git add
   git commit -m "chore(release): hotfix v$VERSION" --trailer "Verified: none" --trailer "Unverified-Reason: version files only" && git push -u origin hotfix/<key in lower case>-<slug>   # written out: the permission rule matches the text
   ```
6. **Finish after PRD is green** — tags the branch tip, the commit that is live, then brings it into `main` and `develop`:
   ```bash
   bash scripts/git-flow.sh hotfix-finish "$VERSION"     # tag, PR → main, PR → develop (re-run while PRs are pending)
   ```
   After a rollback `main` still holds the release that was pulled, so the PR can conflict on the version files:
   resolve it on the PR (`/dp-pr`) and keep the higher version. The tag is already set and does not move.
7. **Verify on production, then close:** `bash scripts/tracker.sh comment "$KEY" "🚑 Hotfix v<version>
   deployed · verified on PRD"` and `bash scripts/tracker.sh close "$KEY"`.
8. **Postmortem** — apply the incidents section of `.claude/skills/release-ops/SKILL.md`. Write a blameless
   postmortem to `docs/postmortems/<ticket>-<slug>.md` (timeline, root cause, action items),
   and turn each action item into a backlog Story via `/dp-plan`. Skip only for trivial
   internal-only blips.

## Rules
- A hotfix ALWAYS branches from the deployed tag — never `develop`, and never a `main` that is ahead of it.
- `develop` receives the fix through the back-merge PR `hotfix-finish` opens — never a direct push.

**Report:** item link (`bash scripts/tracker.sh url "$KEY"`), tag, production URL to verify, postmortem path.
