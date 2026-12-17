# 2026-12-14: Node prep, and a script for it

## Goal

Finish [runbook 02](../runbooks/02-node-prep.md) on both nodes.

## What happened

- Worked through steps 5-9 by copying commands from the runbook. It was slow and easy to get half-right, so the on-node steps became a script, [`node-prep.sh`](../../bootstrap/host/node-prep.sh) ([ADR-0010](../decisions/0010-node-prep-script.md)). It takes the node name, checks each setting before changing it, and ends with a pass/fail list.
- The script passed every check on both nodes, then both rebooted onto `.11`/`.12`, pinged each other by name, and resolved DNS. Phase 1 done.

## What broke and how I fixed it

- Symptom: `tlp-stat -b` showed charge thresholds `0` and `100` after step 8.
  - Cause: a typo in `tlp-battery.conf`: `START_CHARG_THRESH_BAT0` instead of `START_CHARGE_THRESH_BAT0`. TLP ignores names it doesn't know, silently.
  - Fix: corrected the file, reinstalled it; now `75` and `80`. Lesson: always run the verify step, even for "simple" config.
- Symptom: a wall of `perl: warning: Setting locale failed` on every `tlp-stat` and `sensors-detect`.
  - Cause: macOS Terminal sends `LC_CTYPE=UTF-8` over SSH, which isn't a valid locale on Debian.
  - Fix: Terminal > Settings > Profiles > Advanced, untick "Set locale environment variables on startup" ([runbook 00](../runbooks/00-workstation-setup.md)). The script sets `LC_ALL=C.UTF-8` itself.
- Symptom: the first script run added the node names to `/etc/hosts` on `hl-node2`, though I had done step 13 by hand.
  - Cause: the runbook's guard checked for `hl-node2.home.arpa`, which the installer had already written (as `127.0.1.1`), so the step silently did nothing there.
  - Fix: the guard checks for the IP now; the script always did.
- Symptom: the script reported "changed: swap commented out" on both nodes, after step 10 had been done by hand.
  - Cause: swap was off for the running system but still listed in `/etc/fstab`, so it would have come back at the next boot.
  - Fix: the script commented the line out.
- Symptom: `ssh hl-node2 'swapon --show'` said `command not found`.
  - Cause: `swapon` (like `sysctl`) is in `/usr/sbin`, which only root has on its PATH.
  - Fix: `free -h` instead (`Swap: 0B`).

## Follow-ups

- [x] Add a check to the script for everything the runbook verifies (battery start and stop, `/etc/hosts`)
