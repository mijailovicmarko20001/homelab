# bootstrap

Files copied onto hosts during Phases 1-2 and for side quests such as runbook 08's temporary desktop (see `docs/runbooks/`), plus `host/node-prep.sh`, which applies them for runbook 02. Ansible takes over in Phase 6.

**These files are the source of truth.** Runbooks copy them onto the nodes; they never retype their contents. To change a host setting, change the file here, commit, and copy it again.

| File | Goes to | Used in |
| --- | --- | --- |
| `host/logind-lid.conf` | `/etc/systemd/logind.conf.d/lid.conf` | runbook 02 |
| `host/tlp-battery.conf` | `/etc/tlp.d/90-homelab.conf` | runbook 02 |
| `host/sshd-hardening.conf` | `/etc/ssh/sshd_config.d/10-homelab.conf` | runbook 02 |
| `host/node-prep.sh` | Not installed: run from `~/homelab-bootstrap/` with `sudo bash`; does the on-node steps of runbook 02 ([ADR-0010](../docs/decisions/0010-node-prep-script.md)) | runbook 02 |
| `host/sysctl-ipv6-off.conf` | `/etc/sysctl.d/90-homelab-ipv6-off.conf` | runbook 02 |
| `host/user-slice-limits.conf` | `/etc/systemd/system/user.slice.d/90-homelab-desktop.conf` on hl-node1, while the temporary desktop exists ([ADR-0014](../docs/decisions/0014-temporary-desktop-on-hl-node1.md)) | runbook 08 |
| `host/polkit-desktop-no-power.rules` | `/etc/polkit-1/rules.d/50-homelab-desktop-no-power.rules` on hl-node1, while the temporary desktop exists | runbook 08 |
| `desktop/vivado-wrapper.sh` | The second user's `~/.local/bin/vivado` on hl-node1 | runbook 08 |
| `desktop/vivado.desktop` | The second user's `~/.local/share/applications/` and `~/Desktop/` on hl-node1 | runbook 08 |
| `desktop/profile-start-desktop.sh` | Appended to the second user's `~/.profile` on hl-node1 | runbook 08 |
| `host/network-static.tmpl` | `/etc/network/interfaces.d/10-homelab`, after filling in the interface and address | runbook 02 |
| `k3s/server-config.yaml` | `/etc/rancher/k3s/config.yaml` on hl-node1 | runbook 03 |
| `k3s/agent-config.yaml` | `/etc/rancher/k3s/config.yaml` on hl-node2 | runbook 03 |

How they get there: runbook 02 copies this whole folder to `~/homelab-bootstrap/` on each node with `scp`, and each step installs one file from it with `sudo install`.

No secret ever goes in these files. The k3s join token lives only on the node, in `/etc/rancher/k3s/token` (mode 600), which `agent-config.yaml` points at with `token-file:`.
