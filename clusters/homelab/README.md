# clusters/homelab

Phases 3-4. The GitOps entry point: the Argo CD app-of-apps ([ADR-0005](../../docs/decisions/0005-gitops-tool.md)) that points at `infrastructure/` and `apps/`, in dependency order.

- `root.yaml`: the root Application, applied by hand once ([runbook 05](../../docs/runbooks/05-argocd-bootstrap.md)).
- `apps/`: one Application per component folder. Add a file here to deploy a new one; the `argocd.argoproj.io/sync-wave` annotation sets the order, and each wave waits for the one before to be Healthy:

| Wave | Applications |
| --- | --- |
| `-10` | `metallb` (the chart) |
| `-9` | `metallb-config` (its IP pool; needs MetalLB's CRDs and webhook) |
| `-8` | `traefik` (the chart; its Service needs MetalLB's pool for `192.168.1.30`) |
| `-7` | free (only for something that needs Traefik but not cert-manager) |
| `-6` | `cert-manager` (the chart) |
| `-5` | `cert-manager-config` (the lab's CA and its issuers; needs cert-manager's CRDs and webhook) |
| `-4` | `external-secrets` (the chart, Bitwarden's SDK server and its certificate; needs the lab's CA) and `traefik-tls` (the wildcard certificate, the HTTPS listener and the redirect; needs the lab's CA) |
| `-3` | `external-secrets-config` (the Bitwarden store and a smoke test; needs the token Secret from runbook 11 step 4) and `argocd-routes` (Argo CD's UI through Traefik: its HTTPRoute, certificate and BackendTLSPolicy; needs `traefik-tls`'s HTTPS listener) |
| `-2` | free for the next component; after that, later components need `claude-readonly` moved or the waves renumbered |
| `-1` | `claude-readonly` |
| `0` | apps (`hello`) |
