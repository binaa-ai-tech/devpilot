# devpilot Skills — the team's operating manual (Angular + .NET / Python)

Each skill is a short, principle-driven playbook, stored as a native Claude Code skill
(`.claude/skills/<name>/SKILL.md`). **Token discipline:** only each skill's one-line description
sits in context; the body loads when needed. `core-rules` is preloaded into every team agent
(`skills:` in its frontmatter). Stack skills carry `paths:` globs, so Claude loads them
automatically when it edits matching files (`angular-dev` on `*.component.ts`, `efcore-sqlserver`
on `Migrations/**`, …); commands and agents load the others by name at the step that needs them.
All are `user-invocable: false` — the `/` menu shows only the `/dp-*` commands.

## Always (every agent) — read once
| Skill | Purpose |
|-------|---------|
| `core-rules` | The non-negotiables: autonomy, spec-first, scope, typing, verification, logging. |

## Planning / PM (BA / Team Lead — `/dp-plan`, `/dp-sprint`)
| Skill | Purpose |
|-------|---------|
| `definition-of-ready` | Entry gate (clear, testable, sized, deduped, spec reviewed) + thin vertical slicing, sizing & sequencing. |
| `spec-review` | Elephant-Goldfish: the spec must survive zero-context reviewers before code (`/dp-spec`). |
| `architecture-guard` | Keep changes in the right layer (Controller→Service→Repository; smart/dumb components). |

## Angular (Frontend Developer)
| Skill | Purpose |
|-------|---------|
| `angular-dev` | Standalone + signals + zoneless-safe components, HTTP services/interceptors, lazy routes, typed forms, i18n. |
| `angular-testing` | Vitest + TestBed specs, `HttpTestingController`, harnesses, stubbed signal services. |
| `accessibility` | WCAG 2.2 AA gate for UI (keyboard, focus, labels, contrast, target size, live regions). |

## .NET (Backend Developer)
| Skill | Purpose |
|-------|---------|
| `dotnet-api` | ASP.NET Core endpoints: DTOs, ProblemDetails, validation, auth + ownership, versioning, logging/resilience. |
| `efcore-sqlserver` | Expand/contract migrations, idempotent scripts, no-N+1 queries, indexes, pagination. |
| `dotnet-testing` | xUnit units + `WebApplicationFactory` integration tests on real SQL Server (Testcontainers + Respawn). |
| `api-contract` | Committed OpenAPI → generated Angular client; snapshot + breaking-change checks. |

## Python (Backend Developer, `stack.backend: python`)
| Skill | Purpose |
|-------|---------|
| `python-api` | FastAPI endpoints, Pydantic schemas, async I/O, typed errors, settings, logging, LiveKit / LLM agent tools. |
| `python-testing` | pytest units + `httpx` integration tests against the real app; fakes at the adapter boundary. |

## Testing & QA (QA Engineer, `/dp-test`)
| Skill | Purpose |
|-------|---------|
| `test-design` | Derive cases from ACs (boundaries, negatives, traceability), pick the pyramid layer, mutation mindset. |
| `ui-e2e-playwright` | Full UI testing: journeys, auth once, API seeding, axe a11y, visual + mobile, traces. |
| `token-lean-testing` | Run suites via `scripts/run-tests.sh` — full log on disk, only failures in context. |
| `test-guard` | Enforcement gate — no changed source file ships without a test (`scripts/test-guard.sh`). |
| `verify-change` | Verification = running the change: start the app, drive the journeys the diff touches (feature map), keep evidence (`scripts/verify.sh`). |
| `performance` | Code performance checklist + k6 / web-vitals budgets. |

## Maintenance
| Skill | Purpose |
|-------|---------|
| `stack-upgrade` | Angular / .NET / EF Core / xUnit version upgrades — one hop per PR, pipelines regenerated. |

## Review, merge & ship (Team Lead)
| Skill | Purpose |
|-------|---------|
| `review-checklist` | The code-review standard for the independent `review-*` agents: order, what counts as a finding, labels, verdicts; clean-code + PR hygiene. |
| `security-scan` | Threat model at design time; diff checklist incl. secrets, PII, dependencies. |
| `definition-of-done` | Per-role DoD gate before handoff. |
| `auto-merge` | The gate ladder + bounded fix loop a robot must pass to merge a PR. |
| `release-ops` | CI/CD, SemVer, DEV→SIT→UAT→PRD gates, feature flags, SLOs, postmortems. |

## Whenever something fails
| Skill | Purpose |
|-------|---------|
| `self-heal` | Root-cause debugging, 3-attempt build/test recovery, limit fallback. |
