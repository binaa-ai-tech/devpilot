---
name: test-guard
description: "Enforcement gate: no changed source file ships without a test (scripts/test-guard.sh)."
when_to_use: "Before committing implementation work and at every merge gate."
user-invocable: false
---
# Test Guard — no untested change ships

**Highly recommended — load before every commit of implementation work and at
every merge gate.** `test-design` says what to test and how to derive the
cases; this is the *enforcement*: a mechanical check that
every changed source file has a covering test, run by `scripts/test-guard.sh`.

## When to run
- **Developers** — before the final commit of a layer's work:
  `bash scripts/test-guard.sh` (report mode).
- **Merge gates** — `/dp-build` review gate, `/dp-pr` local ladder, and the
  `auto-merge` ladder run it strict: `STRICT=1 bash scripts/test-guard.sh`
  — any gap blocks the merge.
- **QA** — confirm the guard is clean before issuing a PASS verdict.

## What counts as covered
A changed source file is covered when a test file **in the same language** that contains at
least one real test case either:
- is named after it exactly (`foo.ts → foo.spec.ts`, `Foo.cs → FooTests.cs`, `foo.py → test_foo.py`,
  `foo.go → foo_test.go`, `Foo.java → FooTest.java`) — `reorder-list.spec.ts` does not cover `order.ts`, and with two `utils.ts` in the repo the test must sit in the
  same folder or a folder of the same name; or
- really uses it: imports the module, folder included (TS / Python), or names the type (`new Foo(`, `Foo<…>` in C# / Java).
  A mention in a comment or a string does not count. An empty `describe` or a skipped case is not a test.

New files count before they are staged. The guard checks existence and use, not quality — pairing it with the mutation mindset
(`test-design`) is what makes the coverage real.

## Exemptions — explicit, never silent
The guard auto-exempts migrations, generated code, type-only files, config,
docs, styles, and entry points. Anything else that genuinely needs no test
goes in the durable list **`scripts/test-guard.exempt`**, one entry per line:

```
src/models/order.models.ts     # DTO interfaces only, no behaviour
src/models/*.enums.ts          # enums only
```

- A repo-relative path or a glob, then a mandatory `# reason`. An entry
  without a reason is warned about and exempts nothing.
- The list is reviewed like code: the exemption and its reason are in the
  diff. A justification written only in the PR description does not count.
- Prefer an exact path; a glob can hide logic added later.
- A build may add an entry, but the PR is then opened for a human and not merged automatically
  (`rules-guard.sh touched`).
- It is the exception, not the routine. Three new entries in one PR is a smell.
- `TEST_GUARD_EXEMPT=<file>` points the guard at another list.

## Hard rules
- Never "fix" a gap by renaming a file to look like a test, adding an empty
  test shell, or committing an assertion-free test — an empty test is worse
  than none because it reads as covered.
- Never weaken `STRICT=1` at a merge gate to get a PR through; fix the gap or
  document the exemption.
- A guard pass does **not** replace running the suite — it proves tests exist;
  the suite proves they pass.
