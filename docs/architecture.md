# Architecture

How the lab works today, end to end: the network, the nodes, the cluster, and what happens when you run a command. It describes the current state (Argo CD deploys from Git, MetalLB gives Services LAN addresses, Traefik routes web apps by name); [plan.md](plan.md) has what comes next, and the [decisions](decisions/) explain why each part is the way it is.

Update this page when a phase changes the picture (for example when Argo CD, MetalLB or a third node arrives). For the network in depth (ARP, Flannel, Services, kube-proxy, MetalLB, Traefik), read [networking.md](networking.md).

## The big picture

```mermaid
flowchart LR
  internet((Internet))
  router["Provider router<br/>192.168.1.1<br/>DHCP .100+, NAT, DNS<br/>(locked)"]
  switch["Switch<br/>5x 1 GbE, unmanaged"]
  mac["Workstation (Mac)<br/>repo, klab, SSH key<br/>DHCP address"]
  n1["hl-node1<br/>192.168.1.11<br/>k3s server"]
  n2["hl-node2<br/>192.168.1.12<br/>k3s agent"]
  github[(GitHub<br/>this repo)]

  internet --- router
  router --- switch
  router -. Wi-Fi .- mac
  switch --- n1
  switch --- n2
  mac -. "git push" .-> github
  mac -. "SSH :22" .-> n1
  mac -. "SSH :22" .-> n2
  mac -. "kubectl (klab) :6443" .-> n1
  n2 -. "joins the cluster :6443" .-> n1
  n2 -. "Argo CD reads the repo :443" .-> github
```

Solid lines are cables and the dotted line is the Mac's Wi-Fi. The dotted arrows are connections, not wires: they all travel over the same home network, through the router and the switch. (Argo CD's pods happen to run on hl-node2 today; Kubernetes can move them to either node.)

- **One flat home network**, `192.168.1.0/24`. The router belongs to the provider and its admin page is locked, so nothing can be configured there.
- **The nodes set their own fixed IPs** (`.11`, `.12`), below the router's DHCP range ([ADR-0009](decisions/0009-static-node-ips.md)).
- **IPv4 only.** The router hands out public IPv6 addresses, so IPv6 is switched off on the nodes ([ADR-0011](decisions/0011-ipv6-off-on-nodes.md)). From the internet, the nodes are hidden behind the router's NAT like any other home device.
- **Nothing in the lab is reachable from outside the home network**, and nothing listens for the internet. That changes only if remote access is added (Phase 7, Tailscale).

Other addresses, all below `.100`: `.30`-`.49` is MetalLB's pool, where services get their LAN addresses (`.30` is Traefik; `.31`-`.49` are free). Reserved for later: `.10` for the API's virtual IP (Phase 8) and `.13`-`.19` for more nodes. The [inventory](hardware-inventory.md) is the source of truth for every address.

## The nodes (host layer)

Both nodes are ThinkPad T14s laptops running headless Debian 13 (hl-node1 temporarily also has a desktop for a second user, used at the laptop itself, [runbook 08](runbooks/08-temporary-desktop.md)), set up by [runbook 02](runbooks/02-node-prep.md) and [`node-prep.sh`](../bootstrap/host/node-prep.sh) ([ADR-0010](decisions/0010-node-prep-script.md)). Each setting comes from a file in [`bootstrap/host/`](../bootstrap/host/):

| Setting | Why |
| --- | --- |
| Static IPv4 on the Ethernet port, DNS from the router | k3s and the kubeconfig hard-code the server address |
| SSH with keys only, no root login | password SSH is the easiest way in |
| Lid close ignored, battery charges 75-80% | laptops run closed and plugged in 24/7 ([ADR-0006](decisions/0006-laptop-power-and-lid.md)) |
| Swap off | the kubelet expects no swap |
| Wi-Fi and IPv6 off | Ethernet and IPv4 are the only network paths |
| Unattended security updates, UTC, time sync | patched without effort; same clock on every node (etcd and TLS care) |
| Both nodes in `/etc/hosts` | they find each other by name until there's local DNS (Phase 4) |

The battery doubles as a UPS for short power cuts, and the BIOS powers a node on when AC returns.

## The cluster

```mermaid
flowchart LR
  subgraph n2["hl-node2: k3s agent (one process: k3s agent)"]
    direction TB
    k2["kubelet + containerd"]
    f2["flannel"]
    p2["your pods"]
    p2 <--- k2
  end
  subgraph n1["hl-node1: k3s server (one process: k3s server)"]
    direction TB
    api["API server :6443"]
    etcd[("etcd<br/>cluster state")]
    sched["scheduler +<br/>controller manager"]
    k1["kubelet + containerd"]
    f1["flannel"]
    p1["pods: coredns,<br/>local-path-provisioner,<br/>metrics-server"]
    api <--> etcd
    sched <--> api
    k1 <--> api
    k1 --> p1
  end
  k2 -- "token + TLS :6443" --> api
  f2 <-- "VXLAN (UDP 8472):<br/>pod-to-pod traffic" --> f1
```

k3s packs the usual Kubernetes components into one binary per node.

- **hl-node1 (server)** runs the control plane: the API server (the only thing anyone talks to), the scheduler and controllers, and **etcd**, the database holding the cluster's whole state. It also runs pods like any other node.
- **hl-node2 (agent)** only runs pods. It joined the cluster with a token and talks to the API server for everything.
- **etcd is embedded** (`cluster-init`), so a later move to three servers is a join, not a migration ([ADR-0002](decisions/0002-k3s-embedded-etcd.md)). With one server, etcd has no redundancy: snapshots every 12 h are the safety net.
- **Not installed on purpose:** k3s's own load balancer (servicelb) and ingress (Traefik). MetalLB ([runbook 06](runbooks/06-metallb.md)) and our own pinned Traefik ([runbook 07](runbooks/07-traefik.md)) are installed through GitOps instead ([ADR-0003](decisions/0003-disable-bundled-lb-and-ingress.md)).
- **Version:** k3s `v1.37.3+k3s1` on both nodes, configured from [`bootstrap/k3s/`](../bootstrap/k3s/).

Networking inside the cluster uses k3s defaults:

| Range | What gets addresses from it |
| --- | --- |
| `10.42.0.0/16` | pods; each node gets its own `/24` slice |
| `10.43.0.0/16` | services (stable virtual IPs in front of pods); cluster DNS is `10.43.0.10` |

These addresses exist only inside the cluster. Flannel connects them across the two nodes by wrapping pod traffic in VXLAN packets between `.11` and `.12`.

## GitOps: how changes reach the cluster

Since Phase 3, Git is the way in: Argo CD runs inside the cluster, watches this repo on GitHub, and makes the cluster match it ([ADR-0005](decisions/0005-gitops-tool.md), [runbook 05](runbooks/05-argocd-bootstrap.md)).

```mermaid
flowchart LR
  mac["Workstation (Mac)"]
  github[(GitHub<br/>main branch)]
  subgraph argocd["Argo CD (namespace argocd)"]
    direction TB
    repo["repo server<br/>reads and renders manifests"]
    ctrl["application controller<br/>compares and syncs"]
    ui["server: UI and API"]
  end
  api["Kubernetes API server"]
  traefik["Traefik on 192.168.1.30<br/>(ends TLS, re-encrypts to Argo CD)"]
  mac -- "git push" --> github
  repo -- "polls every 2-3 min" --> github
  repo --> ctrl
  ctrl -- "applies changes,<br/>undoes edits by hand" --> api
  mac -. "https://argocd.lab.home.arpa" .-> traefik
  traefik -.-> ui
```

- **Argo CD itself** is installed once by hand with Helm, from [`infrastructure/argocd/values.yaml`](../infrastructure/argocd/values.yaml) (chart 10.20.12, Argo CD v3.6.6). It doesn't manage itself yet. It uses about 300 MB of RAM in total.
- **The root Application** ([`clusters/homelab/root.yaml`](../clusters/homelab/root.yaml)) is the only thing applied by hand. It points at [`clusters/homelab/apps/`](../clusters/homelab/apps/), where each file is an Application for one folder of the repo ("app of apps").
- **The children today:** `metallb` (the MetalLB chart, sync wave -10), `metallb-config` (its IP pool, wave -9), `traefik` (wave -8), `cert-manager` (wave -6), `cert-manager-config` (the lab's CA and its issuers, wave -5), `external-secrets` (External Secrets and Bitwarden's SDK server, wave -4), `traefik-tls` (Traefik's wildcard certificate and HTTPS listener, wave -4), `external-secrets-config` (the Bitwarden store and a test secret, wave -3), `argocd-routes` (Argo CD's route through Traefik and its server certificate, wave -3), `claude-readonly` (wave -1) and `hello` (wave 0). A wave starts only when the one before it is Healthy. The table is in [`clusters/homelab/README.md`](../clusters/homelab/README.md).
- **Certificates:** cert-manager ([runbook 10](runbooks/10-cert-manager.md)) issues and renews them from the lab's own CA, `homelab-ca`, through the ClusterIssuer of the same name. Three services use them: Traefik, with a wildcard certificate for `*.lab.home.arpa`; Argo CD's server, so Traefik can re-encrypt to it ([ADR-0017](decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md), [runbook 13](runbooks/13-traefik-tls.md)); and Bitwarden's SDK server, inside the cluster.
- **Secrets:** External Secrets Operator ([runbook 11](runbooks/11-external-secrets.md), [ADR-0015](decisions/0015-cluster-secrets.md)) copies secrets from the Bitwarden project `homelab` into Kubernetes Secrets, and refreshes them every hour. It talks to Bitwarden through the SDK server, over HTTPS with a certificate from `homelab-ca`. Git holds only the `ExternalSecret` objects that name them, and the ClusterSecretStore `bitwarden`, which only the namespace `external-secrets` may use for now. The only secret so far is a harmless test value, `smoke-test`.
- **Auto-sync with prune and self-heal:** what's removed from Git is removed from the cluster, and a change made by hand is undone within seconds. `claude-readonly` is the exception: it is never pruned, so a mistake in Git can't cut off Claude's access silently.
- **To deploy something new:** add its folder under `infrastructure/` or `apps/`, add an Application file to `clusters/homelab/apps/`, commit, push.

## What happens when you run a command

**`klab get nodes`** (reading):

1. `klab` is `kubectl` with `KUBECONFIG=~/.kube/homelab.yaml`. That file holds the API address (`https://192.168.1.11:6443`) and an admin client certificate.
2. The API server checks the certificate, reads the nodes from etcd, and answers.

**`git push` of `replicas: 3` in `apps/hello/deployment-hello.yaml`** (changing):

1. Within 2-3 minutes, Argo CD's repo server fetches the new commit and renders `apps/hello/`.
2. The application controller compares it with the cluster, finds the Deployment out of sync, and sends the change to the API server, as `kubectl apply` would.
3. The API server stores the Deployment in etcd. Controllers update its ReplicaSet, which creates the missing Pod objects.
4. The scheduler picks a node for each new pod.
5. The kubelet on each chosen node sees its pod, has containerd pull the image from the internet (if it's not there yet), and starts it. The pod gets an IP from that node's `10.42.x.0/24`.

`klab scale`, `klab apply` and friends still work, but on anything Argo CD manages they are undone at once. They're for debugging only.

**`curl http://hello.lab.home.arpa`** (reaching an app, [runbook 07](runbooks/07-traefik.md)):

1. There's no local DNS yet, so the Mac's `/etc/hosts` says the name is `192.168.1.30`.
2. `.30` is Traefik's Service, a `LoadBalancer` that MetalLB gave that address. One node with a ready Traefik pod (the announcer) answers your Mac's ARP question "who has .30?", and kube-proxy hands the request to Traefik on that same node (`externalTrafficPolicy: Local`, so Traefik sees your Mac's real address).
3. Traefik reads the name the request asks for and finds the `HTTPRoute` for `hello.lab.home.arpa` ([ADR-0013](decisions/0013-gateway-api-for-routing.md)). It forwards the request to one of the hello pods, on either node. hello itself is a plain `ClusterIP` Service.

Every web app shares `.30` this way, told apart by name. HTTPS works the same way: Traefik ends TLS with its wildcard certificate from the lab's CA, which the Mac trusts, and plain HTTP gets a redirect to HTTPS (hello keeps plain HTTP too). For `https://argocd.lab.home.arpa`, Traefik then opens a second TLS connection to Argo CD and checks Argo CD's own certificate against the same CA ([ADR-0017](decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md)). [networking.md](networking.md) walks through every hop.

**A reboot:** k3s starts from systemd on boot. The agent reconnects to the server by itself, and pods on the rebooted node are restarted. While hl-node1 is down, the API is unavailable (pods already running on hl-node2 keep running, but nothing can be changed).

## Where state and credentials live

| What | Where | Notes |
| --- | --- | --- |
| Cluster state | etcd on hl-node1, `/var/lib/rancher/k3s/server/db/` | snapshots in `db/snapshots/` (every 12 h, keeps 5); still on the same disk until Phase 5 backups |
| Join token | hl-node1 `/var/lib/rancher/k3s/server/node-token`; hl-node2 `/etc/rancher/k3s/token` (600, root) | never in this repo ([ADR-0007](decisions/0007-secret-scanning.md)) |
| Admin kubeconfig | hl-node1 `/etc/rancher/k3s/k3s.yaml`; Mac `~/.kube/homelab.yaml` | full admin rights; never in this repo |
| Claude's kubeconfig | Mac `~/.kube/homelab-claude.yaml` | read-only, no Secrets ([ADR-0012](decisions/0012-claude-readonly-cluster-identity.md)); token revocable by deleting its Secret |
| Claude token for CI | GitHub repository secret `CLAUDE_CODE_OAUTH_TOKEN`, from the owner's personal Pro plan | only one step of `agent-review` and one of `agent-findings` see it; anyone with write access to the repo could read it. If it leaks: revoke it in the Claude account, then `claude setup-token` and `gh secret set` ([runbook 09](runbooks/09-ci.md) step 2, [ADR-0016](decisions/0016-nightly-agent-findings.md)) |
| Argo CD admin password | the owner's password manager | set in the UI; the generated `argocd-initial-admin-secret` should be deleted (runbook 05; not yet confirmed) |
| SSH key | Mac `~/.ssh/id_ed25519_homelab` (passphrase in the Keychain) | the nodes accept only this key (plus, on hl-node1, the temporary desktop user's own key if they use remote access; their password works only at the laptop's keyboard, [runbook 08](runbooks/08-temporary-desktop.md)) |
| Internal CA key | the Secret `homelab-ca` in `cert-manager` | generated in the cluster, never leaves it, kept when the CA renews (2036); a rebuilt cluster gets a new CA, and whatever trusted the old one must trust the new one ([runbook 10](runbooks/10-cert-manager.md)) |
| Internal CA certificate (public) | Git, in the ConfigMap `homelab-ca` (`infrastructure/argocd/routes/`); the Mac's System keychain | public by design; copied by hand, so a rebuilt cluster's new CA must be copied into both again ([runbook 13](runbooks/13-traefik-tls.md) steps 1-3) |
| App secrets | the Bitwarden Secrets Manager project `homelab`, copied into Kubernetes Secrets by External Secrets | Git holds only `ExternalSecret` references ([ADR-0015](decisions/0015-cluster-secrets.md), [runbook 11](runbooks/11-external-secrets.md)) |
| Bitwarden machine account token | the owner's password manager, and the one hand-made Secret `bitwarden-access-token` in `external-secrets` | read-only on the project `homelab`; never in this repo; replaced with runbook 11 step 8 |
| Volumes | `local-path-provisioner`: a folder on the node's own disk | no replication until Longhorn (Phase 4) |
| Desired state of the cluster | this repo, `main` on GitHub | what Argo CD syncs; a change not pushed doesn't exist for it |
| Everything else | this repo | host files, configs, runbooks, decisions |

## The workstation and the repo

The Mac is where everything is driven from: SSH to the nodes, `klab` for the cluster, and Git for this repo.

- **Commit checks** ([ADR-0007](decisions/0007-secret-scanning.md)): `pre-commit` runs gitleaks (secrets), yamllint, kubeconform (manifests valid for Kubernetes 1.37 and Argo CD), actionlint (GitHub Actions workflows) and file hygiene on every commit. A Claude Code hook also scans every file Claude writes before it reaches disk.
- **Claude Code** reads the cluster with plain `kubectl` and its own read-only identity ([ADR-0012](decisions/0012-claude-readonly-cluster-identity.md)): the API server refuses it Secrets and any change. Its project-local permission rules are a second layer: read-only commands run, while changes and anything touching secrets or credentials are denied. Claude changes the cluster the same way you do: through a commit that Argo CD syncs.
- **CI on GitHub** ([ADR-0008](decisions/0008-agents-in-ci.md)): from [runbook 09](runbooks/09-ci.md) on, every pull request runs the same pre-commit hooks plus a gitleaks scan of the whole history, and a ruleset makes both required for `main`. Claude Code reviews the owner's pull requests headless (`claude -p`, read-only tools) and leaves a comment that never blocks. Renovate proposes version bumps as pull requests. Every night, a second headless run looks at one area of the whole repo and files at most three findings as issues, which a GitHub Project collects in an Inbox ([ADR-0016](decisions/0016-nightly-agent-findings.md), [runbook 12](runbooks/12-nightly-agent-findings.md)).
- **The repo is public**, so private details (serials, MAC addresses, the router and provider) stay in the git-ignored `hardware-inventory.local.md`.

## Weak spots (known, accepted for now)

- **hl-node1 is a single point of failure.** If it's down, the cluster can't be changed and etcd has no copy elsewhere. Phase 8 (a third node, three servers, a virtual IP) fixes this.
- **Pod data lives on one node's disk.** A pod with a volume can't move to the other node, and the data dies with the disk. Longhorn (Phase 4) and Velero backups (Phase 5) fix this.
- **App names and trusted HTTPS work only on the Mac.** Traefik routes by name on `.30`, but only the Mac knows the names (through `/etc/hosts`). Local DNS (Phase 4) fixes that. Traefik's certificate comes from the lab's CA, which only the Mac trusts so far, so other devices see a certificate warning until they trust the CA too ([runbook 13](runbooks/13-traefik-tls.md) step 1); with a domain and Let's Encrypt, every device would.
- **MetalLB Layer 2 failover isn't seamless.** One node answers for each address. When it goes down the address moves within a second, but requests to pods on the dead node fail until Kubernetes notices. Rebooting hl-node1 (then both the announcer and the API server) gave about a minute of mixed failures (measured 2026-12-20, runbook 06).
- **The secrets path depends on an alpha provider and on Bitwarden's cloud.** External Secrets' Bitwarden provider is marked alpha, so an upgrade may change it; Sealed Secrets is the fallback ([ADR-0015](decisions/0015-cluster-secrets.md)). If Bitwarden is unreachable, Secrets already in the cluster keep working, but new ones and changes wait. The store holds back later sync waves while it is unhealthy, for example on a rebuilt cluster before its token exists.
- **Argo CD is installed by hand** (Helm) and doesn't manage itself, so its own upgrades are runbook steps, not commits.
- **The Argo CD login page is reachable from every device at home** (through Traefik, since runbook 07), so its admin password is the only thing in front of it. The password was changed from the generated one and lives in the password manager.
- **hl-node1 is temporarily shared with a desktop workload** (Vivado in a container, [ADR-0014](decisions/0014-temporary-desktop-on-hl-node1.md)). User sessions are capped at 16 GB and k3s has CPU priority, but disk writes aren't limited, so heavy builds can slow etcd. The desktop can't power off the node, but someone at the laptop can still press its power button. [Runbook 08](runbooks/08-temporary-desktop.md) checks for that and removes it all afterwards.
- **The admin kubeconfig can still change anything by hand.** Self-heal undoes it for what Argo CD manages; the rule is to use it for debugging only.
- **GitHub is a dependency.** If it's unreachable, nothing new syncs; what's running keeps running.
- **The GitHub account is effectively cluster admin.** Whatever lands on `main` is deployed. The account has two-factor authentication on, and a ruleset lets changes into `main` only through a pull request that passes the checks ([runbook 09](runbooks/09-ci.md)). Whoever holds the account can still change or disable the ruleset, so the account itself remains the key.
