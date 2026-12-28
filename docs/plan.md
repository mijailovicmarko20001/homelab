# Homelab plan

The roadmap, in phases. Each phase ends in a working, useful state, so it's fine to pause between phases. Tick boxes as you go and link the commit or runbook where it helps.

This file is the only place that records the current phase. Everything else links here.

**Current phase: 4**

Alongside the phases runs a [repo tooling track](#repo-tooling-track) (hooks, skills, agents, CI) that isn't tied to a phase.

| Phase | Goal | Done when |
| --- | --- | --- |
| 0 | Repo and prep | Repo pushed, USB stick written, BIOS set |
| 1 | OS install and node prep | Both laptops run headless Debian, reachable by SSH at fixed IPs |
| 2 | k3s by hand | `kubectl get nodes` shows 2 Ready nodes from your workstation |
| 3 | GitOps | The cluster syncs itself from this repo |
| 4 | Platform | LoadBalancer IPs, ingress with TLS, secrets fetched from Bitwarden (none in Git), replicated storage |
| 5 | Observability and backups | Dashboards, logs, alerts, and a tested restore |
| 6 | Automate and rebuild | Ansible rebuilds both nodes from scratch; restore from backup works |
| 7 | Apps | Vaultwarden, Immich or Nextcloud, Jellyfin, remote access via Tailscale |
| 8 | High availability | Mini PC joins; 3 servers behind a kube-vip virtual IP |
| Later | Sandbox | Talos on the mini PC (or a VM) to compare |

---

## Phase 0: Repo and prep

- [x] Set up the workstation: pre-commit, gitleaks, Claude Code settings ([runbook 00](runbooks/00-workstation-setup.md))
- [x] Create the GitHub repo and push this scaffold
- [x] Download the Debian 13 netinst ISO (amd64) and verify its checksum
- [x] Write it to the USB stick (Rufus, balenaEtcher or `dd`)
- [x] Note each laptop's RAM, CPU and SSD size in the [inventory](hardware-inventory.md), and its serial number in the local inventory file
- [x] Plug in each Ethernet adapter and write its MAC address into the local inventory file (it's usually on a label, or visible in the installer later)
- [x] Set BIOS options on both laptops (see [runbook 01](runbooks/01-os-install.md#1-bios-settings))
- [ ] Confirm the network: subnet and gateway (done: `192.168.1.0/24`), router DHCP range (inferred to start at .100; confirmation asked from the provider), adapter MACs (done, local file) (see [Confirm the network](hardware-inventory.md#confirm-the-network)). Only the provider's answer is missing; it doesn't block later phases.
- [x] Decide node IPs: static `.11`/`.12` set on the nodes, because the provider's router is locked ([ADR-0009](decisions/0009-static-node-ips.md))

## Phase 1: OS install and node prep

Runbooks: [01-os-install](runbooks/01-os-install.md), [02-node-prep](runbooks/02-node-prep.md)

- [x] Install Debian on `hl-node1` (32 GB), no desktop, SSH server only
- [x] Install Debian on `hl-node2` (16 GB)
- [x] Static IPs on both nodes ([runbook 02 step 3](runbooks/02-node-prep.md#3-fixed-ip-address))
- [x] SSH key login from your workstation; password login disabled
- [x] Lid close ignored, laptops run closed
- [x] Battery charge capped at ~80% with TLP
- [x] `lm-sensors` installed and temperatures look sane
- [x] Swap off, Wi-Fi off, Ethernet is the only network
- [x] IPv6 off on both nodes ([ADR-0011](decisions/0011-ipv6-off-on-nodes.md), runbook 02 step 11)
- [x] Unattended security updates on
- [x] Both nodes ping each other by IP and by hostname

## Phase 2: k3s by hand

Runbook: [03-k3s-install](runbooks/03-k3s-install.md)

- [x] Install k3s server on `hl-node1` with `bootstrap/k3s/server-config.yaml` (embedded etcd, servicelb and traefik disabled)
- [x] Join `hl-node2` as agent with `bootstrap/k3s/agent-config.yaml`
- [x] Copy kubeconfig to your workstation, `kubectl get nodes` works
- [x] Record the installed k3s version in the inventory
- [x] Smoke test: deploy nginx, `kubectl port-forward`, see the page
- [x] Try a reboot of each node and check the cluster comes back by itself

## Phase 3: GitOps

- [x] Choose Argo CD or Flux and record it in a decision ([ADR-0005](decisions/0005-gitops-tool.md): Argo CD)
- [x] Read-only cluster identity for Claude, so the API server refuses it Secrets and changes ([ADR-0012](decisions/0012-claude-readonly-cluster-identity.md), [runbook 04](runbooks/04-claude-readonly-access.md))
- [x] Bootstrap it pointing at `clusters/homelab/` ([runbook 05](runbooks/05-argocd-bootstrap.md))
- [x] Lay out `clusters/homelab/` -> `infrastructure/` -> `apps/` with dependency ordering
- [x] Recreate the smoke-test app from Git (runbook 03 already deleted the hand-made one) and watch GitOps deploy it
- [x] From now on: no `kubectl apply` by hand except for debugging (a standing rule; Argo CD self-heal undoes such changes)
- [x] Enforce that for Claude too: move the mutating `kubectl`/`helm` rules from `ask` to `deny` in `.claude/settings.local.json` (and the `.example` template)
- [x] Add `kubeconform` (manifest schema checks) to `.pre-commit-config.yaml`

## Phase 4: Platform

Install each through GitOps, one at a time, and verify before the next.

- [x] **MetalLB** (L2 mode) with a small IP pool outside the router's DHCP range ([runbook 06](runbooks/06-metallb.md))
- [x] **Traefik** as ingress controller, exposed via a MetalLB IP, routing with Gateway API ([ADR-0013](decisions/0013-gateway-api-for-routing.md), [runbook 07](runbooks/07-traefik.md))
- [x] **cert-manager** with the lab's internal CA (the Bitwarden SDK server needs a certificate, [ADR-0015](decisions/0015-cluster-secrets.md), [runbook 10](runbooks/10-cert-manager.md))
- [ ] **Let's Encrypt** (DNS-01) as a second issuer, if a domain is bought (see Open questions)
- [x] **Secrets**: External Secrets Operator pulling from Bitwarden Secrets Manager ([ADR-0015](decisions/0015-cluster-secrets.md), [runbook 11](runbooks/11-external-secrets.md)); first real secret fetched from Bitwarden (the DNS-01 token, or a test secret while there is no domain), nothing secret in Git; deny rules for `bw`/`bws` in the permission template. Done 2026-12-26 with the test secret `smoke-test`; the DNS-01 token waits for a domain
- [x] **Traefik ends TLS itself** with cert-manager certificates (the internal CA, or Let's Encrypt with a domain); Argo CD's TLSRoute becomes an HTTPRoute, re-encrypted to Argo CD ([ADR-0017](decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md), [runbook 13](runbooks/13-traefik-tls.md)). Done 2026-12-28 with the lab's CA; Let's Encrypt waits for a domain
- [ ] **Longhorn** for replicated volumes (needs `open-iscsi` and `nfs-common` on nodes), replica count 2
- [ ] Local DNS: wildcard `*.lab.home.arpa` (or your domain) pointing at the Traefik IP, in the router or Pi-hole/AdGuard

## Phase 5: Observability and backups

- [ ] **kube-prometheus-stack** (Prometheus, Alertmanager, Grafana) with trimmed retention to suit 16 GB
- [ ] **Loki** + Promtail/Alloy for logs
- [ ] Node temperature and battery metrics visible in Grafana
- [ ] One alert that actually reaches you (e.g. node down, disk > 80%, temperature high)
- [ ] **Velero** backing up to off-cluster storage (NAS, USB disk via MinIO, or cloud S3)
- [ ] Restore drill: delete a namespace, restore it from Velero

## Phase 6: Automate and rebuild

- [ ] Ansible inventory and playbooks reproducing runbooks 02 and 03; delete `bootstrap/host/node-prep.sh` and mark [ADR-0010](decisions/0010-node-prep-script.md) superseded
- [ ] Wipe `hl-node2`, rebuild it with Ansible, rejoin the cluster
- [ ] (Optional, braver) Rebuild the whole cluster and restore from Velero
- [ ] Runbooks updated to say "Ansible does this now" with the manual steps kept as reference

Doing this before Phase 7 means the rebuild drill happens before anything precious (passwords, photos) lives on the cluster.

## Phase 7: Apps

- [ ] **Tailscale** for remote access (subnet router or Kubernetes operator)
- [ ] **Vaultwarden** with backups verified first
- [ ] **Immich** or **Nextcloud** (decision record; Immich if photos are the main goal)
- [ ] **Jellyfin** (note: T14s iGPU transcoding is limited, prefer direct play)
- [ ] Each app: own namespace, resource limits, Longhorn volume, Velero schedule, ingress with TLS

## Phase 8: High availability

- [ ] Mini PC added to inventory, Debian installed, node prep via Ansible
- [ ] **kube-vip** for a virtual IP in front of the API server
- [ ] `hl-node2` and `hl-node3` promoted to servers (3 etcd members)
- [ ] Kubeconfig switched to the VIP
- [ ] Failure drill: power off any one node, cluster keeps working

## Later: Talos sandbox

- [ ] Talos on the mini PC or in a VM, to compare with Debian+k3s

## Side quests

Not part of the roadmap and don't change the current phase.

- [x] Temporary desktop workload with Vivado on `hl-node1`, next to k3s ([ADR-0014](decisions/0014-temporary-desktop-on-hl-node1.md), [runbook 08](runbooks/08-temporary-desktop.md)): set up
- [ ] ... and removed again (runbook 08 step 17), before any rebuild of `hl-node1` (Phase 6's optional full rebuild)

## Repo tooling track

Not tied to a phase; do these when they help. Order matters within the track.

- [x] `.gitignore`, gitleaks pre-commit hook, Claude Code secret-scanning hook ([ADR-0007](decisions/0007-secret-scanning.md))
- [x] Claude Code local permissions: read-only `kubectl` allowed, credentials denied, changes denied since Phase 3 (asked before) ([runbook 00](runbooks/00-workstation-setup.md#4-claude-code-settings-for-this-repo))
- [x] Skills: `/new-adr`, `/new-runbook` (`.claude/skills/`)
- [x] Agent: `repo-consistency-reviewer` (`.claude/agents/`)
- [x] Use the reviewer before commits for a few weeks; note in the [journal](journal/2026-12-25-ci-and-agent-review.md) what it catches and what it misses
- [x] Decide [ADR-0008](decisions/0008-agents-in-ci.md): how agents fit in CI/CD (deterministic gate, advisory `claude -p` review)
- [x] Then, per ADR-0008 ([runbook 09](runbooks/09-ci.md)):
  - [x] GitHub secret scanning and push protection
  - [x] `checks` workflow (pre-commit, full-history gitleaks) and the `main` ruleset requiring it
  - [x] Renovate for pinned versions
  - [x] Agent review on pull requests, with a token from the personal Pro plan
- [x] Decide [ADR-0016](decisions/0016-nightly-agent-findings.md): a nightly agent run that files findings as issues on a Project board
- [ ] Then, per ADR-0016 ([runbook 12](runbooks/12-nightly-agent-findings.md)):
  - [x] `agent-findings` workflow, prompt and answer schema (`.github/`)
  - [ ] Label, Project board and auto-add (runbook 12 steps 1-3)
  - [ ] First runs by hand, including the duplicate check (steps 5-6)
- [ ] Run it for two weeks; note in the journal which findings were useful, which were noise, and what a run used

---

## Open questions

- Domain: buy one for Let's Encrypt certificates that every device trusts, or keep `home.arpa` with only the internal CA (runbook 10), which each device must be told to trust
- Backup target for Velero: what off-cluster storage is available
