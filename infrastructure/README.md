# infrastructure

Phases 3-5. One folder per platform component:

- `claude-readonly/` (Phase 3): a read-only identity for Claude Code ([ADR-0012](../docs/decisions/0012-claude-readonly-cluster-identity.md), [runbook 04](../docs/runbooks/04-claude-readonly-access.md))
- `metallb/`, `traefik/`, `cert-manager/`, `sealed-secrets/` or `sops/`, `longhorn/`
- `monitoring/` (kube-prometheus-stack, Loki), `velero/`
