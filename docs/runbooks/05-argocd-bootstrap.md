# 05: Bootstrap Argo CD

Installs Argo CD with Helm, then hands it the root Application, after which the cluster follows the repo on GitHub. Everything runs on your workstation, from the repo root, after [04-claude-readonly-access](04-claude-readonly-access.md) (Argo CD takes over the identity created there). It needs the `klab` alias ([runbook 03](03-k3s-install.md), step 6) and Helm (step 2 installs it).

Why: [ADR-0005](../decisions/0005-gitops-tool.md) (Argo CD) and [ADR-0012](../decisions/0012-claude-readonly-cluster-identity.md) (Claude's read-only view of it).
The files are [`infrastructure/argocd/values.yaml`](../../infrastructure/argocd/values.yaml) (Helm values), [`clusters/homelab/root.yaml`](../../clusters/homelab/root.yaml) (the root Application) and the Applications in [`clusters/homelab/apps/`](../../clusters/homelab/apps/).

How it fits together:

- Helm installs Argo CD once, by hand (step 2). Argo CD doesn't manage itself yet.
- `root.yaml` is the last manifest you apply by hand (step 5). It points Argo CD at `clusters/homelab/apps/`.
- Each file in `clusters/homelab/apps/` is an Application for one folder: `infrastructure/claude-readonly/` (sync wave -1) and `apps/hello/` (wave 0).
- From then on, a change reaches the cluster by commit and push. Argo CD checks GitHub every 2-3 minutes.

Versions: chart `argo-cd` **10.20.12**, which installs Argo CD **v3.6.6** (tested by the Argo CD project with Kubernetes 1.37). Find newer ones with `helm search repo argo/argo-cd --versions | head` and the [Argo CD releases](https://github.com/argoproj/argo-cd/releases).

The initial admin password is a credential. It goes from the cluster to your clipboard and your password manager, never into a file, a chat or the repo.

## 1. Push the GitOps files first

Argo CD reads the repo from GitHub, not from your Mac. Anything not pushed doesn't exist for it.

```bash
# on workstation, from the repo root
git status --short    # nothing under clusters/, infrastructure/ or apps/
git push
git log origin/main --oneline -1 -- clusters/homelab/root.yaml
```

**Verify:** `git status` shows no changes under those folders, and the last command prints a commit (the one that added `root.yaml`). If it prints nothing, the files aren't on GitHub yet.

## 2. Install Argo CD with Helm

If Helm isn't installed yet (this runbook was written with Helm v4.3.2):

```bash
# on workstation
brew install helm
helm version    # v4.x
```

`--kubeconfig` matters: plain `helm` uses `~/.kube/config`, which is one of your other clusters.

```bash
# on workstation, from the repo root
helm repo add argo https://argoproj.github.io/argo-helm
helm repo update argo
helm upgrade --install argocd argo/argo-cd \
  --kubeconfig "$HOME/.kube/homelab.yaml" \
  --namespace argocd --create-namespace \
  --version 10.20.12 \
  --values infrastructure/argocd/values.yaml \
  --wait --timeout 10m
```

`upgrade --install` installs the first time and upgrades after that, so the same command (with a new `--version`) upgrades Argo CD later. `--wait` returns once every pod is ready; the first run pulls about 300 MB of images, hence the long timeout.

**Verify:**

```bash
# on workstation
helm --kubeconfig "$HOME/.kube/homelab.yaml" -n argocd list
klab -n argocd get pods
```

`helm list` shows `argocd` with chart `argo-cd-10.20.12`, app version `v3.6.6`, status `deployed`. The pods are all `Running` and `1/1`: `argocd-application-controller-0`, `argocd-applicationset-controller-...`, `argocd-redis-...`, `argocd-repo-server-...`, `argocd-server-...`. (The `argocd-redis-secret-init` job ran during the install; it may show `Completed` or be gone.) No `dex` or `notifications` pods: they're turned off in the values.

## 3. Log in and change the admin password

Copy the generated password to the clipboard without printing it:

```bash
# on workstation
klab -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d | pbcopy
```

Open the UI through a port-forward (it runs until you press Ctrl+C, so use a second terminal tab). Once Traefik ends TLS with the lab's CA, <https://argocd.lab.home.arpa> works without one ([runbook 13](13-traefik-tls.md), step 5).

```bash
# on workstation
klab -n argocd port-forward svc/argocd-server 8080:443
```

1. Open <https://localhost:8080>. The browser warns about the certificate. On a fresh install Argo CD uses a self-signed one. After runbook 13 its certificate comes from the lab's CA, but it's issued for Argo CD's names inside the cluster, not `localhost`, so the browser still warns. Accept it for localhost.
2. Log in as `admin` and paste the password.
3. **User Info** (left bar) -> **Update Password**: set a new one and save it in your password manager.
4. Log out and back in with the new password.

Then delete the generated one, which Argo CD no longer uses, and clear the clipboard:

```bash
# on workstation
klab -n argocd delete secret argocd-initial-admin-secret
pbcopy < /dev/null
```

**Verify:** logging in with the new password works, and `klab -n argocd get secret argocd-initial-admin-secret` says `NotFound`.

## 4. Check what Claude can see

The values set `createAggregateRoles: true`, which extends the built-in `view` role to Argo CD's Applications. Claude's identity is bound to `view`, so it can read sync status but still not Secrets.

```bash
# on workstation
kc() { kubectl --kubeconfig="$HOME/.kube/homelab-claude.yaml" "$@"; }
kc auth can-i list applications.argoproj.io -n argocd        # yes
kc auth can-i create applications.argoproj.io -n argocd      # no
kc auth can-i get secrets -n argocd                          # no
```

**Verify:** the three answers are `yes`, `no`, `no`.

## 5. Apply the root Application

This is the last `apply` by hand. After it, changes go through Git.

```bash
# on workstation, from the repo root
klab apply -f clusters/homelab/root.yaml
```

**Verify** (within about 3 minutes; repeat until it settles):

```bash
# on workstation
klab -n argocd get applications
klab -n hello get deploy,pods,svc
```

Expect three Applications, all `Synced` and `Healthy`: `root`, `claude-readonly` and `hello`. In the `hello` namespace: deployment `hello` at `2/2`, two pods `Running`, and the service `hello`. The UI at <https://localhost:8080> shows the same as a tree.

If an Application stays `OutOfSync` or `Degraded`, open it in the UI (or run `klab -n argocd describe application NAME`); the reason is under its conditions and in the events of the failing resource.

Argo CD has now adopted `claude-readonly` too. Check Claude still has access: `kc auth whoami` (the function from step 4; define it again in a new terminal) shows `system:serviceaccount:claude-readonly:claude`.

## 6. Test GitOps

**Change from Git.** Set `replicas: 3` in [`apps/hello/deployment-hello.yaml`](../../apps/hello/deployment-hello.yaml), then:

```bash
# on workstation, from the repo root
git add apps/hello/deployment-hello.yaml
git commit -m "Scale hello to 3 replicas"
git push
```

**Verify:** within about 3 minutes, `klab -n hello get deploy hello` shows `3/3`. (In a hurry: **Refresh** on the `hello` app in the UI checks GitHub at once.)

**Self-heal.** Change the cluster by hand, the way you won't from now on, and watch Argo CD undo it:

```bash
# on workstation
klab -n hello scale deployment hello --replicas=1
klab -n hello get deploy hello -w    # Ctrl+C once it's back
```

**Verify:** the deployment goes to `1` and back to `3` within seconds: Git wins.

## 7. Upgrade later (when needed)

Read the [upgrade notes](https://argo-cd.readthedocs.io/en/stable/operator-manual/upgrading/overview/) for every minor version you cross, update the version comment in `values.yaml`, and re-run step 2 with the new `--version`. Then repeat step 2's verify and check the Applications are still `Synced`.

## 8. Record it

- Tick "Bootstrap it pointing at `clusters/homelab/`", "Lay out ..." and "Recreate the smoke-test app ..." in Phase 3 of the [plan](../plan.md).
- Tick the runbook 05 follow-up in the [2026-12-18 journal entry](../journal/2026-12-18-claude-readonly-identity.md).
- Update [`docs/architecture.md`](../architecture.md): changes now go through Git and Argo CD, not by hand; the root app and its children; where the admin password lives (your password manager).
- Write a journal entry for the day, including anything that didn't go as written here.
- Commit. The admin password lives only in your password manager.
