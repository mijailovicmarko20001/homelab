# 2026-12-24: A temporary desktop with Vivado on hl-node1

## Goal

Give a second user Vivado 2020.1 for a Nexys A7-100T on `hl-node1`, without reinstalling anything and with k3s running the whole time ([ADR-0014](../decisions/0014-temporary-desktop-on-hl-node1.md), [runbook 08](../runbooks/08-temporary-desktop.md)).

## What happened

- Downloaded the 35.5 GB installer straight onto the node with `curl`, from the signed link the browser's download list shows. AMD's page showed no checksum, so `gzip -t` checked the archive instead.
- Installed XFCE, X2Go, podman and distrobox with `--no-install-recommends`. The host settings stayed the same (`host unchanged`).
- Built the Ubuntu 18.04 container and ran the batch install of Vivado HL WebPACK (Artix-7 only) over SSH as the new account, not in a desktop. Then deleted the installer: 32 GB used on the disk afterwards, 389 GB free.
- A Tcl script in batch mode found the board: `DEVICES: xc7a100t_0`.
- X2Go from the second user's Windows VM worked, but was unusable: typing a short command took minutes.
- Switched to a desktop at the laptop itself: a minimal X server started from the text console, a polkit rule against powering off, a password for the console, icons, and Firefox for mail and uploads.
- The cluster stayed healthy all evening: both nodes `Ready`, all 7 apps `Synced` and `Healthy`, no etcd warnings over 2 hours, hl-node1 at about 2.2 GiB and 3% CPU before any build.

## What broke and how I fixed it

- Symptom: the preflight showed `Inst iptables`, which the filter flags.
  - Cause: podman's network plugins depend on it. k3s prefers the host's `iptables` over its bundled one once it exists.
  - Fix: none needed. Both are 1.8.11 with nf_tables, and the host's `iptables` saw k3s's 148 `KUBE` rules. Runbook 08 step 4 now checks exactly that.
- Symptom: after installing the limits drop-in and `daemon-reload`, `user.slice` still showed `max` and `100`.
  - Cause: `daemon-reload` doesn't apply new limits to a slice that's already running.
  - Fix: `systemctl set-property --runtime user.slice MemoryMax=16G CPUWeight=50`, which needs no restart.
- Symptom: `xsetup -b ConfigGen` seemed to hang.
  - Cause: it was still `tar`, which unpacks 36 GB without printing anything.
- Symptom: `vivado -version` aborted with `locale::facet::_S_create_c_locale name not valid`.
  - Cause: the Mac's SSH client passes `LC_CTYPE=UTF-8`, which Linux doesn't know (the same thing caused Perl's locale warnings).
  - Fix: a wrapper, `~/.local/bin/vivado`, that sets `LC_ALL=en_US.UTF-8`. It replaces `distrobox-export`.
- Symptom: Windows' `ssh` refused the new key: "permissions are too open".
  - Fix: `-i` must name the private key, not the `.pub`, and `icacls` limits the key file to its owner.
- Symptom: `distrobox enter` failed with `OCI permission denied` inside the X2Go session, but worked over SSH.
  - Cause: not confirmed. Most likely the X2Go session's own D-Bus, so podman can't reach the account's systemd and falls back to managing cgroups itself. Moot once the laptop itself was used.
- Not a failure, but caught before it could happen: at the laptop's own keyboard, polkit lets any user power off without a password. A rule now blocks it for everyone outside `sudo`, and `ctrl-alt-del.target` is masked. `CanPowerOff`, `CanReboot` and `CanSuspend` all return `no` for the account.

## Follow-ups

- [ ] During the first real build: time it, and run runbook 08 step 14's checks.
- [ ] If X2Go is ever needed again, test the D-Bus theory from runbook 08 step 16.
- [ ] `~/desktop-preinstalled.txt` on hl-node1 is left from an earlier draft of the runbook; delete it.
- [x] `rpcbind` listens on port 111 (from runbook 02's `nfs-common`): it stays, because Longhorn (Phase 4) needs `nfs-common` (decided 2026-12-25).
- [ ] Remove it all (runbook 08 step 17) when the project is done.
