# REVIEW.md — what a code review of this repository looks for

Read by DevPilot's reviewers (`review-*` agents), by Claude Code's `/code-review` and by Claude Code Review on
GitHub, always from the base branch. Only review rules belong here; how to build and work is in `CLAUDE.md`.
This file is yours: edit it, DevPilot updates keep your version.

## What 🔴 Important means here
A change that would lose or corrupt data, expose someone else's data, charge or pay a wrong amount, break a
current API consumer, fail an acceptance criterion, or ship behaviour with no test. Everything else is at most
a 🟡 Nit.

## Always check
- A new or changed endpoint: authorization, **ownership of the record**, input validation, a test for the refused case.
- A migration: works with the version now in production (expand → contract), and has been scripted.
- An API change: OpenAPI spec and generated client are in the same PR.
- Money, dates, quantities: exact types, time zone, rounding, zero and negative values.
- Logs and errors: no secret, token or personal data.

## Do not report
- Formatting, import order, anything the linter, compiler or CI already fails on.
- Generated code, lockfiles, `docs/tasks/*-evidence/`.
- Style preferences with no rule in `.devpilot/rules/`.

## Volume
At most five 🟡 Nits; say how many more there were. On a second review of the same PR, only 🔴 and what changed.

## Evidence
Every finding names `file:line` and the failure: these inputs → this wrong result. A behaviour claim is checked
in the code, not guessed from a name.
