# Homelab

A small Kubernetes homelab built from two ThinkPad T14s Gen 1 laptops (and later a mini PC), run with k3s on Debian and managed with GitOps.

The point of this repo is that the whole lab can be rebuilt from it: every host change, every install command and every decision is written down here.

## Where to start

| If you want to... | Read |
| --- | --- |
| Set up your computer to work on this repo (do this first) | [docs/runbooks/00-workstation-setup.md](docs/runbooks/00-workstation-setup.md) |
| Understand how the lab works, end to end | [docs/architecture.md](docs/architecture.md) |
| Study the networking in depth: LAN, k3s, Services, MetalLB | [docs/networking.md](docs/networking.md) |
| See the overall roadmap and what phase we're in | [docs/plan.md](docs/plan.md) |
| Know which machine is which (IPs, MACs, specs) | [docs/hardware-inventory.md](docs/hardware-inventory.md) |
| Understand why something is the way it is | [docs/decisions/](docs/decisions/) |
| Actually build or rebuild something | [docs/runbooks/](docs/runbooks/) |
| See what went wrong along the way, and how it was fixed | [docs/journal/](docs/journal/) |

## Current state

The current phase and what's done are tracked in one place only: [docs/plan.md](docs/plan.md). Nodes, IPs and versions are in the [inventory](docs/hardware-inventory.md).

## Repo layout

```text
.
├── CLAUDE.md                 # Instructions for Claude / AI assistants working in this repo
├── README.md                 # You are here
├── .gitignore                # Secret file names Git must never pick up
├── .gitleaks.toml            # Secret-scanning rules (used by both hooks below)
├── .pre-commit-config.yaml   # Git pre-commit hooks: gitleaks, yamllint, kubeconform, actionlint, hygiene
├── .yamllint.yaml            # YAML style rules
├── .claude/
│   ├── settings.json         # Claude Code hook: scan every edit for secrets
│   ├── settings.local.example.json  # Template for your own (git-ignored) permissions
│   ├── hooks/                # Hook scripts
│   ├── skills/               # /new-adr, /new-runbook
│   └── agents/               # repo-consistency-reviewer
├── .github/
│   ├── workflows/            # CI: required checks, the advisory agent review (ADR-0008), nightly agent findings (ADR-0016)
│   ├── rulesets/             # Rules for main (applied with gh api, runbook 09)
│   └── renovate.json         # Which pinned versions Renovate keeps up to date
├── docs/
│   ├── architecture.md       # How the lab works end to end: network, nodes, cluster, credentials
│   ├── networking.md         # Networking in depth: LAN, ARP, k3s, Services, kube-proxy, MetalLB
│   ├── plan.md               # Phased roadmap with checklists (the current phase lives here)
│   ├── hardware-inventory.md # Every device: specs, MACs, IPs, roles
│   ├── decisions/            # Decision log (one short ADR per decision)
│   ├── runbooks/             # Step-by-step, copy-pasteable procedures
│   └── journal/              # Dated notes on what actually happened
├── bootstrap/                # Files copied onto hosts by hand (the source of truth for host config)
│   ├── host/                 # node-prep.sh, static IP, sshd, lid, battery, IPv6 off
│   └── k3s/                  # k3s config.yaml for server and agent
├── scripts/                  # Workstation helpers (MetalLB failover test)
├── ansible/                  # Phase 6: host automation (empty for now)
├── clusters/homelab/         # Phase 3: GitOps entry point for the cluster
├── infrastructure/           # Phase 3-5: platform components (MetalLB, cert-manager, ...)
└── apps/                     # Phase 7: self-hosted apps (Vaultwarden, Jellyfin, ...)
```

## Golden rules

1. No secrets in Git in plain text. Ever. (k3s token, kubeconfig, passwords, API keys.) `.gitignore` blocks the file names, gitleaks blocks the contents ([ADR-0007](docs/decisions/0007-secret-scanning.md)).
2. If you did it by hand, write it in a runbook before you forget.
3. If you chose between options, add a decision record.
4. If you changed hardware or an IP, update the inventory.
5. Config files live in `bootstrap/`. Runbooks copy them onto hosts; they never retype them.
