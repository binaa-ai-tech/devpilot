# REVIEW.md — what a code review of DevPilot looks for

DevPilot is bash scripts, Markdown prompts and an installer that run inside other people's repositories. A bug
here is a bug in every project that uses it. Read from the base branch by the `review-*` agents, `/code-review`
and Claude Code Review. (Projects get `.devpilot/templates/REVIEW.md`, not this file.)

## What 🔴 Important means here
- **A gate that says OK when it did not check** — a swallowed error, a missing tool counted as a pass, a match
  that is too loose. The most expensive bug this repo can have.
- A script that loses or overwrites a team's files, commits, tags or settings.
- A secret printed, logged, committed or passed on a command line.
- Something that breaks on macOS: bash 3.2, BSD `sed` / `awk` / `date`, no GNU-only flags.
- A command, skill or prompt that tells Claude to do something the scripts do not support, or that contradicts
  another file.
- Changed script behaviour with no test in `tests/run.sh`.

## Always check
- `… | grep -q` under `pipefail`; an unquoted variable; a glob that can be empty; `rm -rf` on a variable.
- `install.sh`: a new file is in **both** lists (fresh install and `--update`), and `--update` keeps edited files.
- Azure DevOps, GitHub and Jira behave the same where `tracker.sh` / `git-host.sh` promise it.
- A new script: listed in `.claude/settings.json` permissions and used by a command, agent or skill.
- A rule changed in one place is changed everywhere it is written (`README.md`, `CLAUDE.md`, `process.md`, skills).

## Do not report
- Anything shellcheck reports; long lines in Markdown; `.devpilot/egm/**` (vendored — `scripts/sync-egm.sh`).

## Volume
At most five 🟡 Nits; say how many more there were. On a second review of the same PR, only 🔴 and what changed.

## Evidence
Every finding names `file:line` and the failure. For a script, the command line that shows it.
