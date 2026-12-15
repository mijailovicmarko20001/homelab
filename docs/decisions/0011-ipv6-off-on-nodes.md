# 0011: IPv6 off on the nodes

- **Status:** accepted
- **Date:** 2026-12-15

## Context

The provider's router hands out IPv6 by itself, so each node picked up a public IPv6 address next to its static IPv4 one. Unlike IPv4, where the nodes hide behind the router's NAT, a public IPv6 address can be reached from the internet unless the router's firewall blocks incoming connections. The router is locked ([ADR-0009](0009-static-node-ips.md)), so its firewall can't be checked, and there was no outside machine with IPv6 to test from.

The addresses can't be found by scanning (the range is huge), but they leak: every outgoing IPv6 connection shows them, and they are built from the adapter's MAC address, so they never change. Today only SSH listens (keys only); once k3s is installed (Phase 2) the API server, the kubelet and etcd listen too. The cluster is IPv4-only: `node-ip` in both k3s configs is the IPv4 address.

## Options

1. **Trust the router**: no work. Most provider routers block incoming IPv6, but we can't confirm this one does, and a firmware update could change it.
2. **Firewall on each node** (nftables, allow only the home LAN): keeps IPv6 working and protects against other LAN devices too. More to learn and maintain, and the rules must leave the cluster's own traffic alone (pod and service networks, flannel); a mistake breaks k3s in confusing ways.
3. **Turn IPv6 off on the nodes** (one sysctl file): nothing to reach, whatever the router does. The nodes lose IPv6, which nothing in the lab uses.

## Decision

Option 3: `bootstrap/host/sysctl-ipv6-off.conf` turns IPv6 off on every network interface (loopback keeps `::1`), installed in runbook 02 step 11 and by `node-prep.sh`.

A sysctl, not the `ipv6.disable=1` kernel parameter: the parameter removes the IPv6 stack completely, which breaks `ip6tables` (used by kube-proxy and the k3s network policy controller) and programs that expect `::1`. The sysctl keeps the stack loaded and only removes the addresses.

## Consequences

- The nodes are only reachable through IPv4, behind the router's NAT, like any other home device.
- Downloads and DNS answers that offer IPv6 fall back to IPv4; that already works today.
- A node firewall (option 2) is still worth considering later, against other devices on the home network; it would be a separate decision.
- If the lab ever needs IPv6 (dual-stack k3s, for example), this ADR is superseded first.
- To reverse: delete `/etc/sysctl.d/90-homelab-ipv6-off.conf` on the node and reboot.
