# infrastructure

Phases 3-5. One folder per platform component:

- `argocd/` (Phase 3): Helm values for Argo CD, installed by hand once, plus `routes/` for its UI through Traefik ([ADR-0005](../docs/decisions/0005-gitops-tool.md), [runbook 05](../docs/runbooks/05-argocd-bootstrap.md))
- `claude-readonly/` (Phase 3): a read-only identity for Claude Code ([ADR-0012](../docs/decisions/0012-claude-readonly-cluster-identity.md), [runbook 04](../docs/runbooks/04-claude-readonly-access.md))
- `metallb/` (Phase 4): Helm values for MetalLB in Layer 2 mode, plus its IP pool in `config/` ([ADR-0003](../docs/decisions/0003-disable-bundled-lb-and-ingress.md), [runbook 06](../docs/runbooks/06-metallb.md))
- `traefik/` (Phase 4): Helm values for Traefik, routing with Gateway API ([ADR-0013](../docs/decisions/0013-gateway-api-for-routing.md), [runbook 07](../docs/runbooks/07-traefik.md)), and in `tls/` its wildcard certificate, HTTPS listener and redirect ([ADR-0017](../docs/decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md), [runbook 13](../docs/runbooks/13-traefik-tls.md))
- `cert-manager/` (Phase 4): Helm values for cert-manager, plus the lab's internal CA and its issuers in `config/` ([ADR-0015](../docs/decisions/0015-cluster-secrets.md), [runbook 10](../docs/runbooks/10-cert-manager.md))
- `external-secrets/` (Phase 4): Helm values for External Secrets with Bitwarden's SDK server, its certificate in `tls/`, and the Bitwarden store and a smoke test in `config/` ([ADR-0015](../docs/decisions/0015-cluster-secrets.md), [runbook 11](../docs/runbooks/11-external-secrets.md))
- `longhorn/`
- `monitoring/` (kube-prometheus-stack, Loki), `velero/`
