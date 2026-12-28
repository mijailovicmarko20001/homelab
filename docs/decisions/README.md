# Decision log

One short file per decision. Copy [0000-template.md](0000-template.md), take the next number, and add a row here (or use the `/new-adr` skill in Claude Code, which does all three). Never renumber; mark old decisions as superseded instead of deleting them.

| # | Decision | Status | Date |
| --- | --- | --- | --- |
| [0001](0001-debian-host-os.md) | Debian stable as host OS on all nodes | accepted | 2026-12-08 |
| [0002](0002-k3s-embedded-etcd.md) | k3s with embedded etcd from day one | accepted | 2026-12-08 |
| [0003](0003-disable-bundled-lb-and-ingress.md) | Disable k3s bundled servicelb and Traefik | accepted | 2026-12-08 |
| [0004](0004-manual-install-then-ansible.md) | Install by hand first, automate with Ansible later | accepted | 2026-12-08 |
| [0005](0005-gitops-tool.md) | GitOps tool: Argo CD or Flux | accepted | 2026-12-17 |
| [0006](0006-laptop-power-and-lid.md) | Laptops run lid-closed with battery capped at 80% | accepted | 2026-12-08 |
| [0007](0007-secret-scanning.md) | Scan for secrets at write time and at commit time | accepted | 2026-12-08 |
| [0008](0008-agents-in-ci.md) | AI agents in the CI/CD pipeline | accepted | 2026-12-25 |
| [0009](0009-static-node-ips.md) | Static node IPs because the provider's router is locked | accepted | 2026-12-12 |
| [0010](0010-node-prep-script.md) | Node prep script until Ansible | accepted | 2026-12-14 |
| [0011](0011-ipv6-off-on-nodes.md) | IPv6 off on the nodes | accepted | 2026-12-15 |
| [0012](0012-claude-readonly-cluster-identity.md) | Read-only cluster identity for Claude | accepted | 2026-12-18 |
| [0013](0013-gateway-api-for-routing.md) | Gateway API for HTTP routing through Traefik | accepted | 2026-12-21 |
| [0014](0014-temporary-desktop-on-hl-node1.md) | Temporary desktop workload on hl-node1, next to k3s | accepted | 2026-12-24 |
| [0015](0015-cluster-secrets.md) | Where the cluster's secrets live | accepted | 2026-12-26 |
| [0016](0016-nightly-agent-findings.md) | Nightly agent findings as GitHub issues on a Project board | accepted | 2026-12-26 |
| [0017](0017-tls-at-traefik-re-encrypt-to-argocd.md) | Traefik ends TLS, and re-encrypts to Argo CD | accepted | 2026-12-28 |
