# 04: Read-only cluster access for Claude

Gives Claude Code its own Kubernetes identity that can read the cluster but can't read Secrets or change anything, and points Claude's `kubectl` at it. Everything runs on your workstation, from the repo root, after [03-k3s-install](03-k3s-install.md) (it needs the `klab` alias from step 6 there).

Why: [ADR-0012](../decisions/0012-claude-readonly-cluster-identity.md). The manifests are in [`infrastructure/claude-readonly/`](../../infrastructure/claude-readonly/).

The token this creates is a credential. It only ever goes from the cluster into `~/.kube/homelab-claude.yaml`; never paste it anywhere, and never paste that file's contents.

## 1. Create the identity

```bash
# on workstation, from the repo root
klab apply -k infrastructure/claude-readonly
```

`-k` (kustomize), not `-f`: it applies the files in the right order, because the ServiceAccount must exist before its token Secret. With `-f`, the files go in alphabetical order (the Secret first, so Kubernetes may delete it), and `kustomization.yaml` fails with `no matches for kind "Kustomization"`. If that happened, delete the Secret and apply again with `-k` (step 4 has the commands).

**Verify:**

```bash
# on workstation
klab -n claude-readonly get serviceaccount,secret
```

Expect the ServiceAccount `claude` and the Secret `claude-token` of type `kubernetes.io/service-account-token` with `DATA 3` (the token, the cluster's CA certificate, the namespace). `DATA 0` means Kubernetes hasn't filled it yet: wait a few seconds and check again.

## 2. Build Claude's kubeconfig

This reads the token and the CA certificate from the cluster and writes them into a new file that only you can read. Nothing is printed.

```bash
# on workstation
F=~/.kube/homelab-claude.yaml
TOKEN=$(klab -n claude-readonly get secret claude-token -o jsonpath='{.data.token}' | base64 -d)
CA=$(klab -n claude-readonly get secret claude-token -o jsonpath='{.data.ca\.crt}')
if [ -z "$TOKEN" ] || [ -z "$CA" ]; then echo "ERROR: token not ready, see step 1"; else
  (umask 077; : > "$F")    # an empty file, readable only by you
  kubectl config --kubeconfig="$F" set-cluster homelab --server=https://192.168.1.11:6443 >/dev/null
  kubectl config --kubeconfig="$F" set clusters.homelab.certificate-authority-data "$CA" >/dev/null
  kubectl config --kubeconfig="$F" set-credentials claude --token="$TOKEN" >/dev/null
  kubectl config --kubeconfig="$F" set-context homelab-readonly --cluster=homelab --user=claude >/dev/null
  kubectl config --kubeconfig="$F" use-context homelab-readonly
fi
unset TOKEN CA
```

The token is on `kubectl`'s command line for the moment that command runs, so other processes on the Mac could see it in `ps`; on a single-user Mac that's acceptable. `certificate-authority-data` is passed as base64, the way the Secret stores it; `kubectl config set` decodes it and writes it into the file correctly.

**Verify** that the identity reads but can't do more:

```bash
# on workstation
# a function, not a variable: zsh doesn't split "$K" into words the way bash does
kc() { kubectl --kubeconfig="$HOME/.kube/homelab-claude.yaml" "$@"; }
kc auth whoami                         # system:serviceaccount:claude-readonly:claude
kc get nodes                           # both nodes
kc auth can-i list pods -A             # yes
kc auth can-i get secrets -A           # no
kc auth can-i create deployments -A    # no
kc auth can-i delete nodes             # no (plus a harmless "not namespace scoped" warning)
kc top nodes                           # CPU and memory per node
ls -l ~/.kube/homelab-claude.yaml      # -rw------- (only you)
```

## 3. Point Claude Code at it

Claude's `kubectl` gets its kubeconfig from `KUBECONFIG` in `.claude/settings.local.json` (git-ignored, [runbook 00](00-workstation-setup.md#4-claude-code-settings-for-this-repo)). Switch it from your admin file to the new one. (If you set up the settings from the template after 2026-12-18, it already points there and this changes nothing.)

```bash
# on workstation, from the repo root
sed -i.bak 's#/\.kube/homelab\.yaml"#/.kube/homelab-claude.yaml"#' .claude/settings.local.json && rm .claude/settings.local.json.bak
grep KUBECONFIG .claude/settings.local.json
```

**Verify:** the `grep` shows `.../.kube/homelab-claude.yaml`. Then start a new Claude Code session (the setting is read at start) and ask Claude to run `kubectl auth whoami`; it should answer `system:serviceaccount:claude-readonly:claude`.

Your own `klab` keeps using the admin file `~/.kube/homelab.yaml`.

## 4. Revoke or renew the token (when needed)

If the token may have leaked, or to rotate it: delete the Secret, which invalidates the token at once, then create a new one and redo step 2.

```bash
# on workstation, from the repo root
klab -n claude-readonly delete secret claude-token
klab apply -k infrastructure/claude-readonly
```

Once Argo CD manages the identity ([runbook 05](05-argocd-bootstrap.md)), skip the `apply`: Argo CD recreates the deleted Secret by itself within seconds (self-heal), with a new token.

**Verify:** the old file now gets `Unauthorized` (`kubectl --kubeconfig=$HOME/.kube/homelab-claude.yaml get nodes`) until step 2 rebuilds it.

## 5. Record it

- Tick "Read-only cluster identity for Claude" in Phase 3 of the [plan](../plan.md).
- Commit. Nothing on the workstation goes into the repo: both kubeconfigs and `.claude/settings.local.json` are git-ignored or outside it.
