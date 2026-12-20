# 2026-12-15: IPv6 off, and the k3s server

## Goal

Close the last gap from node prep, then install the k3s server on `hl-node1` ([runbook 03](../runbooks/03-k3s-install.md) steps 1-3).

## What happened

- Noticed that both nodes had public IPv6 addresses next to their IPv4 ones. With IPv6 there's no NAT, so the nodes could be reachable from the internet unless the router's firewall blocks it, and the router is locked.
- Couldn't test from outside (no IPv6 on the phone's mobile network, no other machine), so turned IPv6 off on the nodes with a sysctl file ([ADR-0011](../decisions/0011-ipv6-off-on-nodes.md)). Loopback keeps `::1`. Checked on both nodes: the settings read `1 1 0` and no global IPv6 address is left.
- Picked k3s `v1.37.3+k3s1` (the current stable) and installed the server. `hl-node1` was `Ready` within a minute with roles `control-plane,etcd`, and no Traefik or servicelb pods.

## What broke and how I fixed it

- Symptom: `ssh hl-node1 'sysctl -n ...'` said `command not found`.
  - Cause: same as `swapon`: `/usr/sbin` isn't on a normal user's PATH.
  - Fix: read the values from `/proc/sys/net/ipv6/conf/*/disable_ipv6` instead; runbook 02 step 11 does that now.
- Symptom: a `helm-install-gateway-api-crd` pod in `Completed`, which the runbook didn't mention.
  - Cause: newer k3s versions install the Gateway API resource definitions with a one-time job.
  - Fix: nothing to fix; noted in runbook 03.
- Symptom: "my password doesn't work" when logging in.
  - Cause: I typed `sudo hl-node1` instead of `ssh hl-node1`, so the Mac asked for its own password.
  - Fix: `ssh hl-node1`. Read the prompt: `user@MacBook ~ %` is the Mac, `user@hl-node1:~$` is the node.

## Follow-ups

- [x] Join `hl-node2` as agent (done 2026-12-17)
- [x] After the next reboot, check that IPv6 stayed off (2026-12-20, `hl-node1` after the MetalLB failover reboot: `disable_ipv6` is `1` for `all` and `default`, `0` for `lo` as intended)
