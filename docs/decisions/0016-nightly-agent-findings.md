# 0016: Nightly agent findings as GitHub issues on a Project board

- **Status:** accepted
- **Date:** 2026-12-26

## Context

[ADR-0008](0008-agents-in-ci.md) put an advisory agent in CI, but only on pull requests, and it only looks at the diff.
Drift that builds up between changes, such as a runbook that no longer matches the plan, or a journal follow-up nobody ticked, shows up only when someone happens to touch those files.
The owner wants a scheduled agent that looks at the whole repo, files a few improvement points overnight, and leaves them to triage in the morning and fix through the usual branch and pull request.
It runs on the same personal Pro-plan token as the PR review, so its usage counts against the limits the owner also uses interactively.
The repo is public: anyone can open an issue, so anything read back from issues is text a stranger may have written.

## Options

1. **One issue per finding, auto-added to a GitHub Project board.** Each finding can be tracked, closed or linked from a pull request (`Fixes #N`) on its own. The workflow's token can't write to a user-owned Project, but the Project's built-in auto-add rule picks up labelled issues, so no extra token is needed.
2. **One digest issue per night with a checklist.** Less noise, but findings can't be closed or linked one by one, and remembering what was already rejected is harder.
3. **A Claude Code cloud scheduled task instead of Actions.** Less plumbing, but it runs outside the repo: the setup isn't visible in the public repo, and it doesn't reuse ADR-0008's token handling and tool rules.

## Decision

Option 1: an `agent-findings` workflow runs every night (and on demand), focuses on one area per weekday, and files at most three issues labelled `agent-finding`, which a GitHub Project adds to its Inbox.
[Runbook 12](../runbooks/12-nightly-agent-findings.md) sets it up.

## Consequences

- **Easier:** drift is found without waiting for a pull request to touch it, and each morning starts with a short, triaged list instead of a full repo review.
- **Harder:** another workflow to maintain, and one run a night on the shared Pro limits, also on quiet days.
- **Agent safety rules** (ADR-0008's, plus):
  - the token is a repository secret, so the real boundary is write access to the repo: anyone who can push a branch could add a workflow that reads it. Today that's the owner and the Renovate app, behind the owner's two-factor login; forks never get repo secrets;
  - within that, the jobs that lead to the agent run only on the `schedule` (always `main`'s copy of the workflow) or when the owner starts it by hand on `main`; the guard checks who started the run and the branch, so `gh workflow run --ref` can't run a branch's edited copy;
  - the job that runs the agent has a read-only token and the same read-only, offline tool rules as the PR review; the Claude token is in the environment of that one step only;
  - what it reads back from GitHub (a separate job with `issues: read`) is the number, title and state of issues that the workflow itself opened, never issue bodies or anything a stranger wrote;
  - its findings are structured JSON, checked by the shell (at most three, files that exist, the token grep), and a separate job with only `issues: write` turns them into issues;
  - `@` mentions in the model's text are neutralised, so a finding never notifies a GitHub user. Only an `@` that follows a letter, digit or underscore is left alone, because GitHub never reads that as a mention.
- **Duplicates:** each finding gets a fingerprint (focus area + file), computed by the shell. An open issue blocks the same fingerprint. Closing an issue as "not planned" blocks it for good, so that's how to say "stop suggesting this"; a duplicate is closed as a duplicate instead, which doesn't block.
- **Not included:** the agent doesn't open pull requests. That needs write tools and a write token, and would be its own decision.
- **Reversing it:** disable the workflow (`gh workflow disable agent-findings.yml`) or delete `agent-findings.yml` and its prompt; the issues and the Project stay until removed by hand.
