---
name: security-scan
description: "Threat model at design time and a diff checklist: access and ownership, injection, SSRF, deserialization, AI prompt injection, secrets, PII, dependencies — and when a suspicion is a finding."
when_to_use: "When a change touches auth, money, personal data, uploads or a trust boundary, and before merge."
user-invocable: false
---
# Security — design it in, then scan the diff

Load **at design time** when a feature touches auth, money, personal data, file uploads, or a new
trust boundary, and **at diff time** before committing auth / input / data-access code and during
review. Covers threat modeling, secrets, personal data, and dependencies.

## Design time — lightweight threat model
For each trust boundary the data crosses (browser→API, API→DB, API→third party):
- **Spoofing** — who is calling? authn at the boundary. **Tampering** — validate every input.
- **Repudiation** — audit-log sensitive actions. **Information disclosure** — what leaks in
  responses, logs, URLs? **Denial of service** — rate limits, pagination, size caps.
- **Elevation of privilege** — authz + ownership on every resource.
Record each mitigation in the plan and give it a test. Deny by default; least privilege; never
roll your own crypto or auth.

## Diff checklist — all code
- [ ] No secrets, tokens, passwords, keys, or connection strings in code, config, tests, or
      fixtures (grep for `password=`, `BEGIN PRIVATE KEY`, long base64/hex). New secrets go in
      `.env.example` redacted + the secret store; code reads a *name* from config.
- [ ] No secrets or PII in logs, URLs, analytics, or error messages.
- [ ] Personal data: only fields the feature needs; encrypted in transit + at rest; retention
      and delete path exist; no real PII copied into dev/test.
- [ ] No shell command, file path, URL, query, template or redirect built from user input: allow-list,
      canonicalize and check the result stays inside the intended folder (path traversal), pass
      arguments as a list, never a string to a shell (command injection).
- [ ] A URL the server fetches on a user's behalf (webhook, import, image proxy) is checked against
      an allow-list of hosts; private and metadata addresses are refused, after every redirect (SSRF).
- [ ] Untrusted data is parsed by a format with no code in it: no `BinaryFormatter`,
      `TypeNameHandling` other than `None`, `pickle`, `yaml.load`; XML with DTDs and external entities off.
- [ ] A CI workflow gets the least `permissions:`, never runs fork code with secrets, and never pastes
      `${{ github.event.* }}` text into a `run:` script (pass it as an env var).
- [ ] New dependency (NuGet/npm) justified, maintained, license-compatible, no known critical CVE;
      lockfile committed. `STRICT=1 bash scripts/audit.sh` scans every npm, NuGet and Python project in
      the repo — exit 1 = vulnerable, exit 2 = a scan could not run, which is not a pass.

## Backend (.NET / SQL Server)
- [ ] All SQL parameterized — EF LINQ or `FromSql` with parameters; `sp_executesql` for dynamic SQL.
- [ ] Every input validated at the API edge; ProblemDetails errors expose no stack/SQL/type names.
- [ ] Every endpoint has `[Authorize]`/policy; **ownership checked** (`/orders/{id}` belongs to caller).
- [ ] File uploads: extension allow-list, content-type check, size limit, stored outside web root.
- [ ] CORS explicit per environment, never `*` with credentials; rate limits on auth/expensive endpoints.

## Frontend (Angular)
- [ ] No `[innerHTML]` with unsanitized content; `bypassSecurityTrust*` only with a written reason.
- [ ] Tokens in httpOnly cookies or memory — never `localStorage`; never in query strings.
- [ ] No API keys, secrets, or internal URLs in the bundle or `environment.ts`.
- [ ] Client-side checks are UX only — the API enforces every rule again.

## AI features (LLM calls, agents, tools)
Prompt injection cannot be filtered away: assume the model can be talked into anything its input says.
- [ ] User text, web pages, files, emails and tool results are **data**: kept apart from the
      instructions, never trusted to change them.
- [ ] A tool the model can call checks the **signed-in user's** permission itself, takes typed and
      validated arguments, and has the narrowest scope; no raw SQL, shell or fetch-any-URL tool.
- [ ] Anything that spends money, deletes, sends or publishes needs a confirmation outside the model.
- [ ] Model output is untrusted input: validated against a schema, encoded before HTML, never executed.
- [ ] No secret or another customer's data in a prompt; token, step and cost limits per request.

## If a secret leaks
Rotate/revoke it **first** (assume compromise), then purge history, then record it in the
postmortem (`release-ops`).

## When is it a finding?
Trace it: **source** (who controls the input) → **no check on the way** → **sink** (what it does), and
who can use it. Report 🔴 only when you are at least 80 % sure of that path; look at the middleware, the
framework default and the caller first. Volume-only denial of service, a missing best practice with no
path to harm, and test-only code are not findings.

## Severity (the `review-checklist` labels)
- 🔴 **Important** (blocks the PR): injection, SSRF, unsafe deserialization, auth bypass or missing
  ownership check, a secret in code, XSS through unsanitized HTML, PII in logs, a tool an injected
  prompt can abuse.
- 🟡 **Nit**: hardening with no traced path — a permissive header, a missing size cap. It becomes 🔴 when
  this diff makes it reachable.
