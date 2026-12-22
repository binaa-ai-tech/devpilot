# Code Rules — Router

> Single source of truth for rules, split so each agent reads only what applies.
> DevPilot targets **Angular** frontends and **.NET (ASP.NET Core) + SQL Server** or **Python (FastAPI / asyncio agents)** backends.
>
> **Every agent:** read `.claude/skills/core-rules/SKILL.md` first (the universal
> essentials). Then read ONLY the stack snippet(s) below that match your layer.

## Which snippet to read

| Layer | Read |
|-------|------|
| Frontend (`stack.frontend: angular`) | `.devpilot/rules/angular.md` |
| Backend (`stack.backend: dotnet`) | `.devpilot/rules/dotnet.md` |
| Backend (`stack.backend: python`) | `.devpilot/rules/python.md` |
| Database (`stack.database: sqlserver`) | `.devpilot/rules/sqlserver.md` |

> Anything outside these stacks: follow `core-rules` + the project's existing
> conventions (its lint config, CI, and neighboring code).

---

## Bug fixes (extra rules)
- **Reproduce first.** No fix without a written repro.
- **Add a regression test.** Fails before, passes after.
- **Root cause documented** in the PR — the cause, not just the symptom.

## Hotfixes (production emergencies)
- Branch from the deployed tag, not `main` (`git-flow.sh hotfix-start` does it).
- Minimum diff. No refactoring, no unrelated improvements.
- Check the fix on UAT before prod even under pressure: repeat the failing steps once, minutes not days.
- After production is green: merge into `main`, tag, and merge back into `develop` (`hotfix-finish`).

## AI prompt rules (when briefing a coding tool)
1. Reference `.claude/skills/core-rules/SKILL.md` + the relevant stack snippet.
2. Be autonomous — no "should I continue?" pauses.
3. State which files/dirs are in/out of scope.
4. End with a verification step: `bash scripts/run-tests.sh <angular|dotnet|python|e2e|all>`.
