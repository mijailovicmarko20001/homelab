# 0012: Read-only cluster identity for Claude

- **Status:** accepted
- **Date:** 2026-12-18

## Context

Claude Code runs `kubectl` against the lab to check things. It used the owner's admin kubeconfig, so the only thing between Claude and every secret in the cluster (and every change) was its permission rules. Those rules match text patterns in commands: a review found that `kubectl get -A secrets`, an env prefix or the owner's `klab` alias got past the first version. The rules were tightened (2026-12-18), but a pattern can't cover every way to write a command, for example a script file or `cat` on the kubeconfig.

From Phase 3 on, Argo CD changes the cluster from Git, so Claude never needs to write to the cluster at all.

## Options

1. **Permission rules only**: nothing to set up. A guardrail, not a boundary: one command shape nobody thought of is enough.
2. **A read-only Kubernetes identity for Claude**: a ServiceAccount bound to the built-in `view` ClusterRole, which by design can't read Secrets or change anything, plus a small ClusterRole for cluster-wide objects (nodes, storage classes, CRDs). Claude gets its own kubeconfig with that identity. The API server enforces it, whatever the command looks like. Costs one more kubeconfig and a token to look after.
3. **No cluster access for Claude**: safest, but Claude can't check the cluster's state, which is most of its value while debugging.

## Decision

Option 2, on top of the permission rules: ServiceAccount `claude` in namespace `claude-readonly` ([`infrastructure/claude-readonly/`](../../infrastructure/claude-readonly/)), kubeconfig `~/.kube/homelab-claude.yaml`, which Claude's local settings use as `KUBECONFIG`. Set up in [runbook 04](../runbooks/04-claude-readonly-access.md).

## Consequences

- Claude can read pods, logs, events, deployments, nodes and so on; reading Secrets and any change is refused by the API server (`Forbidden`).
- The token is long-lived (a `kubernetes.io/service-account-token` Secret), stored only in the cluster and in the owner's kubeconfig file, never in this repo. Deleting that Secret revokes it; applying the manifests again creates a new one.
- The permission rules stay as a second layer: Claude may not read `~/.kube/` or run commands that name the admin kubeconfig (`~/.kube/homelab.yaml`), so it can't step around this identity.
- Argo CD manages these manifests once `infrastructure/` is synced (Phase 3).
- To reverse: point `KUBECONFIG` in `.claude/settings.local.json` back at the admin file and run `klab delete -k infrastructure/claude-readonly` (namespace, ServiceAccount, token, ClusterRole and both bindings).
