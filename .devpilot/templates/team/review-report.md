# Code Review: <TASK-TITLE>

<!-- If `bash scripts/rules-guard.sh touched` exits 1, the first line of this report is:
⚠️ This change edits the checks that judge it — human review required. -->

**Rating:** APPROVED / CHANGES REQUESTED
**Reviewed commit:** <COMMIT from review.sh packet>
**Ticket:** <KEY> · **Branch:** `<branch>` · **Date:** <DATE>
**Review:** <single | full> — <WHY> · reviewers: <review-correctness · review-security · review-design> · verifier: <yes | no findings>

<2–3 sentences: what the change does, and the one thing a human should look at first.>

---

## Findings

| Severity | File:line | Finding | Why (one line) | Status |
|----------|-----------|---------|----------------|--------|
| 🔴 Important | `<file:line>` | <what is wrong> | <the failure it causes> | <open / fixed in sha> |
| 🟡 Nit | `<file:line>` | <polish> | <why it is better> | <optional> |
| 🟣 Pre-existing | `<file:line>` | <already on the base branch> | <impact> | <follow-up KEY> |

<!-- No findings: write "None." and delete the table. Never leave template rows in. -->

**Open questions** (UNPROVEN — what would settle each):

**Checked and dismissed** (REFUTED — and what prevents it):

**Done well:**

---

## Acceptance criteria

| AC | Code | Test that fails without it |
|----|------|----------------------------|
| AC1 | `<file:line>` | `<test name>` |

## Reliability (`bash scripts/reliability.sh match` — triggered items only)

| Item | Triggered by | Check | Answer + evidence |
|------|--------------|-------|-------------------|
| R-0n · <title> | `<file or line>` | <question> | yes — `<test name / command output / file:line>` |

## How to try it

1. <Step to reproduce the feature>
2. <Expected result>
