# Runbooks

Step-by-step procedures, in the order you run them. Every command says which host it runs on, and every risky step has a "verify". Config files are copied from [bootstrap/](../../bootstrap/), never retyped.

New runbook: use the `/new-runbook` skill in Claude Code, or copy the shape of an existing one.

| # | Runbook | Phase |
| --- | --- | --- |
| 00 | [Set up your workstation](00-workstation-setup.md) | 0 |
| 01 | [Install Debian on a node](01-os-install.md) | 1 |
| 02 | [Prepare a node for Kubernetes](02-node-prep.md) | 1 |
| 03 | [Install k3s by hand](03-k3s-install.md) | 2 |
| 04 | [Read-only cluster access for Claude](04-claude-readonly-access.md) | 3 |
| 05 | [Bootstrap Argo CD](05-argocd-bootstrap.md) | 3 |
| 06 | [MetalLB](06-metallb.md) | 4 |
| 07 | [Traefik](07-traefik.md) | 4 |
| 08 | [Temporary desktop workload on hl-node1](08-temporary-desktop.md) | side quest |
| 09 | [CI: required checks, Renovate and an agent review](09-ci.md) | repo tooling |
| 10 | [cert-manager](10-cert-manager.md) | 4 |
| 11 | [External Secrets with Bitwarden](11-external-secrets.md) | 4 |
| 12 | [Nightly agent findings on a Project board](12-nightly-agent-findings.md) | repo tooling |
| 13 | [Traefik ends TLS, with the lab's CA](13-traefik-tls.md) | 4 |

Next ones (to write as we get there): Longhorn, ...
