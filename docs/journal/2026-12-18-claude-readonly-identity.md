# 2026-12-18: A read-only cluster identity for Claude

## Goal

Before installing Argo CD, make sure Claude Code can read the cluster but can't read Secrets or change anything ([ADR-0012](../decisions/0012-claude-readonly-cluster-identity.md), [runbook 04](../runbooks/04-claude-readonly-access.md)).

## What happened

- A review found that Claude's deny rules only matched exact command shapes: `kubectl get -A secrets`, an env prefix, `kubectl get --raw` or the `klab` alias all got past them. Broadened the rules to match anywhere in a command, and denied `klab` for Claude.
- Since text rules are only a guardrail, gave Claude its own ServiceAccount bound to the built-in `view` role, which can't read Secrets by design. Its kubeconfig, `~/.kube/homelab-claude.yaml`, is now Claude's `KUBECONFIG`.
- Checked it: `kubectl auth whoami` shows the ServiceAccount; `can-i` answers yes for listing pods and no for secrets, creating deployments and deleting nodes.
- Also: the Mac's Docker VM (colima) wouldn't start after the Mac restarted, and VS Code still had no Local Network permission.

## What broke and how I fixed it

- Symptom: `kubectl apply -f infrastructure/claude-readonly` ended with `no matches for kind "Kustomization"`.
  - Cause: `-f` applies every file in the folder, alphabetically, including `kustomization.yaml`, which isn't a cluster object. The order also created the token Secret before its ServiceAccount, and Kubernetes deletes such a Secret.
  - Fix: delete the Secret, then `apply -k` (kustomize orders the objects). Runbook 04 explains it.
- Symptom: `K="kubectl --kubeconfig=..."; $K get nodes` gave `no such file or directory: kubectl --kubeconfig=...`.
  - Cause: zsh doesn't split an unquoted variable into words the way bash does, so the whole string was taken as one command name.
  - Fix: a shell function instead, `kc() { kubectl --kubeconfig=... "$@"; }`.
- Symptom: `colima start` failed with `failed to run attach disk "colima", in use by instance "colima"`.
  - Cause: the Mac restarted while the VM ran, so its disk stayed marked as in use.
  - Fix: checked no VM process was running, then `colima stop --force` cleared the marker and `colima start` worked.
- Symptom: Claude's `kubectl` in VS Code said `no route to host`, while Terminal.app reached the cluster.
  - Cause: VS Code still lacked macOS's Local Network permission ([runbook 00](../runbooks/00-workstation-setup.md#5-allow-local-network-access-macos-15)).
  - Fix: allowed it in System Settings; it worked without restarting VS Code.

## Follow-ups

- [x] Claude's settings also deny shell commands that name the admin kubeconfig (`~/.kube/homelab.yaml`); `kubectl auth whoami` and `can-i` run without asking
- [x] Runbook 05: let the `view` role read Argo CD's Applications, so Claude can see sync status (`createAggregateRoles: true` in the Argo CD values; Claude lists the Applications since the bootstrap)
