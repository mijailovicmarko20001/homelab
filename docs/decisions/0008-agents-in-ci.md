# 0008: AI agents in the CI/CD pipeline

- **Status:** proposed (decide once the `repo-consistency-reviewer` agent has been used locally for a few weeks and the repo is on GitHub)
- **Date:** 2026-12-08

## Context

The owner is a DevOps engineer and wants to learn how AI agents fit into modern delivery pipelines, using this repo as the practice ground. There is already a local, read-only review agent (`.claude/agents/repo-consistency-reviewer.md`) and deterministic checks (pre-commit: gitleaks, yamllint, hygiene hooks). The open question is what runs in CI, and where an agent adds something a linter can't.

What a linter can check: syntax, schema (kubeconform), pinned versions, secrets. What an agent can check: whether a runbook still matches the bootstrap files, whether a change follows the phase plan, whether an ADR's reasoning holds up, what a Renovate version bump actually changes in the upstream release notes.

## Options

1. **Deterministic CI only.** GitHub Actions runs `pre-commit run --all-files`, plus kubeconform on manifests from Phase 3, plus Renovate for version bumps. Cheap, repeatable, no API key. Learns nothing about agents.
2. **Claude Code GitHub Action.** The official action runs Claude on pull requests: an automatic review using the `repo-consistency-reviewer` instructions, and `@claude` mentions in PR comments. Least plumbing; less control over the exact prompt and tool permissions.
3. **Headless Claude Code (`claude -p`) as a plain CI step.** A workflow job installs the CLI and runs the reviewer agent with a fixed prompt and read-only tools, then posts the result as a PR comment or job summary. More plumbing, but every part is visible and the same pattern works in other CI systems (e.g. Azure DevOps).
4. **Layered: option 1 gates, option 2 or 3 advises.** Deterministic checks are required status checks that block a merge; the agent review is advisory and never blocks, because its output isn't deterministic.

Things to weigh whichever option wins:

- **Cost and keys:** an Anthropic API key stored as a CI secret; each run costs money, so trigger it on PRs, not on every push.
- **Prompt injection:** an agent reading PR content can be steered by that content. Low risk while only the owner opens PRs; keep the agent's CI tools read-only regardless.
- **Agents on Renovate PRs:** a good first real use. Renovate opens the bump; the agent reads the changelog and summarises breaking changes for this lab.

## Decision

_Not decided yet._ Leaning towards option 4 (deterministic gate + advisory agent review), choosing between 2 and 3 after trying the local agent.

## Consequences

To be filled in when decided. Whatever is chosen gets its own runbook (`.github/workflows/` setup, secrets, how to read the output).
