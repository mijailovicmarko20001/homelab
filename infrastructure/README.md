# infrastructure

Phases 3-5. One folder per platform component:

- `argocd/` (Phase 3): Helm values for Argo CD, installed by hand once ([ADR-0005](../docs/decisions/0005-gitops-tool.md), [runbook 05](../docs/runbooks/05-argocd-bootstrap.md))
- `claude-readonly/` (Phase 3): a read-only identity for Claude Code ([ADR-0012](../docs/decisions/0012-claude-readonly-cluster-identity.md), [runbook 04](../docs/runbooks/04-claude-readonly-access.md))
- `metallb/`, `traefik/`, `cert-manager/`, `sealed-secrets/` or `sops/`, `longhorn/`
- `monitoring/` (kube-prometheus-stack, Loki), `velero/`
