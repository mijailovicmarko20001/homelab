# 0014: Temporary desktop workload on hl-node1, next to k3s

- **Status:** accepted
- **Date:** 2026-12-24

## Context

A second user needs Vivado 2020.1 (FPGA design software) for a Digilent Nexys A7-100T board for a while.
hl-node1 has the hardware for it: 30 GiB usable memory, of which the cluster uses about 2, and a 512 GB disk.
But it is the cluster's only server: the API, etcd and the scheduler run there ([ADR-0002](0002-k3s-embedded-etcd.md)).
The owner wants no OS reinstall, no redo of runbooks 01-07, and the lab kept running.
Vivado 2020.1 supports Ubuntu 16.04/18.04 and RHEL/CentOS 7/8, not Debian 13: it needs old libraries (such as `libtinfo5`) that trixie no longer ships.

## Options

1. **Reinstall or dual-boot hl-node1** with a supported OS: Vivado runs natively, but while it does, the only control plane is gone. Rejected.
2. **Stop k3s while Vivado runs** and install Vivado on the host: the whole machine for Vivado, but the lab is down during every session, and old libraries get mixed into Debian. Rejected: the owner wants the lab running.
3. **A virtual machine**: strong isolation, but a fixed slice of memory even when idle, more to install, and USB passthrough for the board's programming cable is fiddly. Rejected.
4. **The second user's own computer**: no risk to the lab at all, but not the hardware chosen this time. Rejected for now; always a fallback.
5. **A container on the host, with resource limits**: Vivado runs in an Ubuntu 18.04 container (distrobox on rootless podman), with a minimal XFCE desktop on the host. A systemd limit on user sessions caps their memory and gives k3s priority on the CPU. Additive, and removable again, with checks for leftovers.

For option 5, the desktop could be reached in two ways:

- **Remotely with X2Go**, over SSH from the second user's computer: nothing changes at the laptop. Tried first: from a Windows VM over Wi-Fi it was far too slow to type in, and the container failed to start inside the X2Go session.
- **At the laptop itself**, with a minimal X server started from the text console: no network in between, and the board is plugged in right there. It gives the account an "active local" session, which polkit by default allows to power off the machine.

## Decision

Option 5, used at the laptop itself, with X2Go kept as an optional remote path. User sessions, including the container, get `MemoryMax=16G` and `CPUWeight=50` on `user.slice` ([`bootstrap/host/user-slice-limits.conf`](../../bootstrap/host/user-slice-limits.conf)). A polkit rule stops anyone outside the `sudo` group from powering off, rebooting or suspending hl-node1 ([`bootstrap/host/polkit-desktop-no-power.rules`](../../bootstrap/host/polkit-desktop-no-power.rules)). k3s keeps running alongside. The steps are in [runbook 08](../runbooks/08-temporary-desktop.md).

## Consequences

- k3s, the network, sshd, TLP and the lid setting stay as runbook 02 set them. The desktop packages go in with `--no-install-recommends`, so NetworkManager, power-profiles-daemon (which would remove TLP), a desktop power manager (which could override the lid setting) and a display manager stay out. The node still boots to a text login.
- Podman pulls in Debian's `iptables`, which k3s then prefers over its bundled copy. It's the same version and backend (1.8.11, nf_tables), which runbook 08 checks.
- If a build runs out of memory, the kernel kills processes inside user sessions, never k3s. The CPU weight is a priority, not a cap: builds use all 8 threads while the cluster is idle and slow down a little only while it's busy.
- Disk I/O isn't limited (NVMe's default scheduler ignores I/O weights), so heavy builds could slow etcd's writes. Runbook 08 checks etcd's warnings during a build.
- hl-node1 gains a second user (no sudo) and a desktop: a temporary exception to the headless nodes of [ADR-0001](0001-debian-host-os.md). The account has a password, which works only at the laptop's keyboard: sshd still accepts keys only.
- Anyone at the laptop can still shut it down with the physical power button, which polkit doesn't see. Ctrl+Alt+Del is masked so it can't reboot the node from the text console.
- A browser (Firefox ESR) runs on the control-plane node, under the unprivileged account. Acceptable while temporary; not something to keep.
- While the desktop is installed, `node-prep.sh`'s `full-upgrade` could pull in new recommended packages; simulate upgrades first (runbook 08).
- It's temporary: runbook 08 ends with removing everything. Phase 6's optional full rebuild of hl-node1 assumes it's gone.
