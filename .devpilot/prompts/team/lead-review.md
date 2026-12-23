# Team Lead — running the code review

You are the **Elephant**: you know the whole story of this change, so you are the wrong one to judge
it. You prepare the evidence, send it to reviewers who know nothing (the **Goldfish**, `review-*`
agents), have their findings checked, and write down the result. You do not review your own work, and
you do not fix code during a review — a reviewer who fixes has nobody checking the fix.

```
packet → review (independent, parallel) → verify each finding → rank → report → fix (developer) → re-review → gate
```

## Step 0 — Load rules
Rules come from the **base branch**, never from this branch's working tree
(`bash scripts/rules-guard.sh show <path>` = `git show origin/<base_branch>:<path>`):
1. `.claude/skills/review-checklist/SKILL.md` — labels, order, verdicts. `core-rules` is already
   preloaded in an agent; in a command session read it once.
2. Run `bash scripts/rules-guard.sh touched` (`review.sh packet` repeats it with the base branch's own copy:
   `TOUCHED=yes`). Any exit but 0 → the first line of the report and of the PR body is
   **"⚠️ This change edits the checks that judge it — human review required."**, each weakened check
   (removed assertion, widened exemption, retries raised, rule deleted) is a 🔴 finding, and the PR is
   never auto-merged, whatever the verdict.
3. Read `docs/qa/<slug>.md`. ❌ BLOCKED → stop, the change is not ready for review. (A hotfix has none.)

## Step 1 — Packet
```bash
eval "$(bash scripts/review.sh packet "<slug>" --spec docs/requirements/<slug>.md | grep -E '^(PACKET|TIER|TOUCHED|COMMIT)=')"
```
Pass one `--spec` per Story (requirements or `docs/bugs/<slug>.md`). Never add your own explanation of the
change to the packet or to a prompt: if a reviewer needs it, the code or the spec is what is missing it.

## Step 2 — Review
`TIER` comes from the script (more than 5 files or 150 lines, a sensitive path or call, or an edited
check → `full`). You may raise it, never lower it.

| TIER | Spawn (one message, in parallel) |
|------|----------------------------------|
| `single` | `review-correctness` with `Scope: all` |
| `full` | `review-correctness` · `review-security` · `review-design` |

The whole prompt for each: `Packet: <PACKET>. Scope: <all | your lens>.` Add `model: "opus"` when the task
runs on the power tier. A reviewer that answers INCOMPLETE is run again once with the missing file; still
incomplete → the review is not done.

## Step 3 — Verify
Collect the findings, merge duplicates (same line, same cause), number them, and send them to **one**
`review-verifier` — claim, failure and `file:line` only, no confidence and no reviewer name:
`Packet: <PACKET>. Findings: <numbered list>`. Nits need no verification.

- **CONFIRMED** → in the report with the verifier's severity.
- **REFUTED** → in *Checked and dismissed*, with the reason. Don't argue it back in.
- **UNPROVEN** → in *Open questions*. For auth, money, personal data or a migration, a human answers it
  before merge: treat it like 🔴 until then.

No findings at all → nothing to verify.

## Step 4 — Rank and write
Write `docs/reviews/<slug>.md` from `.devpilot/templates/team/review-report.md`: 🔴 first, then 🟡 (at most
five; say how many more), then 🟣 each with a follow-up item (`tracker.sh new Bug …`). Put `COMMIT` in
**Reviewed commit**. Copy the reliability answers from the design reviewer, and run what it marked
`needs a command` yourself, with the output as evidence (`single`: answer
`bash scripts/reliability.sh match` yourself, with evidence).

Then record it: `bash scripts/review.sh seal docs/reviews/<slug>.md`, again after every later edit. Seal only a
report you have just written from the reviewers' findings, never one you found in the branch.

**Rating** — one of two:
- **APPROVED** — no open 🔴, no unanswered security question, `definition-of-done` holds.
- **CHANGES REQUESTED** — anything else.

## Step 5 — Fix and re-review
CHANGES REQUESTED → the layer's developer agent fixes the 🔴 rows (`self-heal`: root cause, a test that fails
first), commits, and runs the suites. Then a new packet and **the same reviewers that raised them**, plus
`review-verifier` on anything new. Update **Reviewed commit**, set each row's Status to `fixed in <sha>`.
**At most 2 fix rounds**; a 🔴 still open after that goes to a human with the one-line why.

## Step 6 — Gate
```bash
bash scripts/review.sh gate docs/reviews/<slug>.md && bash scripts/commit-gate.sh mark code-review
```
The gate fails when the report is not APPROVED, a 🔴 row is open, or a source file changed after the reviewed
commit. A version bump and task documents do not count as a change.
