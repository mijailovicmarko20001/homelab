# 0007: Scan for secrets at write time and at commit time

- **Status:** accepted
- **Date:** 2026-12-08

## Context

The whole lab must be rebuildable from this repo, so the repo will be pushed to GitHub and, later, read by CI. A k3s join token or an admin kubeconfig committed once stays in Git history for good. Both a human and an AI assistant (Claude Code) write files here, and both can make mistakes.

## Options

1. **`.gitignore` only**: free, but it matches file names, not contents. A token pasted into a runbook sails through.
2. **gitleaks in a git pre-commit hook**: scans the staged changes of every commit, by anyone. Catches it before it enters history, but only at commit time.
3. **gitleaks in a Claude Code `PreToolUse` hook**: scans what Claude is about to write and blocks the write. Stops a secret before it even reaches the disk, but only covers Claude.
4. **GitHub secret scanning / push protection**: server-side, no setup on the workstation, but only once the repo is on GitHub, and only at push time.

For the git hook, the hook runner is a sub-choice. The **pre-commit framework** pins hook versions in a YAML file and runs the same way in CI; a hand-written `.git/hooks/pre-commit` script has no dependencies but isn't versioned with the repo and doesn't carry over to CI.

## Decision

Layers 1 + 2 + 3 now, layer 4 when the repo is on GitHub ([runbook 09](../runbooks/09-ci.md) step 1, part of [ADR-0008](0008-agents-in-ci.md)):

- `.gitignore` for known secret file names.
- gitleaks via the pre-commit framework (`.pre-commit-config.yaml`), with lab-specific rules for k3s tokens and kubeconfig client keys in `.gitleaks.toml`.
- A Claude Code `PreToolUse` hook on `Write|Edit` (`.claude/hooks/scan-secrets.sh`, registered in `.claude/settings.json`) using the same `.gitleaks.toml`.
- The k3s agent reads its join token from a root-only file on the node (`token-file:`), so no config file in the repo ever needs a secret.

## Consequences

- Every clone needs `pre-commit install` once ([runbook 00](../runbooks/00-workstation-setup.md)); without it, only `.gitignore` protects commits.
- One rules file (`.gitleaks.toml`) serves both hooks and CI's scan of the whole history ([runbook 09](../runbooks/09-ci.md)).
- The Claude hook only sees Claude's Write and Edit tools. A file Claude creates through a shell command (`echo ... > file`) isn't scanned until the git hook runs at commit time.
- `git commit --no-verify` skips the git hook. Never use it to get past a gitleaks finding; fix the content or add a reviewed allowlist entry instead.
- False positives are possible. Handle them with an `[allowlist]` in `.gitleaks.toml`, never by turning a hook off.
- To reverse: delete the hook entries and config files; nothing else depends on them.
