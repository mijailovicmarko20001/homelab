# 2026-12-09: Network check and first Debian install

## Goal

Finish Phase 0 (confirm the network, decide the node IPs) and install Debian on `hl-node1` ([runbook 01](../runbooks/01-os-install.md)).

## What happened

- Subnet and gateway confirmed from the Mac: `192.168.1.0/24`, gateway `.1`.
- Tried to log into the router to see the DHCP range and add reservations. It turned out to be managed by the internet provider: the password on the sticker is the Wi-Fi one, and the admin password isn't given out. Asked the provider for access.
- Inferred the DHCP range instead: both of the Mac's leases were `.10x`, so the range probably starts at `.100`. Moved the MetalLB pool plan to `.30`-`.49` so it's safe either way.
- Wrote the USB stick from Windows (no USB-A port on the Mac), installed Debian 13 on `hl-node1`.

## What broke and how I fixed it

- Symptom: the router locked me out for 10 minutes.
  - Cause: several wrong admin passwords in a row.
  - Fix: none possible; the router is provider-managed. This led to static IPs set on the nodes ([ADR-0009](../decisions/0009-static-node-ips.md)).
- Symptom: confusion over which ISO to download; the Debian page offers a "mac" netinst variant.
  - Cause: that variant is for old Intel Macs only.
  - Fix: `debian-13.x.x-amd64-netinst.iso` from `current/amd64/iso-cd/`, checked against `SHA256SUMS`. Runbook 01 now names the exact file.
- Symptom: unsure about Rufus settings (MBR vs GPT, file system, cluster size).
  - Cause: in DD Image mode Rufus copies the ISO byte for byte and ignores those settings.
  - Fix: defaults are fine; documented in runbook 01.
- Symptom: left "Debian desktop environment" ticked in the installer.
  - Cause: it's ticked by default.
  - Fix: reinstalled with only "SSH server" and "standard system utilities".
- Symptom: SSH from VS Code's terminal to the node failed with `No route to host`, while Terminal.app worked.
  - Cause: macOS 15+ asks each app for "Local Network" permission, and VS Code didn't have it.
  - Fix: allow it in System Settings > Privacy & Security > Local Network, or use Terminal.app. Added to [runbook 00](../runbooks/00-workstation-setup.md#5-allow-local-network-access-macos-15).

## Follow-ups

- [ ] Provider's answer on the DHCP range (still open in the plan)
- [x] Install `hl-node2` (done 2026-12-12)
