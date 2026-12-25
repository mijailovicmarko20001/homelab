# 2026-12-18: Argo CD bootstrap

## Goal

Install Argo CD and let it deploy the cluster from Git ([ADR-0005](../decisions/0005-gitops-tool.md), [runbook 05](../runbooks/05-argocd-bootstrap.md)).

## What happened

- Wrote the Helm values, the root Application, two child Applications (`claude-readonly`, `hello`) and runbook 05, then ran it.
- Helm installed chart `argo-cd` 10.20.12 (Argo CD v3.6.6). All five pods came up on hl-node2 and use about 280 MB of RAM together, far below their limits.
- Applied `root.yaml`, the last manifest applied by hand. Soon after, `root`, `claude-readonly` and `hello` were all `Synced` and `Healthy`.
  - Argo CD adopted the identity from runbook 04 without a hiccup; Claude's `kubectl auth whoami` still worked afterwards.
  - Claude can now list Argo CD's Applications with its read-only identity (the aggregate roles from the values).
- GitOps test: pushed `replicas: 3`. Argo CD picked it up about 4 minutes after the previous sync, at its next check of GitHub, and the deployment went to `3/3`.
- Self-heal test: scaled the deployment down by hand (twice to 1 at 2 replicas, once to 1 at 3). Each time it was back at the Git value within about a second.

## What broke and how I fixed it

- Symptom: `git push` asked for a username.
  - Cause: Git gets GitHub logins from the GitHub CLI (`gh auth git-credential`), and its saved token had stopped working (`gh auth status`: `HTTP 401: Bad credentials`).
  - Fix: `gh auth login -h github.com` (HTTPS, browser login), then `git push`.
- Symptom: the first `get applications` showed `hello` and `root` as `Progressing`, with `1/2` pods ready.
  - Cause: nothing wrong; it ran 6 seconds after the pods started, before the second one passed its readiness check. `root` takes its health from its children.
  - Fix: waited; all `Healthy` seconds later.
- Symptom: after pushing `replicas: 3`, still 2 pods.
  - Cause: Argo CD checks GitHub every 2-3 minutes; the push had happened just before.
  - Fix: waited (or **Refresh** in the UI to check at once).

## Follow-ups

- [x] Confirm the admin password was changed in the UI (confirmed 2026-12-25)
- [ ] Confirm `argocd-initial-admin-secret` is gone (runbook 05 step 3); Claude can't check Secrets
- [x] Move Claude's mutating `kubectl`/`helm` rules from `ask` to `deny` (Phase 3)
- [x] Add kubeconform to the commit checks (Phase 3)
