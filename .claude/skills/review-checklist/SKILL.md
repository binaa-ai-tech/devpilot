---
name: review-checklist
description: "DevPilot's code-review standard: what independent reviewers look for, what counts as a finding, severity labels, verdicts, clean-code and PR-hygiene rules."
when_to_use: "When the Team Lead reviews a diff, or a developer self-reviews before handoff."
user-invocable: false
---
# Code Review — the gate a defect must not pass

The standard the review is held to. **Who runs it:** the session that built the change never reviews
it — `.devpilot/prompts/team/lead-review.md` sends a packet to independent zero-context reviewers
(`review-correctness`, `review-security`, `review-design`), a `review-verifier` tries to disprove each
finding, and only what survives is reported. Developers use this page as a self-review before handoff.

## The bar
Approve a change that **clearly improves the codebase**, even when it is not perfect; never approve one
that makes it worse. Facts and written rules decide; personal taste does not. Review the diff, not the
description: every changed line, in the context of the file around it.

## The rules come from the base branch
A change must not be judged by rules it edited. Before reviewing:
```bash
bash scripts/rules-guard.sh touched            # exit 1 → the diff edits its own checks · 2 → it could not compare
bash scripts/rules-guard.sh show <path>        # = git show origin/<base_branch>:<path>
```
- Load every rule you review against with `rules-guard.sh show`, **never from the working tree**:
  `.claude/skills/**`, `.claude/commands/**`, `.claude/settings.json`, `.devpilot/rules/**`,
  `.devpilot/rules.md`, `.devpilot/reliability-checklist.md`, `CLAUDE.md`, `REVIEW.md`, the gate
  scripts, `.github/workflows/**` (full list: `rules-guard.sh list`). `review.sh packet` does this for
  the reviewers.
- If `touched` does not exit 0, the review starts with this line, and so does the PR body:
  **"⚠️ This change edits the checks that judge it — human review required."**
  Such a PR is never auto-merged (`auto-merge`).
- **A weakened check is a 🔴 finding** — a removed assertion, a widened exemption
  (`test-guard.exempt`, a broader glob), retries raised, a timeout stretched, a rule or checklist
  item deleted, a gate made non-blocking, an `Expected` result in `docs/feature-map.md` loosened.
  Say which check, and what it no longer catches.
- A file that is new on the branch has no base copy: read it as part of the diff, not as a rule.

## Review the diff in this order
1. **Design** — should this change exist, here, in this layer (`architecture-guard`)? If the answer is
   no, say so first; the details don't matter yet.
2. **Correctness** — every acceptance criterion met? Off-by-one, null, wrong branch, race, partial
   failure, callers of a changed signature.
3. **Scope** — only what the spec asks. Unrelated changes and over-engineering (an option, layer or
   abstraction nobody asked for) go back.
4. **Security** — `security-scan` over the diff: access, ownership, injection, secrets, dependencies.
5. **Tests** — every new behaviour has a test that **fails without the change**. No deleted, skipped or
   loosened test to go green. `test-guard` clean.
6. **Contract** — API changes additive or versioned; OpenAPI + Angular client regenerated in the same
   PR (`api-contract`).
7. **Performance & operability** — `performance` over queries / loops / rendering; errors handled and
   logged with context, no secrets or PII in logs.
8. **Readability** — names, comments (why, not what), docs still true, consistent with the file.
9. **Reliability checklist** — `bash scripts/reliability.sh match` reads
   `.devpilot/reliability-checklist.md` from the base branch and lists **only** the items this diff
   triggers (usually 3–10), each with what triggered it. Answer every one with evidence — a test
   name, a command and its output, or `file:line`. An item answered "no", or with no evidence, is a
   🔴 Important finding. Don't run the items that didn't trigger; the list is long on purpose.

`REVIEW.md` in the repo root holds what this project adds: what counts as Important here, what to
always check, what never to report. It wins over this page where they differ.

## Clean-code standards
- **Names reveal intent** (`elapsedDays`, not `d`); booleans read as questions (`isActive`);
  one word per concept.
- **Small functions, one job**, ≤ 3 parameters, no boolean "mode" flags; guard clauses over
  nesting; no hidden side effects.
- **No magic values, no dead or commented-out code**; comments explain *why*, not *what*.
- **Match the file** — its style, naming, and idioms. DRY real duplication, not coincidence.
- Errors handled explicitly; never swallowed by an empty `catch`.

## Refactoring discipline
- A refactor **never changes behavior**. Tests are green before and after; missing coverage is
  pinned first with characterization tests.
- Refactor commits (`refactor(scope): …`) are separate from feature/fix commits — never mixed.
- Refactor in service of the task or a tracked debt item, not as a detour.

## PR hygiene
- **Atomic, conventional commits** (`feat|fix|refactor|test|chore(scope): …`); each builds.
- **Small and single-purpose** — aim for < ~400 changed lines; larger → split.
- **PR body is the technical record** — what, why, how tested, risk, exemptions.
- CI green before review; no secrets, generated noise, or TODOs without a ticket.

## What is a finding
A finding names a failure: **these inputs or this state → this wrong result**, at `file:line`. No such
sentence, no finding. A reviewer reports 🔴 only at 80 % confidence or more, and checks the code around
the hunk first.

**Not findings:** what the linter, compiler or CI already catches · taste without a rule · a check
another layer already does · a hypothetical future need · a behaviour change the spec asks for.

## Finding format
Tag each finding, quote `file:line`, and say **why in one line** — the failure it causes, not the
rule it breaks:
- 🔴 **Important** — must fix before merge: a bug, a security hole, a missing test, a broken
  contract, a weakened check, a reliability item answered "no". Introduced or exposed by this diff.
- 🟡 **Nit** — optional polish; never blocks. At most five in a report.
- 🟣 **Pre-existing** — a real problem that was already on the base branch
  (`git show origin/<base>:<file>` / `git blame` shows it predates this change). Not the author's
  bug and never blocks this PR: open a follow-up item (`tracker.sh new Bug …`) and link it. If the
  diff makes it worse or newly depends on it, it is 🔴 Important instead.

```
🔴 Important — api/Orders/OrdersController.cs:42 — Why: the owner check is gone, so any signed-in user can read another customer's orders.
🟣 Pre-existing — api/Fees/FeeCalculator.cs:18 — Why: fees are computed in double and drift by a fil on large amounts; already on develop → MSK-91.
```
These are the only labels a code review uses — `security-scan`, `performance` and `architecture-guard`
use them too. Comment on the code, never on the person.
**Every escalation** — a 🔴, a send-back, a stop for a human — **states why in one line.**

## Outcome
- **APPROVED** — zero open 🔴; every triggered reliability item answered with evidence;
  Pre-existing findings have follow-up items. Proceed to PR/merge.
- **CHANGES REQUESTED** — any open 🔴. A developer fixes it, then the same reviewers look again
  (at most 2 rounds, then a human). Never merge around an Important finding.

An approval is of **one commit**: `bash scripts/review.sh gate docs/reviews/<slug>.md` fails when source
changed afterwards, and when the report is not the one sealed here (`review.sh seal`): a report that arrives with a branch,
or was edited in it, proves nothing.

## Rules
- Prefer the smallest fix that resolves the issue. The reviewer names it; the developer makes it.
- If you cannot understand a change quickly, that is a readability finding — ask for clearer code, not
  for an explanation in the review.
