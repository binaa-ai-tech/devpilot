<div align="center">

# DevPilot

**An AI development team for Angular + .NET (or Python) projects, running inside Claude Code.**

You write what you need in one sentence. DevPilot plans it, writes the code, tests it, reviews it, and merges it.

[![Version](https://img.shields.io/badge/version-6.4.0-blue.svg)](VERSION)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Runs on](https://img.shields.io/badge/runs%20on-Claude%20Code-7c3aed.svg)](#what-you-need)
[![Stack](https://img.shields.io/badge/stack-Angular%20%7C%20.NET%20%7C%20Python%20%7C%20SQL%20Server-orange.svg)](#what-you-need)
[![Trackers](https://img.shields.io/badge/trackers-Jira%20%7C%20Azure%20DevOps%20%7C%20GitHub-0052cc.svg)](#connect-jira-azure-devops-or-github)

**New in 6.4:** independent code review — fresh reviewers who did not write the code check every change, and a
second step removes false alarms. Plus stricter safety gates, Elephant-Goldfish 0.2.0 and WCAG 2.2.
[What changed →](CHANGELOG.md)

</div>

**Status:** Active · Owner: [@AbdelkaderMohamed](https://github.com/AbdelkaderMohamed) · Maintained by [Binaa AI](https://github.com/binaa-ai-tech), which uses it to deliver every one of its repositories. It is installed into a project; it is not a dependency you import.

---

## In 30 seconds

```bash
/dp-deliver "add a CSV export button to the orders page"
```

That one command does what a full team does:

1. **Plans**: writes the user story and acceptance criteria, and checks your tracker (Jira, Azure DevOps or GitHub Issues), including existing child tasks, so nothing is created twice. Medium and large stories then face **Elephant-Goldfish** reviewers: fresh AI agents with no memory of the conversation must understand the spec from the page alone, or it gets fixed before any code.
2. **Builds**: a .NET (or Python) developer agent writes the API and database changes; an Angular developer agent writes the UI.
3. **Tests**: writes and runs unit tests, API tests on a real SQL Server, and browser (UI) tests.
4. **Reviews**: independent reviewers that did not write the code check correctness, security and design; a second agent tries to disprove each finding, so you only see real ones.
5. **Versions and merges**: bumps the version (`1.4.0` → `1.5.0`), opens a pull request into `develop`, and merges it once every check is green.
6. **Closes**: marks the tickets Done and closes the Epic and the sprint once they're finished, then switches you back to `develop`.

Works with **GitHub or Azure Repos**, and with **Jira, Azure DevOps Boards, GitHub Issues, or no tracker at all**.
Production is never touched without your approval.

---

## Contents

1. [Install](#1-install)
2. [The 11 commands](#2-the-11-commands)
3. [Common tasks: what to type](#3-common-tasks-what-to-type)
4. [What happens when you run /dp-deliver](#4-what-happens-when-you-run-dp-deliver)
5. [Testing](#5-testing)
6. [Releasing to SIT, UAT, and production](#6-releasing-to-sit-uat-and-production)
7. [Safety checks (quality gates)](#7-safety-checks-quality-gates)
8. [Configuration](#8-configuration) · [Connect Jira, Azure DevOps or GitHub](#connect-jira-azure-devops-or-github)
9. [What the team knows (skills)](#9-what-the-team-knows-skills)
10. [What you need](#what-you-need)
11. [Troubleshooting](#troubleshooting)
12. [Upgrading](#upgrading) · [Changelog](CHANGELOG.md)

---

## 1. Install

Run this in the **root folder of your project** (the folder with your `.sln` or `angular.json`):

```bash
curl -fsSL https://raw.githubusercontent.com/binaa-ai-tech/devpilot/main/install.sh -o /tmp/devpilot-install.sh
bash /tmp/devpilot-install.sh
```

The installer asks 6 short questions. **Press Enter to accept the recommended answer** for each one.
Want no questions at all? Run `bash /tmp/devpilot-install.sh --defaults`.

Then open the project in Claude Code and check the setup:

```bash
/dp-status health     # checks everything; each warning tells you how to fix it
/dp-setup fix         # fixes the warnings for you, asking one question at a time
```

Commit the new files, and you're ready:

```bash
git add -A && git commit -m "chore: install devpilot"
```

**Update DevPilot later** (your settings are kept): `bash install.sh --update`. Files your team edited
are kept, not overwritten: `.devpilot/managed.sha` (commit it) records what DevPilot installed, and the
update lists each file it kept. Take DevPilot's copy of one with `--take <path>`, or all of them with
`--overwrite-edited`. Paths listed in `.devpilot/keep-local` are never touched.

More detail on every installer question: [docs/setup-guide.md](docs/setup-guide.md).

---

## 2. The 11 commands

Each command matches a role in a normal development team.

| Command | Team role | What it does |
|---------|-----------|--------------|
| `/dp-deliver "…"` | The whole team | **Everything, end to end**: plan → code → test → review → merge. Use this most of the time. |
| `/dp-plan "…"` | Product Owner / BA | Turns a requirement into user stories with acceptance criteria. **Writes no code.** |
| `/dp-spec <story>` | Architect / BA | Checks the spec with **Elephant-Goldfish**: fresh AI reviewers that never saw your conversation must understand and approve it before any code. Also designs new features (`brainstorm`, `draft`) and documents an existing codebase (`bootstrap`, `drift-report`). |
| `/dp-sprint` | Scrum Master | Groups the planned stories into sprints and tells you which sprint to build first. |
| `/dp-build [sprint]` | Developers | Writes the code for a whole sprint on one branch and opens one pull request. |
| `/dp-test [ui\|perf] <story>` | QA | Writes the missing tests and runs them. `ui` = full browser testing. `perf` = load testing. |
| `/dp-pr <PR number>` | Tech Lead | Fixes review comments and failing CI on a pull request, then merges it. |
| `/dp-release <stage>` | DevOps | Deploys to `sit`, `uat`, or `prd`, or runs `rollback`. |
| `/dp-hotfix …` | On-call | Emergency fix for a production bug. |
| `/dp-status` | Everyone | Shows the task board. `health` checks the setup; `metrics` shows speed. |
| `/dp-setup` | Admin | Fixes settings, connects Jira / Azure DevOps / GitHub (`tracker`), changes Claude models. |

You never call the AI agents directly. The commands start them for you.

---

## 3. Common tasks: what to type

| I want to… | Type |
|------------|------|
| Build a new feature | `/dp-deliver "users can reset their password by email"` |
| Fix a bug | `/dp-deliver "the orders page shows a 500 error when the list is empty"` |
| Build it **and** deploy to SIT | `/dp-deliver "…" --to sit` |
| Build a ticket that already exists | `/dp-deliver PROJ-12` (Jira) · `/dp-deliver ADO-345` (Azure DevOps) · `/dp-deliver GH-7` |
| Connect Jira / Azure DevOps / GitHub | `/dp-setup tracker` |
| Review the plan before any code is written | `/dp-plan "…"` → check the stories → `/dp-sprint` → `/dp-build` |
| Stress-test a spec with fresh reviewers | `/dp-spec PROJ-12` (runs automatically for medium and large stories) |
| Design a big feature before planning it | `/dp-spec brainstorm "…"` → `/dp-spec draft` → `/dp-plan "…"` |
| Write design docs for an existing codebase | `/dp-spec bootstrap` · later `/dp-spec drift-report` to catch stale docs |
| Plan many ideas, then build them together | run `/dp-plan` several times → `/dp-sprint` → `/dp-build sprint-1` |
| Add missing tests to a story | `/dp-test PROJ-12` |
| Test the whole UI in a browser | `/dp-test ui PROJ-12` |
| Fix a pull request (red CI or review comments) | `/dp-pr 42` |
| Deploy a release | `/dp-release sit` → `/dp-release uat` → `/dp-release prd` |
| Undo a bad production release | `/dp-release rollback` |
| Fix production **right now** | `/dp-hotfix PROJ-99 login-crash 1.4.1` |
| Continue after an interruption | `/dp-deliver resume` |
| Spend fewer tokens | `/dp-setup models save` |

**Tip:** write the requirement as you would tell a colleague. Mention the page, the user, and the expected result.

---

## 4. What happens when you run /dp-deliver

```
/dp-deliver "add CSV export"
   │
   ├─ 0. TRACKER  Checks Jira / Azure DevOps / GitHub is connected. If not, asks once:
   │              connect it now (paste the API key) or continue without a tracker.
   ├─ 1. PLAN     Writes the story + acceptance criteria. Searches the tracker for duplicates and
   │              opens the closest matches' child tasks. Creates Epic → Story BEFORE any code,
   │              plus one task per layer: [BE] · [FE] · [DB] · [QA].
   │              Medium/large stories: zero-context reviewers check the spec (Elephant-Goldfish);
   │              Blockers are fixed in the spec, or the run stops with the reasons.
   ├─ 2. SPRINT   New feature → its own sprint.  Bug → the current sprint.
   │              Critical production bug (P0/P1) → stops and tells you to use /dp-hotfix.
   ├─ 3. DESIGN   Tech Lead lists the files to change, the API shape, and which tests are needed.
   ├─ 4. CODE     .NET agent: API, database, migrations  ║  Angular agent: pages, services
   ├─ 5. TEST     Unit tests · API tests on real SQL Server · browser tests (Playwright)
   │              VERIFY: starts the app and walks the changed features in a real browser;
   │              screenshots + a pass/fail report go to docs/tasks/<TICKET>-evidence/
   ├─ 6. REVIEW   Code quality · security · performance · every changed file has a test
   │              · rules read from develop, not from the change · reliability items the diff triggers
   ├─ 7. VERSION  Bumps develop's version: feature 1.4.0 → 1.5.0 · bug 1.4.0 → 1.4.1
   │              + a changelog entry for each story
   ├─ 8. MERGE    PR "[v1.5.0] Add CSV export (PROJ-12)" into develop, merged when all checks pass
   ├─ 9. CLOSE    Stories → Done · Epic → Done (when all its stories are) · sprint → closed
   │              · you're back on develop with the latest code
   └─ 10. DEPLOY  (only with --to sit) creates release/1.5.0 and deploys to SIT
```

**When does it stop and ask you?** Only when needed: (1) the first time, if no tracker is connected, (2) when it can't tell whether your request duplicates an existing ticket, and (3) when the spec review still finds Blockers after its fix rounds — the report says what the spec is missing. Everything else is automatic.

**Where can I see what it did?**

| What | Where |
|------|-------|
| Step-by-step log of the task | `docs/tasks/<TICKET>.md` |
| Requirements and acceptance criteria | `docs/requirements/<name>.md` |
| Spec review (Elephant-Goldfish) | `docs/specs/<name>/review.md` |
| Technical plan | `docs/plans/<name>.md` |
| Test results | `docs/qa/<name>.md` |
| Proof it runs (screenshots + report) | `docs/tasks/<TICKET>-evidence/verify-report.md` |
| Code review | `docs/reviews/<name>.md`, linked in the pull request |

---

## 5. Testing

Every change is tested at four levels:

| Level | Tool | What it checks |
|-------|------|----------------|
| Angular unit tests | **Vitest** | Components and services work on their own |
| .NET unit tests | **xUnit** | Business logic works on its own |
| API tests | **xUnit + WebApplicationFactory + real SQL Server** (Docker) | Endpoints, database, validation, and security work together |
| UI tests | **Playwright** | A real browser clicks through the app like a user, and checks accessibility |

The agents run tests with `bash scripts/run-tests.sh`. It saves the full output to
`.devpilot/logs/` and shows only the failures, which saves a lot of tokens. You can use it too:

```bash
bash scripts/run-tests.sh all        # or: angular | dotnet | e2e
```

**Passing tests are not the proof — running the change is.** Before the final commit,
`bash scripts/verify.sh run <TICKET>` starts the app (`VERIFY_FE_CMD` / `VERIFY_API_CMD` in
`.devpilot/config.sh`), walks the features the change touches in a real browser, and keeps
screenshots, console errors, failed requests and a pass/fail report in `docs/tasks/<TICKET>-evidence/`.
The features and what each must show are listed in `docs/feature-map.md` — the first run drafts it
for you to review. No passing report (or a written reason the change has nothing to run), no PR.

**Flaky tests** are never skipped, slept or retried (Playwright runs with `retries: 0`, CI too): the
root cause is found, or the test is deleted and logged in `docs/tests/removed-tests.md` with a
follow-up item. For rules that must hold for every input, the QA agent writes **property tests**
(fast-check, FsCheck, Hypothesis); for upgrades and rewrites, **differential tests** compare the old
and new code on the same inputs.

---

## 6. Releasing to SIT, UAT, and production

```
develop ──(automatic)──► DEV ──/dp-release sit──► SIT ──/dp-release uat──► UAT ──/dp-release prd──► PRODUCTION
                                                                  ▲                       ▲
                                                         a person approves       a person approves
```

The app is **built once** per release, and that exact build moves from SIT to UAT to production. What you tested is what goes live.
After production is verified, DevPilot merges the release into `main` and tags it, so the tag always matches what's running.
Set it up once per repository with `/dp-setup pipelines`.

| Command | What it does |
|---------|--------------|
| `/dp-release sit` | Creates `release/<version>` from develop and deploys to SIT |
| `/dp-release uat` | Deploys the tested SIT build to UAT |
| `/dp-release prd` | Deploys to production **after you approve**, then merges the release into `main` and back into `develop` **through pull requests** and tags `v<version>` |
| `/dp-release rollback` | Redeploys the previous version to production (shows the plan first, still needs approval) |

**Two deliveries at the same time?** CI checks that each pull request's version is newer than `develop`'s. If another delivery merged first,
`/dp-pr` bumps the version again, so two releases never share a number.

**Release notes are automatic.** Each delivery adds its own entry file under `docs/changes/`, so pull requests never conflict on `CHANGELOG.md`.
At `/dp-release prd` the entries become the version's section, and every shipped ticket gets a "Released in vX" comment.

**Database changes** ship as a package in every build: `migrations.sql` (safe to run more than once), `rollback.sql` (back to the
previous release's schema) and `migrations.txt` (what this release changes), ready for DBAs and change boards.

**Version numbers are automatic.** Every `/dp-deliver` bumps develop's version (new feature → `1.4.0` → `1.5.0`,
bug fix → `1.4.0` → `1.4.1`) in `package.json`, `.csproj` / `Directory.Build.props` and `VERSION`. `/dp-release sit`
releases whatever version develop has. You can still give one: `/dp-release sit 2.0.0`.

<details>
<summary>One-time setup for deployments (<code>/dp-setup pipelines</code>)</summary>

`/dp-setup pipelines` generates the pipelines, makes CI required on `develop` and `main`, and creates the
`dev`, `sit`, `uat` and `prd` environments with approvals on `uat` and `prd` (choose the approvers: people or groups).
Then pick **how to deploy**. DevPilot installs a ready-made script that you can edit afterwards:

| Target | Command | What it does |
|--------|---------|--------------|
| Azure App Service | `bash scripts/deploy-init.sh appservice` | Database migrations, then zip-deploy API and web; optional staging slot plus swap for zero downtime |
| IIS (Windows Server) | `bash scripts/deploy-init.sh iis` | Over SSH: stop the app pool, copy the files, start the app pool |
| Kubernetes / AKS | `bash scripts/deploy-init.sh kubernetes` | Builds images once per version, updates the deployments, and undoes a failed rollout automatically |
| Webhook | `bash scripts/deploy-init.sh hook` | Calls your `DEPLOY_HOOK` URL |

Set `API_URL` and `FRONTEND_URL` on each environment too, so every deploy is followed by a health check.
If no deploy target is set, the deploy fails with a clear message. It never pretends to succeed.

On **Azure DevOps**, these steps need a PAT with Code (Read, write & manage) and Build (Read & execute), plus project admin rights.
Without them, each step prints what to click instead.
</details>

---

## 7. Safety checks (quality gates)

Code is merged only when all of these pass. The AI never skips them.

- ✅ Medium and large stories passed the Elephant-Goldfish spec review before any code (`docs/specs/<name>/review.md`).
- ✅ Every acceptance criterion has a test.
- ✅ Every changed source file has a test (`scripts/test-guard.sh`).
- ✅ All tests pass, and the build is green.
- ✅ No security problems, such as SQL injection, missing permission checks, secrets in code, or vulnerable packages.
- ✅ No breaking API change without a new version.
- ✅ The change was run: the features it touches passed in a real browser, with screenshots (`scripts/verify.sh`).
- ✅ Independent reviewers approved this exact code (`review.sh gate`): no open 🔴 Important issue, nothing changed since. Rules are read from `develop`, never from the change itself;
  a change that edits the rules, skills, gate scripts or CI is flagged for a human and never auto-merged (`scripts/rules-guard.sh`).
- ✅ Every reliability-checklist item the diff triggers (migration, auth, money, time zones, …) is answered with evidence
  (`.devpilot/reliability-checklist.md`, `scripts/reliability.sh`).
- ✅ CI is green on the pull request.

Every commit also says what proved it — a `Verified: verify | tests | code-review | none` trailer
(`scripts/commit-gate.sh`; gate mode `commit_gate: observe | enforce | off` in `project.config.md`).
List the unverified changes with `git log --grep '^Verified: none'`. The claim is checked
too: a commit can only say `tests` / `verify` / `code-review` if that check passed on exactly the
tree being committed (`enforce` blocks a false claim; `observe` logs it).

If a check fails, DevPilot tries to fix it up to 3 times, then stops and explains the problem.
It never deletes or weakens a test to make it pass.

For extra safety, the installer generates the CI pipeline for your git host and protects `develop` and `main`,
so CI must pass before anything is merged. On **GitHub** that's `.github/workflows/devpilot-ci.yml` plus branch protection.
On **Azure Repos** it's `azure-pipelines.yml` plus branch policies: CI required, squash merge only, and comments resolved.
If a branch has no CI policy, DevPilot refuses to auto-merge into it, because CI would be skipped.

---

## 8. Configuration

All settings live in **`project.config.md`** in your project root. The most important ones:

```yaml
ticket_prefix: APP            # your Jira project key
base_branch: develop          # pull requests go here
tracker:
  type: azure                 # local (no setup) | jira | azure | github
  when_unconfigured: ask      # ask = offer to connect, else continue without | skip = never ask
git_host: auto                # auto (from your git remote) | github | azure
merge_policy: auto            # auto = DevPilot merges green PRs | pr-only = a person merges
spec_review: auto             # auto = medium/large stories | always | off  (Elephant-Goldfish)
versioning:
  bump: auto                  # auto = every /dp-deliver bumps the version | off
language: en                  # language for requirement and test documents (code stays English)

model_policy:
  coding_profile: auto        # auto | balanced | save  (see below)
```

**Keeping API keys safe.** Tokens are stored in `.devpilot/config.sh`, which is never committed. You can keep them somewhere safer instead:

```yaml
secrets:
  provider: keychain          # file (default) | keychain (macOS Keychain / Linux keyring) | azure-keyvault
  vault: ""                   # your Key Vault name, when provider is azure-keyvault
```
Environment variables always win, which is what CI uses.

**Cost per delivery.** A Claude Code hook records the tokens used by every session, attributed to the ticket from the branch name.
`/dp-status metrics` shows tokens per ticket and model. Add your prices to see the cost too:

```yaml
pricing:
  claude-sonnet-5-6: "<input>/<output>"   # USD per million tokens, from your Anthropic price sheet
```

**Claude models.** DevPilot picks the model for each task:

| Profile | Hard tasks | Normal tasks | Simple tasks | Use when |
|---------|-----------|--------------|--------------|----------|
| `auto` (default) | Opus | Sonnet | Haiku | You want the best result |
| `balanced` | Sonnet | Sonnet | Haiku | You want lower cost, still strong |
| `save` | Sonnet | Haiku | Haiku | You want the lowest cost |

Change it with `/dp-setup models balanced`.

### Connect Jira, Azure DevOps, or GitHub

Run `/dp-setup tracker` and pick one. DevPilot asks for the values below, tests the connection, and saves them in
`.devpilot/config.sh`, which is **never committed**. It then runs a **live self-test** (`/dp-setup tracker test`):
it creates a test Epic, Story and sprint in your real project, moves them to Done, checks the Epic and sprint close,
and deletes them. This way permission problems show up now, not in the middle of a delivery.

| Tracker | What you need | Sprints become |
|---------|---------------|----------------|
| **Jira** | site URL, email, [API token](https://id.atlassian.com/manage-profile/security/api-tokens), project key | Jira sprints |
| **Azure DevOps** | `https://dev.azure.com/<org>`, project name, Personal Access Token (Work Items R/W · Code R/W · Build Read) | iterations |
| **GitHub Issues** | `gh auth login`, or a token | milestones |
| **None** | nothing: tickets are kept as files in `docs/tasks/` | files in `docs/sprints/` |

Prefer not to paste keys into chat? Set them as environment variables (`JIRA_API_TOKEN`, `AZDO_PAT`, `GITHUB_TOKEN`, …).
DevPilot reads those first, which also suits CI.

Your **code** can be on GitHub or Azure Repos, whichever tracker you use. DevPilot detects it from your git remote.
Azure Repos uses the same `AZDO_PAT`.

---

## 9. What the team knows (skills)

The agents follow **26 skills**: short playbooks written for Angular + ASP.NET Core + SQL Server, plus Python (FastAPI / asyncio agents). They are
native Claude Code skills in `.claude/skills/`, so Claude loads each one **only when it's needed**:

| When Claude… | It loads |
|--------------|----------|
| edits an Angular component, service or route | `angular-dev` (Angular 22+, 21 supported), `accessibility` |
| writes an Angular test (`*.spec.ts`) | `angular-testing` (Vitest) |
| edits an API endpoint or `Program.cs` | `dotnet-api` (built-in OpenAPI, validation, ProblemDetails) |
| edits a migration, `DbContext` or repository | `efcore-sqlserver` (safe migrations, fast queries) |
| writes a .NET test | `dotnet-testing` (xUnit, real SQL Server) |
| writes a Python endpoint or agent tool | `python-api` (FastAPI, Pydantic, LiveKit / LLM agents) |
| writes a Python test | `python-testing` (pytest, httpx against the real app) |
| writes a browser test (`e2e/**`) | `ui-e2e-playwright` |
| plans, reviews, merges or releases | `definition-of-ready`, `spec-review`, `review-checklist`, `security-scan`, `auto-merge`, `release-ops` |
| derives test cases or picks a test layer | `test-design` (incl. property + differential tests, flaky-test policy) |
| proves a change works by running it | `verify-change` (`scripts/verify.sh` + `docs/feature-map.md`) |
| upgrades Angular or .NET | `stack-upgrade` (.NET 8/9 → 10) |

The full list is in [.claude/skills/README.md](.claude/skills/README.md). The skills don't appear in the `/` menu:
you only use the 11 `/dp-*` commands. Your team can edit a skill to match its own conventions; `--update`
keeps an edited skill as it is (and so misses DevPilot's changes to it), so rules that should keep
receiving updates are better kept in a skill with a different name.

### Independent code review

The session that wrote the code never approves it. `scripts/review.sh packet` puts the diff, the spec and
the rules (from `develop`, not from the change) in one folder; reviewers that know nothing else read it:

| Agent | Asks |
|-------|------|
| `review-correctness` | Does it do what the acceptance criteria say, for every real input? |
| `review-security` | What can someone do with this that they must not? |
| `review-design` | Right place, simple enough, within the project's rules? |
| `review-verifier` | Is each finding true? Tries to disprove it before you see it. |

Small changes (≤ 5 files and ≤ 150 lines, nothing sensitive) get one reviewer; everything else gets all three.
Findings are 🔴 Important (blocks), 🟡 Nit or 🟣 Pre-existing. The approval holds for one commit:
`review.sh gate` fails when source changes after it. Put what *your* project cares about in **`REVIEW.md`** —
Claude Code's own `/code-review` reads the same file.

### Elephant-Goldfish spec review

DevPilot includes Google's [Elephant-Goldfish Model](https://github.com/google/elephant-goldfish-model)
(Apache-2.0), installed in `.devpilot/egm`. The idea: the agent that writes a spec (the **Elephant**)
knows too much to judge it. So DevPilot hands the spec to fresh reviewer agents (the **Goldfish**)
that never saw your conversation and can't read `CLAUDE.md`. They check the big picture, test
whether they understood it, attack the design, and ask whether a developer could build from it.
If they can't understand the spec from the page alone, the implementing agent won't either.

`/dp-plan` and `/dp-deliver` run it for medium and large stories; Blockers are fixed in the spec
(at most 2 rounds) or the story stays *needs grooming*. Run it yourself with `/dp-spec <story>`.
Needs Claude Code 2.1.271 or later. DevPilot ships EGM 0.2.0, pinned to one reviewed
commit; `bash scripts/sync-egm.sh --latest` says whether a newer release is out.

---

## What you need

| Tool | Needed? | Why |
|------|---------|-----|
| [Claude Code](https://claude.ai/code) (terminal, desktop app, VS Code/JetBrains, or web) | **Yes** | Runs the AI team |
| `git` | **Yes** | Branches and releases |
| .NET SDK and Node.js | **Yes** | To build and test your project |
| Docker | Recommended | API tests use a real SQL Server in a container |
| [GitHub CLI](https://cli.github.com) (`gh`) | If your code is on GitHub | Opens and merges pull requests from the terminal |
| Azure DevOps Personal Access Token | If you use Azure DevOps | Tickets, pull requests, and pipeline status |
| `curl` and `jq` | **Yes** | Talk to Jira / Azure DevOps / GitHub |

**Your project:** an Angular frontend and/or an ASP.NET Core backend with SQL Server, or a Python (FastAPI / asyncio) backend.

---

## Troubleshooting

**First step for any problem:** run `/dp-status health`. It tells you what's wrong and how to fix it.

| Problem | Solution |
|---------|----------|
| Tickets are not created in Jira / Azure DevOps | `/dp-setup tracker` tests and fixes the connection. Until then, tickets are kept locally in `docs/tasks/`, so nothing is lost. |
| I don't want to use a tracker | Answer **Continue without a tracker** once, or set `tracker.when_unconfigured: skip`. |
| Azure DevOps PR is open but not merged | Auto-complete is on: it merges as soon as the branch policies pass. Check with `/dp-pr <id>`. If it says `unprotected`, run `/dp-setup pipelines`. |
| A deploy failed with "No deploy target" | Add `deploy/deploy.sh` or a `DEPLOY_HOOK` secret for that environment (`/dp-setup pipelines`). |
| Not sure the tracker is set up right | `/dp-setup tracker test` runs a full test on your real tracker and cleans up. |
| The version didn't change | `versioning.bump` is `off` in `project.config.md`, or the PR hasn't merged yet. |
| API tests fail with a Docker error | Start Docker Desktop. The tests need a real SQL Server. |
| Claude hit a usage limit in the middle of a task | Nothing is lost. Wait for the limit to reset, then run `/dp-deliver resume`. |
| A pull request has red CI | `/dp-pr <PR number>` |
| Test guard blocks a file that really needs no test | Add its path and a `# reason` to `scripts/test-guard.exempt`. A person then merges that pull request. A reason only in the PR text does not count. |
| `gh` is not installed | Install it and run `gh auth login`, or use Claude Code on the web. |
| A story stays *needs grooming* after the spec review | Open `docs/specs/<name>/review.md`, fill in what the Blockers ask for in `docs/requirements/<name>.md`, then run `/dp-spec <story>` again. |
| Spec review is too slow or costly for a project | Set `spec_review: off` (or keep `auto`, which skips small stories). |
| Health check mentions a legacy `engines:` block | Delete that block from `project.config.md` (left over from version 4). |

---

## Upgrading

**From 6.3:** run `bash install.sh --update`, then `bash scripts/generate-ci.sh --force`. The gates are stricter:
read "Read before you update" in the [changelog](CHANGELOG.md) first.

**From 6.2 or earlier:** run `bash install.sh --update` and commit `.devpilot/managed.sha`. These installs
have no record of what DevPilot wrote, so this one update keeps every file that matches no DevPilot
release since 6.0. A file from an older release counts as edited, so check the kept list and take
DevPilot's copy with `--take <path>` where you have no changes. It also lists the files it added. If
your team had deleted one of those on purpose, delete it again and add it to `.devpilot/keep-local`.

**From 5.9:** run `bash install.sh --update`. New: `/dp-spec` and the Elephant-Goldfish files in
`.devpilot/egm` plus `egm-*` reviewer agents. `test-strategy` and `test-case-design` merge into
`test-design`, and `estimation-and-slicing` merges into `definition-of-ready`; DevPilot's old copies
are removed. Models move to Sonnet 5.5 / Haiku 5.5 and the BA now runs on Sonnet (re-apply your
profile with `/dp-setup models <profile>`). Add `spec_review: auto` to `project.config.md`, or leave it
out (auto is the default). If your app still targets .NET 8 or 9 (out of support since 10 Nov 2026),
`/dp-status health` now flags it.

**From 5.4:** run `bash install.sh --update`. Skills move from `.devpilot/skills/*.md` to native Claude Code
skills in `.claude/skills/<name>/SKILL.md`, and `code-review` is renamed `review-checklist` so it no longer
replaces Claude Code's built-in `/code-review`. DevPilot's old copies are removed; any skill files your team
added in `.devpilot/skills/` are kept. If you customized a DevPilot skill, copy your changes into its new file.

**From 5.0:** run `bash install.sh --update`. The per-action Jira scripts are replaced by one interface,
`scripts/tracker.sh`. Your `project.config.md` keeps working; to use the new options, add `when_unconfigured`, `git_host`,
and `versioning` from the [Configuration](#8-configuration) example.

**From 4.x:** run `bash install.sh --update`. Old commands are removed and new ones installed. Then delete the `engines:`,
`layer_overrides:`, `layer_models:`, and `fallback:` blocks from `project.config.md`, and run `/dp-setup models auto`.

| Old (4.x) | New (5.x) |
|-----------|-----------|
| `/ceo` | `/dp-deliver` |
| `/dp-plan` | `/dp-plan` (same) |
| `/dp-autofix` and `/dp-review-fix` | `/dp-pr` |
| `/dp-rollback` | `/dp-release rollback` |
| `/dp-config` | `/dp-setup` |
| OpenCode, Antigravity, `--opencode`, `AGENTS.md` | Removed (Claude only) |

---

## For DevPilot contributors

<details>
<summary>How DevPilot is built</summary>

```
.claude/commands/   the 11 /dp-* commands
.claude/agents/     team-ba · team-lead · team-frontend (Angular) · team-dotnet (.NET) · team-python (Python) · team-qa
                    + review-* independent code reviewers + egm-* zero-context spec reviewers (vendored from Elephant-Goldfish)
.claude/skills/    26 native Claude Code skills: stack skills load on matching files,
                    the rest when a command or agent needs them (index: .claude/skills/README.md)
.devpilot/rules/    coding rules for angular, dotnet, sqlserver
.devpilot/process.md  the full delivery process: phases, gates, roles
.devpilot/reliability-checklist.md  review items triggered by the diff (grows from real misses: review-metrics.sh)
.devpilot/egm/      Google's Elephant-Goldfish Model (Apache-2.0) — refresh with scripts/sync-egm.sh
scripts/            tracker.sh (+ jira.sh · azdo.sh · github.sh) · open-pr.sh · version.sh · close-delivery.sh
                    · git flow · tests · CI · deploy · health check
tests/run.sh        test suite for the scripts · tests/e2e.sh end-to-end delivery simulation
install.sh          installer and --update
CHANGELOG.md        release notes; pushing a tag vX.Y.Z publishes that section as a GitHub Release
```

**Saving tokens.** Only each skill's one-line description stays in context; its body loads when needed.
Agents preload one short rules skill (`core-rules`); Claude loads `angular-dev` when it edits a component,
`efcore-sqlserver` when it edits a migration, and so on.
They find the right code files through a small project index (`scripts/scope.sh`) instead of reading
the whole repository. Test output is summarized. Simple tasks run on Haiku, hard tasks on Opus.

**Rolling out to many repositories:** `bash scripts/update-org.sh <github-org> --merge`, or
`AZDO_PAT=… bash scripts/update-org.sh https://dev.azure.com/<org>[/<project>] --merge`. It opens one update PR per repository, into `develop`.
Each PR body lists the files kept because the team edited them, and the files added.

**Real-app check:** `tests/real-app.sh` creates a real Angular + .NET + EF Core app, installs DevPilot and runs the generated build and tests.
It runs weekly in CI (`.github/workflows/real-app.yml`).

**Contributing:** use [Conventional Commits](https://www.conventionalcommits.org), keep one change per commit, and run
`bash tests/run.sh` and `bash tests/e2e.sh` before pushing. Every change goes to `main` through a pull request.
DevPilot runs its own commit gate in `enforce` mode: install the hook once (`bash scripts/install-git-hooks.sh`),
and end each commit with the trailer `bash scripts/commit-gate.sh stamp` prints. `Verified: tests` means
`bash tests/run.sh` passed on exactly that tree; otherwise write `Verified: none` plus `Unverified-Reason: <why>`.
CI reports PR commits without a trailer.

**Releasing DevPilot:** bump `VERSION` and the README badge, add the version's section to `CHANGELOG.md`, merge,
then push the tag (`git tag v5.5.0 && git push origin v5.5.0`), or run the `release` workflow by hand on `main`
(Actions → release → Run workflow), which tags `v<VERSION>` itself. Either way it publishes the GitHub Release.
</details>

## License

[MIT](LICENSE). Free to use in any project, commercial or not.

`.devpilot/egm/` and `.claude/agents/egm-*.md` are Google's Elephant-Goldfish Model, Copyright Google LLC,
used under the [Apache License 2.0](.devpilot/egm/LICENSE); `.devpilot/egm/UPSTREAM` records the version.
