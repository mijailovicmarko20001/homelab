# 03: Install k3s by hand

Server on `hl-node1`, agent on `hl-node2`. Both nodes must have finished [02-node-prep](02-node-prep.md).

Why these settings: [ADR-0002](../decisions/0002-k3s-embedded-etcd.md) (embedded etcd), [ADR-0003](../decisions/0003-disable-bundled-lb-and-ingress.md) (no servicelb/traefik).

The k3s config files come from [bootstrap/k3s/](../../bootstrap/k3s/) and are installed unchanged. The join token never goes into a file in this repo.

## 1. Set the k3s version

The cluster runs `v1.37.3+k3s1` (installed 2026-12-15 and 2026-12-17, recorded in the [inventory](../hardware-inventory.md)). Every node must run the **same version**, so a node that joins or is rebuilt later uses this one too. Change it only when upgrading the whole cluster (see "Upgrading k3s" at the end); for a new cluster, check the current stable release at <https://github.com/k3s-io/k3s/releases> (or `curl -sI https://update.k3s.io/v1-release/channels/stable | grep -i location`).

kubectl on your workstation (step 6) must be within one minor version of k3s; `kubectl version --client` shows what you have (`brew upgrade kubernetes-cli` updates it).

```bash
# on each node, in every new SSH session
export K3S_VERSION="v1.37.3+k3s1"    # must match the inventory
```

The install commands below stop with an error if `K3S_VERSION` isn't set, instead of quietly installing whatever is newest.

## 2. Refresh the bootstrap files on both nodes

So the nodes have the configs exactly as committed.

```bash
# on workstation, from the repo root
for n in hl-node1 hl-node2; do
  ssh "$n" 'rm -rf ~/homelab-bootstrap' && scp -r bootstrap "$n":homelab-bootstrap
done
```

**Verify:** `ssh hl-node2 'cat ~/homelab-bootstrap/k3s/agent-config.yaml'` shows `token-file: /etc/rancher/k3s/token`.

## 3. Server on hl-node1

```bash
# on hl-node1
sudo install -D -m 644 ~/homelab-bootstrap/k3s/server-config.yaml /etc/rancher/k3s/config.yaml
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${K3S_VERSION:?export K3S_VERSION first, see step 1}" sh -s - server
```

**Verify:**

```bash
# on hl-node1
sudo systemctl status k3s --no-pager
sudo k3s kubectl get nodes -o wide
```

`hl-node1` should be `Ready` within a minute, with `INTERNAL-IP` = `192.168.1.11` and roles that include `control-plane` and `etcd` (some versions also show `master`).

Then check that no Traefik or svclb pods are running:

```bash
# on hl-node1
sudo k3s kubectl get pods -A
```

You should see `coredns`, `local-path-provisioner` and `metrics-server`, and nothing named `traefik` or `svclb`. A `helm-install-gateway-api-crd` pod in `Completed` is fine: newer k3s versions install the Gateway API resource definitions with a one-time job (seen with v1.37.3+k3s1).

## 4. Get the join token

```bash
# on hl-node1
sudo cat /var/lib/rancher/k3s/server/node-token
```

Copy it to the clipboard. **Do not paste it into the repo, a commit, or a chat**, and leave this command's output out when you paste terminal output to Claude. Once copied, run `clear` so the token doesn't stay on screen. (If it ever does end up in a file Claude writes or in a commit, the gitleaks hooks block it; see [ADR-0007](../decisions/0007-secret-scanning.md).)

## 5. Agent on hl-node2

The token goes in its own root-only file; the config from the repo points at it with `token-file:`, so the config needs no editing.

Check the prompt says `hl-node2` first: these commands on `hl-node1` would replace the server's config with the agent's.

```bash
# on hl-node2
sudo install -d -m 755 /etc/rancher/k3s
sudo install -m 600 /dev/null /etc/rancher/k3s/token     # create an empty, root-only file
sudo install -m 644 ~/homelab-bootstrap/k3s/agent-config.yaml /etc/rancher/k3s/config.yaml
```

Then write the token into the file without an editor: `read -s` takes the paste without showing it or saving it in the shell history.

```bash
# on hl-node2
sudo -v                         # enter your password now, so sudo doesn't interrupt the paste
read -rs TOKEN                  # paste the token (nothing shows), then press Enter
printf '%s\n' "$TOKEN" | sudo tee /etc/rancher/k3s/token >/dev/null; unset TOKEN
```

**Verify** the token file before installing:

```bash
# on hl-node2
sudo stat -c '%a %U %s bytes' /etc/rancher/k3s/token
```

Expect `600 root` and roughly 100-110 bytes. `0 bytes` means the paste didn't save.

Then clear the token from your Mac's clipboard:

```bash
# on workstation
pbcopy < /dev/null
```

Then install the agent:

```bash
# on hl-node2
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${K3S_VERSION:?export K3S_VERSION first, see step 1}" sh -s - agent
```

**Verify:**

```bash
# on hl-node2
sudo systemctl status k3s-agent --no-pager

# on hl-node1
sudo k3s kubectl get nodes -o wide
```

Both nodes `Ready`, `hl-node2` with `INTERNAL-IP` = `192.168.1.12`. If `hl-node2` doesn't appear, check `sudo journalctl -u k3s-agent -f` on it; the usual causes are a wrong token, a wrong server IP, or the clocks being out of sync.

Optional, so it shows a role in `kubectl get nodes`. Run `kubectl` on `hl-node1` only: an agent has no API server, so on `hl-node2` it fails with `connection to the server localhost:8080 was refused`.

```bash
# on hl-node1
sudo k3s kubectl label node hl-node2 node-role.kubernetes.io/worker=worker
```

## 6. kubectl on your workstation

The kubeconfig goes in its **own file**, `~/.kube/homelab.yaml`, so it never overwrites `~/.kube/config` and whatever other clusters (work, cloud) live there.

1. Install `kubectl`. Keep it within one minor version of the k3s version.
   ```bash
   # on workstation
   brew install kubernetes-cli
   ```
2. Copy the kubeconfig. It is root-only on the node, so first make a copy your user can read, fetch it, and delete the copy.
   ```bash
   # on workstation
   mkdir -p ~/.kube
   ssh -t hl-node1 'sudo install -m 600 -o "$USER" /etc/rancher/k3s/k3s.yaml ~/k3s.yaml'
   scp hl-node1:k3s.yaml ~/.kube/homelab.yaml
   ssh hl-node1 'rm ~/k3s.yaml'
   chmod 600 ~/.kube/homelab.yaml
   ```
3. Fix it up. k3s writes `127.0.0.1` as the server and names everything `default`; point it at `hl-node1` and rename it `homelab` so it can't be confused with another cluster.
   ```bash
   # on workstation (sed -i.bak works on both macOS and Linux)
   sed -i.bak -e 's/127\.0\.0\.1/192.168.1.11/' -e 's/: default$/: homelab/' ~/.kube/homelab.yaml
   rm ~/.kube/homelab.yaml.bak
   ```
4. Add a `klab` alias, which runs `kubectl` against this file and nothing else. `klab` always talks to the lab, and plain `kubectl` keeps using `~/.kube/config` and your other clusters. (An `export KUBECONFIG=...` only lasts for one window, and a `kubectl` typed out of habit in another window goes to the wrong cluster.)
   ```bash
   # on workstation
   grep -q 'alias klab=' ~/.zshrc 2>/dev/null || echo "alias klab='KUBECONFIG=\$HOME/.kube/homelab.yaml kubectl'" >> ~/.zshrc
   source ~/.zshrc     # loads it in this window; new windows get it from ~/.zshrc
   ```
   Claude Code doesn't use this file: its settings point `KUBECONFIG` at its own read-only kubeconfig, which [runbook 04](04-claude-readonly-access.md) creates (until then, Claude's `kubectl` reaches no cluster). See also ([runbook 00](00-workstation-setup.md#4-claude-code-settings-for-this-repo)).
5. **Verify:**
   ```bash
   # on workstation
   klab config current-context      # homelab
   klab get nodes -o wide           # both nodes Ready
   ```

The kubeconfig is a full admin credential. It lives outside the repo; `.gitignore` blocks the usual kubeconfig file names and gitleaks blocks its contents.

## 7. Smoke test

```bash
# on workstation
klab create deployment hello --image=nginx:1.28 --replicas=2
klab rollout status deployment/hello --timeout=120s   # wait until both pods run (the image download takes a moment)
klab get pods -o wide            # usually one pod on each node (the scheduler spreads them, but doesn't promise)
klab port-forward deploy/hello 8080:80
```

Open <http://localhost:8080>. You should see the nginx welcome page. `port-forward` keeps running until you press Ctrl-C; do that, then clean up:

```bash
# on workstation
klab delete deployment hello
```

## 8. Reboot test

Reboot each node one at a time and confirm it rejoins on its own:

```bash
# on workstation
ssh -t hl-node2 sudo reboot
klab get nodes -w        # hl-node2 goes NotReady (within about a minute), then Ready again; Ctrl-C to stop
```

Then the same for `hl-node1`. The API is unavailable while it reboots (expected with one server), so the watch disconnects: run `klab get nodes` again once the node is back.

## 9. Record it

- k3s version on both nodes in the [inventory](../hardware-inventory.md)
- Tick Phase 2 in the [plan](../plan.md)
- Commit

---

## Useful afterwards

Where things live on the server (`hl-node1`):

```text
/etc/rancher/k3s/config.yaml                 our config (from bootstrap/k3s/)
/etc/rancher/k3s/k3s.yaml                    admin kubeconfig
/var/lib/rancher/k3s/server/db/snapshots/    automatic etcd snapshots (every 12 h, keeps 5)
```

Take a manual etcd snapshot:

```bash
# on hl-node1
sudo k3s etcd-snapshot save --name manual-$(date +%F)
```

**Uninstall (destructive).** This wipes k3s and all cluster data from the node. Run it only when you mean to rebuild:

```bash
# on hl-node1 (server) — DESTROYS the cluster
sudo /usr/local/bin/k3s-uninstall.sh
```

```bash
# on hl-node2 (agent)
sudo /usr/local/bin/k3s-agent-uninstall.sh
```

Upgrading k3s: rerun the install command on each node with the new `INSTALL_K3S_VERSION`, servers first, one node at a time. Then update the version in the [inventory](../hardware-inventory.md) and `-kubernetes-version` in `.pre-commit-config.yaml` (kubeconform checks manifests against it). (Later, the system-upgrade-controller can do this through GitOps.)
