# Changelog

All notable changes to DevPilot. Versions follow [SemVer](https://semver.org); each `## [x.y.z]`
section becomes the GitHub Release notes when the `vx.y.z` tag is pushed
(`.github/workflows/release.yml`).

## [6.4.0] — 2026-12-22

### Read before you update
- **`STRICT=1 audit.sh` now fails (exit 2) when a scan could not run.** Before, a missing tool or an
  unreadable result passed. Install `pip-audit` for Python projects, and re-run
  `bash scripts/generate-ci.sh --force` so CI installs it.
- **`test-guard.sh` is stricter.** A test covers a file only when it is named after it exactly or really
  imports it. Files that passed by a similar name will now show up: add the test, or an entry with a reason in
  `scripts/test-guard.exempt` (a person then merges that PR).
- **More lands on a person's desk.** A PR that edits a rule, a gate, a workflow, `.npmrc`, `.gitattributes` or
  `test-guard.exempt` is opened but not merged automatically. That includes a hotfix. A PR whose head is no longer
  the reviewed commit is not merged either. Auto-merge that is already armed does not look again: disarm it before
  a new push. The scripts switch it off when they see that the head has moved.
- **Hotfixes now go through UAT** (one quick check of the fix). Existing pipelines keep the old SIT → PRD
  road until you run `bash scripts/generate-ci.sh --force`. A hotfix uses the files of the tag it starts from, so
  the new road and the new review apply once a release that contains 6.4.0 is live.
- **New prompts.** Only `feature/`, `hotfix/`, `release/` and `claude/` branches are pushed without a question (an
  existing `settings.json` keeps its own `git push -u origin *` until you remove it). Running an arbitrary
  command through `run-tests.sh cmd` and pushing to `main` / `develop` or with force now ask first or are
  denied. If your base branch has another name, add the same `ask` rules for it. A rule your team already
  put under `ask` or `deny` stays.
- The generated workflows use Node 24 actions: a self-hosted runner must be on a current version.

### Added
- **Independent code review.** The session that builds a change no longer reviews it. `review.sh packet`
  gives fresh, read-only reviewers the diff, the spec and the base branch's rules, and nothing else:
  `review-correctness`, `review-security` and `review-design`. `review-verifier` then tries to disprove
  each finding. A small, ordinary change gets one reviewer; a large or sensitive one gets all three.
  `review.sh gate` accepts an approval only for exactly the code that was reviewed, and only the report that
  was sealed where the review ran: one that arrives inside a PR, or was edited there, does not count.
- **`REVIEW.md`** in the repo root: what counts as Important in your project, and what never to report.
- **Elephant-Goldfish 0.2.0**, pinned to a reviewed commit, with `/dp-spec lite` for one small change.
  `sync-egm.sh --latest` says whether a newer release is out.
- **Skill evaluations** (`tests/evals`): planted bugs the reviewers must find, and correct changes they must
  leave alone.
- Descriptions and argument hints on all 11 commands. `/dp-release` and `/dp-hotfix` start only when a
  person types them.
- `security-scan` covers SSRF, path traversal, unsafe deserialization, CI workflows and AI features.
  `python-api` covers prompt injection and tool permissions.

### Changed
- Hotfixes branch from the **deployed tag** (`git-flow.sh hotfix-start <ticket> <slug> [tag]`), not from
  `main`, which can hold work that is not live yet. The new tag is the hotfix's own commit, so a release that was
  rolled back does not return with it.
- Accessibility target: **WCAG 2.2 AA**. ProblemDetails: RFC 9457. Models: Opus 5.6 and Sonnet 5.6.
- Simple tasks (a typo, a label) now resolve to the `lite` model tier, as documented. A task that names
  sign-in, money, customer data, a database or an API stays on `standard`.
- GitHub workflows, DevPilot's and the generated ones, use current action versions and a read-only token.
- `dotnet-testing` and the generated CI handle Microsoft.Testing.Platform as well as VSTest.

### Fixed
- `audit.sh` missed vulnerable projects in a monorepo (deep folders, projects outside the solution, packages
  outside the workspaces), read a failed scan as a clean one, and could be switched off by `offline=true` in `.npmrc`.
- The rules guard did not see edits made through a shell command or to several files that decide a merge. A check
  that was renamed, or a file with a non-ASCII name, slipped past it and past the test guard. It said OK when it had
  no base branch to compare with.
- The test guard skipped files that were staged but not committed.
- Hooks failed when Claude Code was started in a subfolder.
- `sync-egm.sh` failed since upstream moved its files.
- `doctor.sh` called `claude-sonnet-5` retired; it still runs.
- Files that contradicted each other on hotfixes, sizing, tracker comments, OnPush and test exemptions.

## [6.3.1] — 2026-11-19

### Fixed
- **`--update` no longer loosens a team's permissions.** The `.claude/settings.json` merge added
  DevPilot's `allow` rules even when the project had put the same rule under `ask` or `deny` (for
  example `git merge`, `git pull` or `git tag`). It now skips those, and leaves the file alone when it is
  listed in `.devpilot/keep-local`.

## [6.3.0] — 2026-11-18

### Changed
- **`install.sh --update` keeps the files a team edited.** Every install and update records the hash
  of each managed file it wrote in `.devpilot/managed.sha` (commit it). A later update refreshes a file
  only while its hash still matches. An edited file is kept, a deleted one is not re-added, and a
  retired file is removed only if unedited. Agent files are compared without their `model:` line,
  which model profiles rewrite. The update lists what it kept and why. `--take <path>` takes DevPilot's
  copy of one file, `--overwrite-edited` gives the old behaviour, and paths in `.devpilot/keep-local`
  (paths, globs or `dir/`) are never touched.
- **Installs before 6.3.0** have no manifest. Their first update refreshes a file only if it matches a
  DevPilot release (from git history) or the incoming copy, and keeps the rest. It also lists the
  files it added, since it cannot tell a new file from one the team deleted.
- **`update-org.sh` PRs list the kept and added files** in the PR body.

### Fixed
- An org update no longer silently reverts a project's own fixes to DevPilot files. Before this, it
  overwrote locally patched scripts and brought back commands a team had removed on purpose.

## [6.2.0] — 2026-11-18

### Added
- **The commit gate checks that a `Verified:` claim is true.** The commit-msg hook recomputes the
  working-tree fingerprint and requires every check named in `Verified:` (`tests`, `verify`,
  `code-review`) to have passed on exactly the tree being committed. `observe` logs a false claim;
  `enforce` blocks it, and `Unverified-Reason:` does not excuse it — the honest trailer is
  `Verified: none`. A `docs/` edit after the checks still counts.
- **DevPilot runs its own commit gate.** The DevPilot repo enforces it (`commit_gate: enforce` in its
  own config; projects still get `observe`), `tests/run.sh` stamps `Verified: tests` when the suite
  passes, and CI reports PR commits that skipped the hook (report only).

### Fixed
- **`Verified:` trailers in the commands were not trailers.** The version, docs and changelog commits
  in `/dp-build`, `/dp-pr`, `/dp-spec`, `/dp-setup`, `/dp-hotfix` and `/dp-release` wrote
  `Verified: none` as a separate `-m` paragraph, and git reads trailers only from the last paragraph.
  They now use `git commit --trailer`. The hook says when `Verified:` is outside the trailer block.

## [6.1.1] — 2026-11-17

### Changed
- **The macOS CI job runs on DevPilot's self-hosted Mac** (runner group `devpilot-public`, label
  `devpilot-ci`) instead of `macos-latest`, whose runners were often unavailable and cancelled the
  job. Fork PRs skip it, so code from outside never runs there.
- **`verify.sh` is proven in a real browser.** The weekly real-app check (`tests/real-app.sh`) now
  runs `verify.sh run --all --repeat 3` against `dotnet run` + `ng serve` with Playwright in
  Chromium: two journeys, three identical runs, screenshots kept, services stopped afterwards.

### Fixed
- **The secrets test wrote to the real macOS keychain.** On macOS it stored a fake `AZDO_PAT` in the
  login keychain of the Mac running the suite. It now uses a fake `security` command. If
  `security find-generic-password -s devpilot -a default/AZDO_PAT -w` prints `s3cret` on your
  Mac, it was left by an older test run and can be deleted.

## [6.1.0] — 2026-11-17

Verification upgrade: agents prove their work with **evidence**, and the checks that judge a change
**cannot be edited by that change**.

### Added
- **Verify — run the change, keep the evidence.** `scripts/verify.sh run <KEY>` and the
  `verify-change` skill start the app (`VERIFY_FE_CMD` / `VERIFY_API_CMD`, bounded health wait), drive
  the journeys the diff touches in a real browser and stop what they started. Screenshots, console
  errors, failed requests and `verify-report.md` land in `docs/tasks/<KEY>-evidence/`. The features
  and their expected results live in `docs/feature-map.md`, which is also the grading rubric. Without
  one, a `DRAFT — needs owner review` map is generated from the requirements and routes. `/dp-build`
  runs verify before the final commit, and `/dp-pr` refuses a PR without a passing report or a written
  "no runtime surface" reason. It is part of `definition-of-done`, and `self-heal` covers its failures.
- **Checks out of reach of the change.** `scripts/rules-guard.sh`: reviews load skills, rules, gate
  scripts and CI workflows from the base branch (`rules-guard.sh show`). A diff that touches them
  opens with "⚠️ This change edits the checks that judge it — human review required.", is never
  auto-merged, and a weakened check is a 🔴 finding. While `/dp-build` / `/dp-deliver` build, the
  PreToolUse hook blocks edits to those paths unless the item brief says `Tooling: yes`. `CODEOWNERS`
  names them explicitly.
- **Reliability checklist triggered by the diff.** `.devpilot/reliability-checklist.md` (11 seed items:
  migrations, stored procedures, API contract, authz, routes, logging, config, UTC+4 time zones,
  money, retries, dependencies) and `scripts/reliability.sh match`. The review runs only the items
  whose trigger matches and answers each with evidence.
- **Verification stamp + commit gate.** Every commit carries `Verified: verify | tests | code-review | none`.
  `run-tests.sh`, `verify.sh` and an approved review record stamps against the working tree, and
  `scripts/commit-gate.sh stamp` prints only the checks that really ran on it. The commit-msg hook
  checks the trailer with `commit_gate: off | observe | enforce` (default **observe**: log to
  `.devpilot/logs/commit-gate.log`, never block). Under `enforce`, `Unverified-Reason:` is the honest
  way through, and after 2 blocks in a row the next commit passes and is logged.
  `git log --grep '^Verified: none'` lists unverified changes.
- **Review the reviewers.** `scripts/review-metrics.sh [since]` lists merged PRs later reverted and
  fixes that touched a merged PR's files within N days, and whether the review flagged them. A miss
  seen in ≥ 2 PRs becomes a checklist item (`.devpilot/process.md`). `core-rules` → Pruning, run once
  per release by `/dp-release prd`.
- **Property and differential tests.** `test-design` covers round-trip, invariant, idempotency and
  equivalence properties with banking, cheque-book and raffle examples (fast-check · FsCheck ·
  Hypothesis in target projects). `stack-upgrade` gets differential-test recipes (Angular upgrade, .NET API
  migration, stored-procedure rewrite) with `docs/tests/approved-differences.md`. Every planned test
  has a kind: `example | property | differential | e2e`.

### Changed
- **Flaky tests: root cause or delete — never skip, sleep or retry.** Playwright `retries: 0`, CI
  included (it used to retry once in CI). If the 3-attempt protocol finds no cause, the test is deleted
  and recorded in `docs/tests/removed-tests.md` with a follow-up item. "Quarantine" is gone.
- **Review findings are 🔴 Important / 🟢 Nit / 🟣 Pre-existing**, each with a one-line why
  (was BLOCKER / SHOULD / NIT). Pre-existing bugs never block the author's PR; they get a follow-up.
- Version, docs and changelog commits made by the commands carry `Verified: none` + a reason.

### Upgrade
`bash install.sh --update` (it also refreshes the commit-msg hook, in observe mode). Set
the verify keys (`bash scripts/devpilot-config.sh set verify_fe_url=http://localhost:4200`, …) and let
the first `verify.sh run` draft `docs/feature-map.md`. `/dp-status health` reports what is missing.
An existing `.devpilot/reliability-checklist.md` is never overwritten.

## [6.0.1] — 2026-11-10

### Fixed
- **`install.sh --update` outside a project** — run in a folder with no `project.config.md` (e.g. the
  parent of the real project), it used to scatter a partial install there and report success. It now
  stops with "not a DevPilot project" and writes nothing.
- **`install.sh` inside the DevPilot repo** — stopped with a confusing `cp: … are identical`; it now
  says to run the installer from your project.
- **`doctor.sh` misses retired model ids** — `--update` leaves `project.config.md` alone, so a project
  could keep `claude-sonnet-5` / `claude-haiku-4-5-*` after 6.0 while doctor stayed green. Doctor now
  warns about Claude 3.x, 4.x and plain `claude-sonnet-5` in the tiers, `models.*.tier1` and the team
  agents, and points to `/dp-setup models <profile>`.

### Changed
- **Elephant-Goldfish synced to upstream `b7d9e27`** (plugin 0.1.1): `egm-bootstrap` recognizes more
  source extensions (Fortran, Haskell, VB, PowerShell, R, Elixir).

### Upgrade
`bash install.sh --update` from your project. If doctor warns about retired model ids, run
`/dp-setup models <auto|balanced|save>`.

## [6.0.0] — 2026-11-09

### Added
- **Elephant-Goldfish spec review.** DevPilot now ships Google's
  [Elephant-Goldfish Model](https://github.com/google/elephant-goldfish-model) (Apache-2.0) in
  `.devpilot/egm`, with its reviewer personas as `egm-*` agents. The session that writes a spec (the
  Elephant) can't judge it, so zero-context reviewers (the Goldfish: no history, no `CLAUDE.md`,
  read-only) must understand and approve it from the page alone: zoom-out, comprehension, design
  critic and implementation readiness.
  - **`/dp-spec <KEY|slug>`** reviews a Story's requirements doc and ends in PASS / BLOCKED
    (`docs/specs/<slug>/review.md`). `/dp-spec brainstorm | draft | review | resolve | bootstrap |
    drift-report` runs any EGM skill interactively — including design docs for an existing codebase
    and drift between docs and code.
  - **`/dp-plan` and `/dp-deliver`** run it automatically (new Step 4b) for M/L Stories and anything
    touching auth, money, PII or a public API: Blockers are fixed in the spec (at most
    `spec_review_rounds`, default 2), otherwise the Story stays *needs grooming* and the run stops.
    `/dp-build` runs EGM's implementation-readiness stage on the plan of L Stories.
  - **`spec_review: auto | always | off`** in `project.config.md` (default `auto`).
  - New native skill **`spec-review`**; `definition-of-ready` gains a "spec reviewed" item.
  - **`scripts/sync-egm.sh`** refreshes the vendored copy from upstream (`--ref`, `--from`) and
    records the version in `.devpilot/egm/UPSTREAM`.
- `doctor.sh` checks the EGM files, warns when Claude Code is older than 2.1.271 (reviewers would
  see `CLAUDE.md`), and warns when a project still targets **.NET 8 or 9**.

### Changed
- **Models:** `claude-sonnet-5` → `claude-sonnet-5-5`, `claude-haiku-4-5-20251001` →
  `claude-haiku-5-5`. The **BA runs on Sonnet** in the `auto` and `balanced` profiles: it now writes
  the spec the Goldfish attack (`save` keeps Haiku). The role table lists the Python agent.
- **.NET 10 is the target.** .NET 8 and 9 reach end of support on 2026-11-10; `dotnet-api`,
  `stack-upgrade` and the rules treat them as legacy (one supported hop to net10.0). Built-in
  OpenAPI is the default for every new project.
- **Angular 22 is the default** (21 still supported); Angular majors are yearly from 22.
- **Skills merged (26 → 25):** `test-strategy` + `test-case-design` → **`test-design`**;
  `estimation-and-slicing` → **`definition-of-ready`**. References updated everywhere.

### Removed
- **Skills `test-strategy`, `test-case-design`, `estimation-and-slicing`** — merged (see Changed).
- **`.devpilot/prompts/6-env-diff.md`** — a paste-to-Claude leftover referenced by a wrong path;
  its SQL Server "works in A, fails in B" checklist is now a section of the `self-heal` skill.
- Empty `docs/*/.gitkeep` placeholders in DevPilot's own repo (the installer creates those folders).
- EGM's plugin-user docs (FAQ, getting started, privacy, release notes) from the vendored copy;
  `index.md` links to them upstream.

### Upgrade
`bash install.sh --update` installs `/dp-spec`, `.devpilot/egm` and the `egm-*` agents, and removes
DevPilot's copies of the three merged skills (a folder with your own extra files is kept) and
`.devpilot/prompts/6-env-diff.md`. Re-apply
your model profile so the agents pick up the new ids: `/dp-setup models <auto|balanced|save>`.
`spec_review` defaults to `auto` when absent. Needs Claude Code 2.1.271+ for spec review.

## [5.9.0] — 2026-10-12

### Added
- **Project CI hooks around the .NET test step.** Files under `.devpilot/ci/` survive regeneration
  and `--update`: `before-dotnet-tests.<github|azure>.yml` and `after-dotnet-tests.<github|azure>.yml`
  (step items emitted around `tests (.NET)`) and `dotnet-tests.env` (KEY=VALUE → `env:` on that step).
  Use them for a throwaway Redis, a required-Docker flag or test filters, so a project no longer
  needs a second hand-written workflow for its .NET suite.
- **`ci.cd: auto | off`** in `project.config.md`: `off` makes `generate-ci.sh` write the CI gate only,
  on every run, for a project with no deploy target (deployed by hand). Until now that needed
  `--no-cd` each time, and a plain `--force` wrote a `devpilot-cd` that failed on every push. An
  existing CD file is reported, not deleted; `doctor.sh` no longer warns about the missing pipeline.

## [5.8.2] — 2026-10-12

### Fixed
- Generated CI runs `dotnet build` / `dotnet test` in the folder that holds the solution (`api/`,
  `src/`, …) instead of the repo root, so monorepos with the solution in a subfolder no longer fail
  with "specify a project or solution file".
- Installer detects a .NET backend from `*.slnx` solutions too (and one level deeper, e.g. `api/src/*/*.csproj`);
  a project with that layout had been installed as frontend-only, so its gate never built the API.
- Generated workflows leave the npm, pip and NuGet dependency caches out when `ci.runs_on` is a
  self-hosted label. Such a runner keeps those directories between jobs, and restoring them from
  GitHub's cache service only added time (11 to 12 minutes per job in one measurement).
  GitHub-hosted labels (`ubuntu-*`, `windows-*`, `macos-*`) keep the caches.
- On a self-hosted macOS runner the generated CI and CD skip `setup-python`, whose macOS builds
  only install under `/Users/runner`, and put the host's `python<version>` into a per-job venv
  instead. GitHub-hosted output is unchanged.

### Upgrade
`bash install.sh --update`, then regenerate the workflows to pick up the fixes:
`bash scripts/generate-ci.sh --force`.

## [5.8.1] — 2026-10-11

### Fixed
- **Local tracker keys use the project's `ticket_prefix`** (`MSK-12`) instead of always `LOCAL-12`,
  so items created locally keep the same key shape as on Jira / Azure DevOps and the sequence
  continues from existing files of that prefix. `LOCAL` remains the fallback when no prefix is set.

## [5.8.0] — 2026-10-11

### Added
- **`scripts/test-guard.exempt`**: a durable exemption list for the test guard. One repo-relative path
  or glob per line followed by a mandatory `# reason`; an entry without a reason is warned about and
  exempts nothing. The exemption and its reason are reviewed in the diff instead of living in a PR
  description. `TEST_GUARD_EXEMPT=<file>` selects another list. `install.sh --update` leaves the file
  alone. First built in a project that had to keep a patched `test-guard.sh` across updates.

### Upgrade
`bash install.sh --update`. Nothing else is required: without a `scripts/test-guard.exempt` file the
guard behaves as before. A project that patched its own `scripts/test-guard.sh` for this can take the
stock script.

## [5.7.0] — 2026-10-11

### Added
- **`ci.runs_on`** in `project.config.md`: the generated GitHub workflows take their `runs-on` from it
  (default `ubuntu-latest`), so a project can run CI on a self-hosted runner label (e.g. `binaa-mac`)
  without hand-editing generated files. Azure pipelines keep the hosted `vmImage`.
- `generate-ci.sh` runs `npm ci` in an `e2e/` folder that has its own `package.json` before installing
  Playwright browsers (monorepos with `admin/`, `portal/` and a separate `e2e/`).
- **`ci.e2e: auto | off`** in `project.config.md`: `off` leaves the Playwright journeys out of the generated
  CI (suites that need a deployed environment run from `/dp-test` or the release smoke instead).

### Fixed
- `run-tests.sh angular` runs the package's `npm test` when `angular.json` has no `test` target
  (sites tested with `node:test`) instead of failing on `ng test`.

### Upgrade
`bash install.sh --update`, then add to `project.config.md` if you use a self-hosted runner:
`ci:` / `  runs_on: <label>` and regenerate with `bash scripts/generate-ci.sh --force`.

## [5.6.0] — 2026-10-11

### Added
- **Python backend stack.** DevPilot now runs Python services (FastAPI / asyncio, LiveKit + LLM voice
  agents) with the same team flow as .NET:
  - `.devpilot/rules/python.md` — the one-line Python rules (layering, typing, async, settings, errors, logging, agents).
  - Skills `python-api` (endpoints, Pydantic schemas, typed errors, settings, agent tools) and
    `python-testing` (pytest units + `httpx` integration tests, fakes at the adapter boundary).
  - Agent `team-python` + persona `.devpilot/prompts/team/python-agent.md`; `/dp-build`, `/dp-hotfix` and
    `/dp-test` route backend work to it when `stack.backend: python`.
  - Installer detects `requirements.txt` / `pyproject.toml` → `stack.backend: python`, backend agent on.
  - `scripts/run-tests.sh python` (pytest through the project's `.venv`, failures only in context; part of `all`).
  - `scripts/generate-ci.sh` — CI: setup-python → pip install → ruff (when configured) → pytest;
    CD: the service source + requirements packaged into `out/api`. GitHub Actions and Azure Pipelines.
  - Project index shards list Python entrypoints, routers, services, adapters and tests.
  - `model-profiles.sh` / `doctor.sh` sync and check `team-python` like the other dev agents;
    `pytest`, `ruff` and `pip install` added to the shipped permission allow-list.

### Upgrade
Run `bash install.sh --update` in each project. Python projects: set `stack.backend: python` and
`agents.backend.enabled: true` in `project.config.md` (new installs get this from detection).

## [5.5.1] — 2026-09-25

### Fixed
- **Azure DevOps on macOS:** `scripts/azdo.sh` failed to load under macOS's bash 3.2, so every
  Azure Boards / Azure Repos call failed, including opening PRs. Found by the live tracker self-test.
- **Local tracker on macOS:** changing an item's status failed in the same way (`scripts/tracker.sh`).
- **Scope cache on macOS:** a scope saved in the same second as the project index was not reused
  (bash 3.2 compares file times in whole seconds), so it was worked out again instead of reused.
- Installer on macOS (bash 3.2): the settings summary printed a syntax error on the "Git host" line.
  The saved setting (`git_host: auto`) was always correct; only the summary line was affected.
- Installer printed `/dp-deliver: No such file or directory`. A comment in the generated
  `project.config.md` was run as a command and lost its text.
- All three had the same cause: a `case` statement inside `$(…)`, which bash 3.2 can't parse.
  A test now rejects that construct anywhere in DevPilot, and a new **macOS CI job** runs the full
  test suite and the end-to-end delivery under the real `/bin/bash` 3.2 on every PR.
- A new test runs the installer and fails on any shell error in its output.

### Upgrade
Already installed on a Mac? Run `bash install.sh --update` (it keeps your settings) or copy the
fixed `scripts/azdo.sh` and `scripts/tracker.sh`.

## [5.5.0] — 2026-09-25

### Added
- **Native Claude Code skills.** The 24 skills now live in `.claude/skills/<name>/SKILL.md`.
  Only each skill's one-line description stays in context. Stack skills load automatically when
  Claude edits matching files (`angular-dev` on components, `efcore-sqlserver` on migrations,
  `dotnet-testing` on test projects, `ui-e2e-playwright` on `e2e/**`). Every team agent preloads
  `core-rules`. The `/` menu still shows only the `/dp-*` commands.
- **`stack-upgrade` skill:** Angular, .NET, EF Core and xUnit upgrades, one version step per PR,
  with the pipelines regenerated.
- Generated GitHub CI/CD caches NuGet packages.

### Changed
- Skills refreshed against upstream guidance (credited in each skill):
  - **Angular:** follows the official Angular AI best practices, with notes for Angular 21 vs 22+
    (OnPush default, Signal Forms, `@Service()`, `host: {}`, `model()`, `linkedSignal()`).
  - **ASP.NET Core:** built-in OpenAPI on .NET 9+ (no Swashbuckle), `AddValidation()` for .NET 10
    minimal APIs, `TypedResults`, `sealed record` DTOs.
  - **EF Core:** measure first, sargable predicates, compiled hot queries, no lazy loading.
  - **.NET tests:** a "tests that lie" list, xUnit v3 notes, `TimeProvider`.
  - **Playwright:** a ready `webServer` config that starts the API and the Angular app.
- `code-review` skill renamed **`review-checklist`**, so it no longer replaces Claude Code's
  built-in `/code-review`.

### Upgrade
`bash install.sh --update` moves the skills from `.devpilot/skills/` to `.claude/skills/` and keeps
any skills your team added there. Copy any edits you made to a DevPilot skill into its new file.

## [5.4.2] — 2026-09-25

### Removed
- Files no command used: `new-feature.sh` (duplicate of `git-flow.sh feature-start`),
  `preflight-scan.sh`, `run-summary.sh`, `.devpilot/checklists/*`, `6-generate-tests.md`,
  `templates/ticket.md`, `.github/BRANCH_NAMING.md`. A test now fails if a script, skill, prompt
  or template is unused.

## [5.4.1] — 2026-09-25

### Fixed
- Agents gained the required `name:` field, so commands can start them by name.
- `/dp-deliver resume` now writes real checkpoints.
- The scope lock no longer blocks EF migrations.

### Added
- `.claude/settings.json` permission rules: DevPilot's routine scripts and the git / npm / dotnet
  build and test commands run without prompts. Deploy, rollback, force-push and `reset --hard`
  always ask.
- Generated pipelines read the project's own .NET SDK, Node and `dotnet-ef` versions.

## [5.4.0] — 2026-09-25

### Added
- Release and hotfix finish go through PRs into `main` and back into `develop` (merge commits),
  and the tag is placed on `main`.
- Deploy templates for Azure App Service, IIS and Kubernetes (`deploy-init.sh`), plus a database
  package in every build (`migrations.sql`, `rollback.sql`, `migrations.txt`).
- `update-org.sh` for Azure DevOps organizations, several approvers per environment, and a weekly
  real Angular + .NET app check in CI.

## [5.1.0 – 5.3.0] — 2026-09-25

### Added
- **Multi-tracker delivery:** Jira, Azure DevOps Boards, GitHub Issues or local files behind one
  `tracker.sh`. Includes a dedup check against existing items and their child tasks, and a live
  tracker self-test.
- **GitHub or Azure Repos**, with auto-complete and branch policies.
- **Versioned delivery:** every `/dp-deliver` bumps `develop`'s version and opens a
  `[vX.Y.Z]` PR. After the merge, the items, Epic and sprint are closed.
- **CD pipeline:** build once, then DEV → SIT → UAT → PRD, with approvals on UAT and PRD.
- Layer tasks ([BE] / [FE] / [DB] / [QA]), a guard against two parallel deliveries claiming the
  same version, per-item release notes, secrets in keychain or Azure Key Vault, and token cost
  per ticket.

## [5.0.0] — 2026-09-25

### Changed (breaking)
- Claude only, with 10 role-based commands: `/dp-deliver`, `/dp-plan`, `/dp-sprint`, `/dp-build`,
  `/dp-test`, `/dp-pr`, `/dp-release`, `/dp-hotfix`, `/dp-status`, `/dp-setup`.
- Focused on Angular + ASP.NET Core + SQL Server, with Playwright UI testing.
- OpenCode / Antigravity support and the `/ceo`, `/dp-config`, `/dp-autofix`, `/dp-review-fix` and
  `/dp-rollback` commands are removed. The README has the mapping from old to new commands.

## [4.0.0] — 2026-06-11

### Added
- Enterprise SDLC process contract, the test-guard gate, generated host CI with branch protection,
  a two-tier project index for low token use, and `update-org.sh` for org-wide updates.

## [2.0.0] and earlier

See the [GitHub releases](https://github.com/binaa-ai-tech/devpilot/releases).
