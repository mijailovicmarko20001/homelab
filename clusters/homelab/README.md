# clusters/homelab

Phase 3. The GitOps entry point: the Argo CD app-of-apps ([ADR-0005](../../docs/decisions/0005-gitops-tool.md)) that points at `infrastructure/` and `apps/`, in dependency order.

- `root.yaml`: the root Application, applied by hand once ([runbook 05](../../docs/runbooks/05-argocd-bootstrap.md)).
- `apps/`: one Application per component folder. Add a file here to deploy a new one; the `argocd.argoproj.io/sync-wave` annotation sets the order (infrastructure `-1`, apps `0`).
