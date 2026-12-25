# 06: MetalLB

Gives `LoadBalancer` services real addresses on the home network, from the pool `192.168.1.30`-`.49`. It's the first component installed purely through Git: you push, and Argo CD installs it. Run it after [05-argocd-bootstrap](05-argocd-bootstrap.md), from your workstation, plus one check on `hl-node1`.

Why: [ADR-0003](../decisions/0003-disable-bundled-lb-and-ingress.md) (MetalLB instead of k3s's servicelb). The addresses are in the [inventory](../hardware-inventory.md).

The files:

| File | What it does |
| --- | --- |
| [`clusters/homelab/apps/metallb.yaml`](../../clusters/homelab/apps/metallb.yaml) | Application: the MetalLB Helm chart, sync wave `-10` |
| [`infrastructure/metallb/values.yaml`](../../infrastructure/metallb/values.yaml) | Helm values: Layer 2 only, resource limits |
| [`clusters/homelab/apps/metallb-config.yaml`](../../clusters/homelab/apps/metallb-config.yaml) | Application: the pool, sync wave `-9` |
| [`infrastructure/metallb/config/`](../../infrastructure/metallb/config/) | The IP pool `lab` and its Layer 2 announcement |
| [`apps/hello/service-hello.yaml`](../../apps/hello/service-hello.yaml) | The smoke test: `hello` asks for `192.168.1.49` (until [runbook 07](07-traefik.md) made it a `ClusterIP` behind Traefik) |

How Layer 2 mode works: MetalLB gives a service an IP from the pool, and one node answers "that's me" when a device on the LAN asks who has that IP (ARP). If that node goes down, another node takes over. There's no load balancing between nodes; that node's kube-proxy spreads the traffic over the pods. (The other mode, BGP, needs a router that speaks BGP; the provider's router doesn't.)

Version: chart `metallb` **0.16.2** (MetalLB **v0.16.2**). Find newer ones with `helm search repo metallb/metallb --versions` after `helm repo add metallb https://metallb.github.io/metallb`, or on the [releases page](https://github.com/metallb/metallb/releases).

## 1. Check the pool is free

Nothing on the LAN may already use `.30`-`.49`, or two devices would answer for the same address. Ask from a node, which is wired into the same network:

```bash
# on hl-node1
for i in $(seq 30 49); do ping -c1 -W1 192.168.1.$i >/dev/null 2>&1 && echo "192.168.1.$i answers ping"; done
ip neigh show | grep -E '^192\.168\.1\.(3[0-9]|4[0-9]) ' | grep -v -E 'FAILED|INCOMPLETE'
echo "check done"
```

**Verify:** only `check done` is printed. The second command catches devices that ignore ping but still answered the ARP question. If any address shows up, pick another free range below `.100`, change `ipaddresspool-lab.yaml` and the inventory together, and run the check again.

## 2. Push

Everything is already committed; pushing is the install.

```bash
# on workstation, from the repo root
git status -sb                       # nothing to commit
git push
git log origin/main --oneline -1 -- clusters/homelab/apps/metallb.yaml
```

**Verify:** the last command prints a commit. If it prints nothing, the files aren't on GitHub yet.

## 3. Watch Argo CD install it

Within about 3 minutes, the root app finds the two new Application files and creates them in wave order: `metallb` first, `metallb-config` once `metallb` is Healthy. At the same time, `hello` picks up its changed Service.

```bash
# on workstation
klab -n argocd get applications -w    # Ctrl+C once all five are Synced and Healthy
```

Expect `metallb`, `metallb-config`, `claude-readonly`, `hello` and `root`, all `Synced` and `Healthy`. On the way there, `hello` shows `Progressing` until MetalLB has given its Service an IP; that's expected. If an app stays `OutOfSync` or `Degraded` for more than 5 minutes, `klab -n argocd describe application NAME` shows why (see also step 6).

**Verify** MetalLB itself:

```bash
# on workstation
klab -n metallb-system get pods -o wide
klab -n metallb-system get ipaddresspools,l2advertisements
klab get namespace metallb-system --show-labels
```

- Pods: one `metallb-controller-...` and two `metallb-speaker-...` (one per node), all `Running` and `1/1`.
- The pool `lab` with addresses `["192.168.1.30-192.168.1.49"]` and `AUTO ASSIGN` `false`, and the L2Advertisement `lab`.
- The namespace has `pod-security.kubernetes.io/enforce=privileged` (the speaker needs host networking).

The same push extended Claude's read-only identity to MetalLB's objects (in `infrastructure/claude-readonly/`), except BGP peers, which can hold a password. Check it with the `kc` function from [runbook 04](04-claude-readonly-access.md), step 2:

```bash
# on workstation
kc() { kubectl --kubeconfig="$HOME/.kube/homelab-claude.yaml" "$@"; }
kc auth can-i list ipaddresspools.metallb.io -n metallb-system     # yes
kc auth can-i list servicel2statuses.metallb.io -n metallb-system  # yes
kc auth can-i get bgppeers.metallb.io -n metallb-system            # no
```

## 4. Reach hello on its LAN address

This step describes the state before [runbook 07](07-traefik.md). Since then, `hello` is a `ClusterIP` behind Traefik, and `.49` is free; Traefik's `192.168.1.30` is the LoadBalancer Service to check instead (runbook 07 step 2).

```bash
# on workstation
klab -n hello get svc hello
curl -s http://192.168.1.49 | grep '<title>'
```

**Verify:** `TYPE` is `LoadBalancer` and `EXTERNAL-IP` is `192.168.1.49`; `curl` prints `<title>Welcome to nginx!</title>`. Open <http://192.168.1.49> on your phone too (on the home Wi-Fi): it reaches the cluster without any port-forward.

If `EXTERNAL-IP` stays `<pending>`: `klab -n hello describe svc hello` shows MetalLB's reason in the events (for example, the IP isn't in a pool).

## 5. See which node answers, and test failover

```bash
# on workstation
klab -n metallb-system get servicel2statuses
```

It lists one entry per announced service, with `ALLOCATED NODE` (the node that answers ARP for `.49`), `SERVICE NAME` `hello` and `SERVICE NAMESPACE` `hello`. (The same appears as a `nodeAssigned` event on the Service, `announcing from node "hl-nodeX"`, but events are kept for only an hour.)

Optional failover test, with [`scripts/metallb-failover-test.sh`](../../scripts/metallb-failover-test.sh). It finds the announcing node, asks before rebooting it over SSH (sudo asks for your password on the node), requests `http://192.168.1.49` twice a second meanwhile, and prints a summary. It only reads the cluster, through the read-only kubeconfig from [runbook 04](04-claude-readonly-access.md). (Since [runbook 07](07-traefik.md), `.49` is free and the script tests Traefik's `192.168.1.30` with hello's name by default; to test this step as written, run it before runbook 07, or pass `--ip`, `--host ""`, `--namespace` and `--service` for another LoadBalancer Service.)

```bash
# on workstation, from the repo root
scripts/metallb-failover-test.sh --dry-run    # first: everything except the reboot, 30 s of probes
scripts/metallb-failover-test.sh              # the real test; answer y to reboot the announcer
```

**Verify:** the dry run ends with `failed: 0`. The real run shows a live line (`+12s last=000 failed probes=9 announcer=...`), then a summary with the announcer before and at the end, every move of the address (from MetalLB's events, with seconds since the reboot), the first and last failed request, and when the node was `Ready` again. Expect failures for up to about a minute, mixed with successes; much longer means something is wrong (see step 6). The raw probe log path is printed for a closer look.

Two things overlap here. The address moves to the other node within seconds: the speakers notice directly (memberlist), and the new node announces itself with ARP. But until Kubernetes marks the rebooted node `NotReady` (about 40-50 seconds), it still sends some requests to the `hello` pods on that node, and those fail. If the rebooted node is `hl-node1`, the API server is down too, so that list of pods can't be updated: requests to its pods fail until it's back, and the mix lasts longer.

## 6. If something is stuck

- **`metallb-config` fails with `failed calling webhook "...metallb.io"`**: MetalLB's controller wasn't ready yet. The app retries for a few minutes by itself; if it's still failing, check the controller pod, then click **Sync** on `metallb-config` in the Argo CD UI.
- **`metallb` stays `OutOfSync` with nothing visibly wrong**: open it in the UI and look at the **Diff** of the out-of-sync resource. MetalLB's controller writes a certificate (`caBundle`) into its own webhook settings and into the `bgppeers.metallb.io` CRD after the sync. Chart 0.16.2 doesn't set that field, so it shouldn't count as a difference; if it does, the fix is an `ignoreDifferences` entry for that field in `clusters/homelab/apps/metallb.yaml`. Tell Claude what the Diff shows.
- **`curl` times out but the Service has its IP**: run step 1's `ip neigh` line on the other node, and check nothing else answers for `.49`.

## 7. Record it

- Tick **MetalLB** in Phase 4 of the [plan](../plan.md).
- Update [`docs/architecture.md`](../architecture.md): services now get LAN addresses from MetalLB, and `hello` is at `192.168.1.49` instead of a port-forward.
- Write a journal entry for the day, including which node announced `.49` and how long the failover took.
- Commit, and push.
