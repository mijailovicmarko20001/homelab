# CLAUDE.md

Guidance for Claude (and any other AI assistant) working in this repository.

## What this repo is

The source of truth for a personal Kubernetes homelab. It holds documentation, runbooks, host bootstrap files and (from Phase 3 on) the GitOps manifests that the cluster syncs from. **The repo is public on GitHub**, kept as a reference of what the owner builds and learns. The owner is a DevOps engineer learning Kubernetes and AI-assisted workflows as they build, so clarity matters more than cleverness.

## The lab at a glance

- **Hardware:** 2x ThinkPad T14s Gen 1 (32 GB and 16 GB RAM), TP-Link TL-SG105 unmanaged gigabit switch, USB/ThinkPad Ethernet adapters, Cat5e. A mini PC will join later as node 3.
- **OS:** Debian stable (13 "trixie"), headless, SSH only.
- **Kubernetes:** k3s, installed by hand with config files from `bootstrap/k3s/`. Embedded etcd (`cluster-init`) from day one so we can grow to 3 servers.
  - `hl-node1` (32 GB) = k3s server
  - `hl-node2` (16 GB) = k3s agent; reads its join token from `/etc/rancher/k3s/token` on the node (`token-file:`)
  - Bundled `servicelb` and `traefik` are disabled; MetalLB and Traefik are installed by GitOps instead.
- **Network:** flat home LAN `192.168.1.0/24` (confirmed), gateway `192.168.1.1`, all nodes wired through the switch. Domain suffix `home.arpa`. The provider's router is locked, so nodes use static IPs set on the node (`.11`/`.12`, ADR-0009); everything the lab uses stays below `.100`, outside the router's DHCP range. IPv6 is off on the nodes (ADR-0011): the cluster is IPv4-only.
- **Workstation:** macOS (zsh, BSD command-line tools). The cluster kubeconfig is `~/.kube/homelab.yaml`, never `~/.kube/config`, because the owner also has other clusters. The owner uses a `klab` alias for it (`KUBECONFIG=$HOME/.kube/homelab.yaml kubectl`); Claude uses plain `kubectl` with its own read-only kubeconfig, `~/.kube/homelab-claude.yaml` (ADR-0012, runbook 04): the API server refuses it Secrets and any change.
- **Roadmap:** `docs/plan.md` is the only place that records the current phase. Read it before suggesting work.

## Where things live

| Path | Contents |
| --- | --- |
| `docs/plan.md` | Phased roadmap, the current phase, and the repo tooling track. Tick checkboxes as work is done. |
| `docs/architecture.md` | How the lab works end to end (network, nodes, cluster, where credentials live). Update it when a phase changes the picture. |
| `docs/hardware-inventory.md` | Specs, IPs, BIOS settings, roles, how to confirm the network. Private details (serials, MACs, router) live in the git-ignored `hardware-inventory.local.md`. |
| `docs/decisions/NNNN-title.md` | Decision records. Numbered, never renumbered. |
| `docs/runbooks/NN-title.md` | Step-by-step procedures, in the order they are run. `00` sets up the workstation. |
| `docs/journal/` | Dated notes on what actually happened, including what broke. |
| `bootstrap/` | Host config files, copied onto hosts until Ansible takes over, and `host/node-prep.sh`, which runs runbook 02's on-node steps (ADR-0010). The source of truth for those files; change the script and the runbook together. |
| `.claude/` | Claude Code hook, skills and agent for this repo (see below). |
| `.github/` | CI (ADR-0008, runbook 09): the `checks`, `agent-review` and `agent-findings` (ADR-0016, runbook 12) workflows, the agents' prompts, the findings' answer schema, Renovate's config and the `main` ruleset. |
| `scripts/` | Workstation helper scripts, such as `metallb-failover-test.sh` (runbook 06). Written for macOS's bash 3.2. |
| `ansible/` | Host automation (Phase 6). |
| `clusters/homelab/` | GitOps entry point (Phase 3). |
| `infrastructure/` | Platform components: MetalLB, Traefik, cert-manager, secrets, Longhorn, monitoring, Velero. |
| `apps/` | User-facing apps. |

## Rules

1. **Never commit secrets.** No k3s token, kubeconfig, private keys, passwords or `.env` files. The cluster's secrets live in Bitwarden Secrets Manager, in the project `homelab`, and reach the cluster through External Secrets Operator (ADR-0015, runbook 11): Git holds only `ExternalSecret` references and the store's IDs. Claude never creates, fetches or handles secret values, and never runs the Bitwarden CLIs (`bw`, `bws`). `.gitignore` blocks secret file names, and gitleaks blocks secret contents twice (ADR-0007): a Claude Code hook scans Claude's Write and Edit calls before they reach disk, and the git pre-commit hook scans every commit. Files written by shell commands (`echo ... > file`) skip the first check, so prefer Write/Edit for file content. If a hook blocks you, fix the content. Never bypass it (`--no-verify`, disabling the hook, weakening `.gitleaks.toml`) without the owner's explicit say-so.
2. **Runbooks must be copy-pasteable.**
   - Every command goes in a language-tagged code block whose first line names the host (`# on hl-node1`, `# on workstation`).
   - Add a "verify" step after anything that can fail.
   - Config files are never retyped in a runbook. They live in `bootstrap/`, get copied to `~/homelab-bootstrap/` on the node (runbook 02), and are installed from there.
   - Workstation commands must work on macOS: `sed -i.bak ... && rm *.bak`, not `sed -i`; `shasum -a 256`, not `sha256sum`. Quote `~` in `ssh host '...'` so it expands remotely.
3. **Record decisions.** When a choice is made between real alternatives, add `docs/decisions/NNNN-short-title.md` from `docs/decisions/0000-template.md` (the `/new-adr` skill does this). Superseded decisions are marked as such, not deleted.
4. **Keep the inventory true, and personal details out of Git.** Any change to hardware, IPs, hostnames or BIOS settings updates `docs/hardware-inventory.md` in the same commit, and every IP elsewhere in the repo must match it. Because the repo is public, serial numbers, MAC addresses, interface names, the router model and the provider go in `docs/hardware-inventory.local.md` (git-ignored, template in `docs/hardware-inventory.local.example.md`). Runbooks use `YOUR_USER`, never a real user name. Commits use the owner's GitHub noreply email, set in this repo's local git config.
5. **Pin versions.** Helm charts, images, pre-commit hooks and the k3s version are pinned explicitly. Write the version you installed into the runbook or manifest.
6. **Respect the phase order.** Work on the current phase in `docs/plan.md`. Don't add components from a later phase unless the owner asks. The repo tooling track (hooks, skills, agents, CI) is separate from the phases, and its items follow the order listed in the plan.
7. **Hardware limits are real.** These are laptops: 16 GB on the agent, single SSD each, consumer Wi-Fi disabled in favour of Ethernet. Prefer lightweight options and set resource requests/limits on everything.
8. **Explain, don't just do.** The owner is learning. When adding something non-obvious, a one-line comment saying *why* beats a paragraph saying *what*.

## Claude Code setup in this repo

- **Hook** (`.claude/settings.json`, committed): `.claude/hooks/scan-secrets.sh` runs gitleaks on every Write/Edit and blocks it if the text looks like a secret.
- **Local settings** (`.claude/settings.local.json`, git-ignored; template in `.claude/settings.local.example.json`):
  - read-only `kubectl` (`get`, `describe`, `logs`, `rollout status`, `kustomize`, ...) and `helm template`/`helm show` run without asking;
  - cluster changes (`apply`, `delete`, `scale`, `exec`, `auth reconcile`, `helm install`, `helm test`, ...) and rewriting the kubeconfig (`kubectl config set*`, `use-context`, ...) are denied, even with flags in front of the verb: changes go through Git and Argo CD (Phase 3). In read-only commands, don't put flags straight after `kubectl` or `helm` (write `kubectl auth can-i create deploy -n x`, not `kubectl -n x auth can-i create deploy`), or a pattern like `kubectl -* create *` denies them;
  - reading kubeconfigs, SSH keys and `.env` files is denied, and so is any `kubectl` command that mentions secrets or `--raw`, wherever it appears in the command (env prefix, flags first), and running Bitwarden's CLIs (`bw`, `bws`, also by full path or inside `$(...)`) or anything naming `BWS_ACCESS_TOKEN` or `BW_SESSION` (ADR-0015);
  - `klab` and any command naming the admin kubeconfig (`~/.kube/homelab.yaml`) are denied for Claude, so it can't step around those rules or its read-only identity: use plain `kubectl`;
  - `KUBECONFIG` points at Claude's read-only kubeconfig for the homelab (`~/.kube/homelab-claude.yaml`, runbook 04), never the admin one.
- **Skills:** `/new-adr` for decision records, `/new-runbook` for runbooks. Use them instead of hand-rolling either.
- **Agent:** `repo-consistency-reviewer` is a read-only check for drift between runbooks, bootstrap files, inventory and plan. Run it before committing changes to docs or bootstrap files, and when closing a phase.
- **CI** (ADR-0008, runbook 09): the `checks` workflow (pre-commit, plus gitleaks over the whole history) becomes a required check on `main` with runbook 09's ruleset (step 5). The `agent-review` workflow runs this repo's reviewer with `claude -p` on the owner's pull requests and only comments. The `agent-findings` workflow (ADR-0016, runbook 12) runs nightly, or when the owner starts it, and files at most three findings as `agent-finding` issues; only its separate `file` job, which never sees the Claude token, may write issues. Keep the workflows' Actions pinned by commit SHA, keep job names in step with `.github/rulesets/main.json`, and never give an agent job write tools, web access or a write token.

## Conventions

- Hostnames: `hl-node1`, `hl-node2`, `hl-node3` (role-agnostic, because roles change when we go HA).
- Markdown: one sentence per idea, headings in sentence case, code blocks tagged with a language.
- YAML: 2-space indent, one resource per file where practical, file named after the resource. `yamllint` (`.yamllint.yaml`) runs on commit.
- Commits: short imperative subject (`Add MetalLB address pool`), body explains why if not obvious. Once runbook 09's ruleset is on, `main` takes changes only through a pull request: commit on a branch, and the owner pushes it and opens the pull request.
- Kubernetes namespaces: one per component (`metallb-system`, `cert-manager`, `monitoring`, ...), one per app.
- Journal entries: `docs/journal/YYYY-MM-DD-topic.md`, template in `docs/journal/README.md`.

## Useful commands

```bash
# On the workstation, from the repo root
pre-commit run --all-files                     # every commit check, on every file
gitleaks dir . --config .gitleaks.toml         # scan the working tree for secrets

# On the workstation, once the kubeconfig is copied (docs/runbooks/03-k3s-install.md)
klab get nodes -o wide             # the owner's alias; Claude runs plain kubectl here instead
klab get pods -A

# On a node
sudo systemctl status k3s          # server
sudo systemctl status k3s-agent    # agent
sudo journalctl -u k3s -f          # server logs
sensors                            # temperatures
sudo tlp-stat -b                   # battery / charge thresholds
```
