---
name: core-rules
description: "DevPilot's non-negotiable rules for every agent: autonomy, spec-first, scope, typing, verification, process logging."
when_to_use: "Read once when a DevPilot agent starts or a /dp-* command runs."
user-invocable: false
---
# Core Rules — the essentials every agent follows

> Every `team-*` agent has this preloaded (frontmatter `skills:`) — never read it again. A main session
> running a `/dp-*` command reads it once.
> Stack-specific rules live in `.devpilot/rules/<stack>.md` — read only yours.

1. **No pauses.** Make reasonable assumptions; document them. Never ask
   "should I continue?". In autonomous runs (`/dp-deliver`, `merge_policy: auto`) **never
   pause for the user to manually test, verify, review, or approve before merging** —
   the `team-qa` agent + automated suite are the test gate, and `auto-merge` is the
   merge gate. The only legitimate stop is a gray-zone dedup question or a red gate the
   bounded auto-fix loop can't clear.
2. **One concern per commit.** Conventional message: `feat|fix|chore(scope): …`, ending with the
   **verification stamp** of what actually ran on that tree — `bash scripts/commit-gate.sh stamp`
   prints it (`Verified: verify, tests, code-review`, or `Verified: none`). Never write a check
   that didn't run. `none` gets a second trailer: `Unverified-Reason: <why>`.
3. **Tests live next to the code** and cover the happy path + one edge/error
   branch for each acceptance criterion you implement.
4. **No secrets in code.** Use environment configuration.
5. **No dead code / commented-out blocks.** Git remembers.
6. **No magic numbers or strings.** Extract named constants.
7. **Strong typing.** No `any`/untyped escapes; declare return types.
8. **Stay in scope.** Touch only files the plan names for your layer.
9. **Always end with verification** — run the stack's build + tests through
   `bash scripts/run-tests.sh` (full log to disk, only failures in context —
   `token-lean-testing`), then run the change itself (`verify-change`); never leave the build red.
10. **Reach for heavier skills on demand only** — `self-heal` on a failure,
    `security-scan` on auth/input handling, `architecture-guard` on structural
    change, `angular-*` / `dotnet-*` / `python-*` / `efcore-sqlserver` / `api-contract` when
    writing that layer. Don't pre-load them.
11. **Process logging — two altitudes, no echo.** The blow-by-blow lives in the
    repo, not the ticket:
    - **`docs/tasks/<KEY>.md`** is the live per-step log — append who/what/when,
      decisions, and deviations as you go. This is the durable, diffable audit.
    - **The tracker item gets exactly three routine comments:** **planned** (verdict,
      ACs, scope), **start** (branch, sprint) and **merged** (version, PR link — posted
      by `close-delivery.sh`). Status transitions track real phases
      (`To Do → In Progress → Done`); the Epic and sprint close when their work is Done.
      `/dp-release` and `/dp-hotfix` add one more when it is live in production.
    - **No other progress comments** (added to a sprint, plan-complete, impl-complete, QA-passed) — they
      restate the PR and bury the summary. **Exception:** a **BLOCKED** state (spec, QA or
      hard failure) _is_ worth a comment: it's an exception, not narration.
    - Technical detail belongs in the **PR description**; the ticket links to it.

## Pruning — rules that are never pruned stop being read
Once per release (`/dp-release`), whoever cuts it reviews the guidance this file points to:
- **Reliability checklist** — `bash scripts/review-metrics.sh` and the review reports since the last
  release: drop an item that never triggered, or triggered and never caught anything; merge two
  items that always fire together. Keep the ones with an incident or PR in their `Origin`.
- **Rules and skills** — delete a rule nobody can point to a reason for, merge duplicates (the same
  rule in two skills drifts), and shorten whatever agents keep skimming past.
- A removal is a normal PR — reviewed by a human, because it edits the checks (`rules-guard.sh`).
