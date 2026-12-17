# 2026-12-12: Static IPs and SSH setup

## Goal

Install Debian on `hl-node2`, give both nodes addresses that never change, and start [runbook 02](../runbooks/02-node-prep.md).

## What happened

- `hl-node2` installed. Both nodes were on DHCP addresses, and `hl-node1` had already moved from `.103` to `.108` after a night switched off.
- Checked that `.11` and `.12` were free (no ping answer), then decided on static IPs set on the nodes ([ADR-0009](../decisions/0009-static-node-ips.md)), because the router can't do reservations.
- Recorded each laptop's specs: CPU, RAM, disk and BIOS version in the [inventory](../hardware-inventory.md), serials and MAC addresses in the local file.
- Created a separate SSH key for the lab (`~/.ssh/id_ed25519_homelab`) instead of reusing my everyday key.

## What broke and how I fixed it

- Symptom: the review agent found two bugs in the first static IP instructions, before I ran them.
  - Cause: a verify step pinged `hl-node1` by name (`ping` doesn't read `~/.ssh/config`), and rerunning the step overwrote the backup that the undo relied on.
  - Fix: ping by IP; keep the installer's original as `/etc/network/interfaces.orig`, written only once.
- Symptom: after a restart the nodes had new DHCP addresses, and SSH warned about a changed host identity.
  - Cause: DHCP handed out different addresses, and the Mac remembered another machine at one of them.
  - Fix: `ssh-keygen -R <address>`, then connect again. Static IPs end this for good.
- Symptom: pasting the `~/.ssh/config` block into the terminal gave `command not found: User` and `sethostname: Operation not permitted`.
  - Cause: it was file content, not commands; zsh ran each line (`HostName` tried to rename the Mac, without permission).
  - Fix: runbook 02 step 4 now appends the block with a command (`cat >> ~/.ssh/config`). Also: `User` is the user on the nodes, not the Mac's.
- Symptom: `scp -r bootstrap user@192.168.1.10x` created folders named after the address inside the repo.
  - Cause: without a `:` after the address, `scp` treats it as a local folder name.
  - Fix: `scp -r bootstrap host:homelab-bootstrap` (note the colon); deleted the stray folders before committing, because their names contained my user name.

## Follow-ups

- [x] Run step 3 on both nodes and check they come back on `.11`/`.12` (done; confirmed by the script run on 2026-12-14)
