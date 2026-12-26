# 0008: AI agents in the CI/CD pipeline

- **Status:** accepted
- **Date:** 2026-12-25 (proposed 2026-12-08)

## Context

The owner is a DevOps engineer and wants to learn how AI agents fit into modern delivery pipelines, using this repo as the practice ground. There is already a local, read-only review agent (`.claude/agents/repo-consistency-reviewer.md`) and deterministic checks (pre-commit: gitleaks, yamllint, kubeconform, hygiene hooks). The open question is what runs in CI, and where an agent adds something a linter can't.

What a linter can check: syntax, schema (kubeconform), pinned versions, secrets. What an agent can check: whether a runbook still matches the bootstrap files, whether a change follows the phase plan, whether an ADR's reasoning holds up, what a Renovate version bump actually changes in the upstream release notes.

Two facts settle more than they seem to:

- **`main` is the cluster.** Argo CD deploys whatever lands on it, and today anything can be pushed there directly. A gate on `main` is the real gain here, agent or not.
- **The local reviewer earned its place.** Over 13 runs it caught a command block that would have wiped the k3s server, two loopholes in Claude's permission rules and a lot of drift between copies. It also missed everything that only shows up when a command runs ([journal, 2026-12-25](../journal/2026-12-25-ci-and-agent-review.md)).

## Options

1. **Deterministic CI only.** GitHub Actions runs `pre-commit run --all-files`, plus kubeconform on manifests from Phase 3, plus Renovate for version bumps. Cheap, repeatable, no API key. Learns nothing about agents.
2. **Claude Code GitHub Action.** The official action runs Claude on pull requests: an automatic review using the `repo-consistency-reviewer` instructions, and `@claude` mentions in PR comments. Least plumbing; less control over the exact prompt and tool permissions.
3. **Headless Claude Code (`claude -p`) as a plain CI step.** A workflow job installs the CLI and runs the reviewer agent with a fixed prompt and read-only tools, then posts the result as a PR comment or job summary. More plumbing, but every part is visible and the same pattern works in other CI systems (e.g. Azure DevOps).
4. **Layered: option 1 gates, option 2 or 3 advises.** Deterministic checks are required status checks that block a merge; the agent review is advisory and never blocks, because its output isn't deterministic.

Things to weigh whichever option wins:

- **Cost and keys:** an Anthropic API key bills per run. Claude Code also accepts a long-lived token from a Claude subscription (`claude setup-token`), which the owner's personal Pro plan includes at no extra cost; CI runs then count against the same usage limits as interactive use.
- **Prompt injection:** an agent reading PR content can be steered by that content. Low risk while only the owner opens PRs; keep the agent's CI tools read-only regardless.
- **Agents on Renovate PRs:** a good use later. But Renovate's PR text is upstream release notes, written by strangers, and summarising a changelog needs web access. Both raise the injection risk, so this waits for a separate look.

## Decision

Option 4, with option 3 as the advisory part:

- **The gate:** a `checks` workflow runs pre-commit and a full-history gitleaks scan on every pull request. A GitHub ruleset on `main` requires a pull request and both checks, and blocks force pushes and deletion. Renovate proposes version bumps as pull requests that pass through the same gate.
- **The advice:** an `agent-review` workflow runs `claude -p` as the `repo-consistency-reviewer` on the owner's own pull requests and posts its report as a comment. It authenticates with `CLAUDE_CODE_OAUTH_TOKEN`, a token from the owner's **personal** Pro plan, stored as a repository secret.

[Runbook 09](../runbooks/09-ci.md) sets it all up.

## Consequences

- **Easier:** nothing reaches the cluster without passing the checks. Version bumps arrive as reviewable pull requests instead of being remembered. The pattern (read-only tools, a fixed prompt, output posted by a separate job) carries over to other CI systems.
- **Harder:** every change goes through a branch and a pull request, including one-line doc fixes. A gitleaks bump needs its checksum updated by hand.
- **Agent safety rules:**
  - runs only on `pull_request` from this repo, never `pull_request_target`, and only for the owner's non-draft PRs;
  - `--permission-mode dontAsk` with read-only tools, and no web access;
  - the job that runs the agent has a read-only GitHub token and no token in `.git/config`; a separate job posts the comment;
  - the report is checked for the token before it leaves the job;
  - a path filter, a turn cap and a timeout keep usage on the shared Pro limits down.
- **The token is the main asset:** anyone holding it can use the owner's Pro plan. If it leaks, revoke it from the Claude account, create a new one with `claude setup-token` and replace the secret.
- **Not covered by Renovate:** Argo CD's own chart version (in runbook 05), the k3s version and kubeconform's matching Kubernetes version, and kubeconform itself with its two pinned schema commits. They stay manual (runbook 09 step 6 lists them).
- **Reversing it:** disable or delete the ruleset in the repo settings, then remove `.github/`. Removing only `agent-review.yml`, `agent-findings.yml` (ADR-0016, which uses the same secret) and the secret drops back to option 1.
- **Extended by [ADR-0016](0016-nightly-agent-findings.md):** a nightly run of the same kind of agent over the whole repo, which files its findings as issues.
