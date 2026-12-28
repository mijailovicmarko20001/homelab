# Lab journal

Dated notes on what actually happened while building the lab: what you tried, what broke, and how you fixed it.

Runbooks record the clean path. The journal records the messy one, which is where most of the learning is.

## How to use it

- One file per session: `YYYY-MM-DD-short-topic.md` (for example `2026-12-14-debian-install.md`).
- Write it while you work, or right after. Rough notes are fine; it's not a runbook.
- No secrets here either. The gitleaks hooks check these files too.
- When a fix turns out to be reusable, move it into a runbook. When you chose between options, write an ADR and link it from the entry.

## Template

```markdown
# YYYY-MM-DD: Short topic

## Goal

What I set out to do (link the plan item or runbook).

## What happened

- Step, result, surprise.

## What broke and how I fixed it

- Symptom: ...
- Cause: ...
- Fix: ...

## Follow-ups

- [ ] Runbook or inventory change this needs
- [ ] Question to look into
```

## Entries

Newest first.

| Date | Topic |
| --- | --- |
| [2026-12-28](2026-12-28-traefik-tls.md) | Traefik ends TLS, and re-encrypts to Argo CD |
| [2026-12-26](2026-12-26-external-secrets.md) | External Secrets with Bitwarden |
| [2026-12-26](2026-12-26-cert-manager.md) | Secrets from Bitwarden, and cert-manager with the lab's own CA |
| [2026-12-25](2026-12-25-ci-and-agent-review.md) | What the reviewer caught, and CI with an agent review |
| [2026-12-24](2026-12-24-temporary-desktop.md) | A temporary desktop with Vivado on hl-node1 |
| [2026-12-21](2026-12-21-traefik.md) | Traefik, routed with the Gateway API |
| [2026-12-20](2026-12-20-metallb.md) | Phase 3 closed, MetalLB in Layer 2 mode |
| [2026-12-18](2026-12-18-argocd-bootstrap.md) | Argo CD bootstrap |
| [2026-12-18](2026-12-18-claude-readonly-identity.md) | A read-only cluster identity for Claude |
| [2026-12-17](2026-12-17-k3s-agent-and-smoke-test.md) | k3s agent, kubectl on the Mac, smoke test |
| [2026-12-15](2026-12-15-ipv6-off-and-k3s-server.md) | IPv6 off, and the k3s server |
| [2026-12-14](2026-12-14-node-prep-script.md) | Node prep, and a script for it |
| [2026-12-12](2026-12-12-static-ips-and-ssh.md) | Static IPs and SSH setup |
| [2026-12-09](2026-12-09-network-and-first-install.md) | Network check and first Debian install |
