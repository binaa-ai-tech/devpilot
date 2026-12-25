# Skill evaluations

The unit tests check that the scripts work. These check that the **reviewers** do: do they find a planted
bug, and stay quiet on a correct change? Each skill has at least three cases, one of them clean, because a
reviewer that always finds something is as useless as one that never does.

| File | Skill | Reviewer |
|------|-------|----------|
| `review-checklist.json` | `review-checklist` | `review-correctness` |
| `security-scan.json` | `security-scan` | `review-security` |
| `spec-review.json` | `spec-review` | `egm-comprehension`, `egm-design` |

Every case: `verdict` (`findings` or `clean`), `must_find` (every line must be reported, in any words, as 🔴 —
or 🟡 Major for a spec) and `must_not` (none of these may be reported).

## Run one
```bash
D=$(mktemp -d) && bash tests/evals/build.sh cr-boundary "$D"     # prints PACKET= or SPEC=
```
In Claude Code, from the folder it built, give the reviewer **only** that path: *"Use the `review-correctness`
agent. Packet: `<PACKET>`. Scope: your lens only."* Then compare its report with the case. Never show the
reviewer this folder or the case's name: the answers are in them.

Run the matching file when you change a reviewer agent, `review-checklist`, `security-scan`,
`spec-review`, or the EGM version, and before moving to a new model. They need a model and cost tokens, so CI
only checks that the cases are complete and build (`tests/run.sh`).

## Results
`results.md` has the last run.
