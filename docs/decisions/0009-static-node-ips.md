# 0009: Static node IPs because the provider's router is locked

- **Status:** accepted
- **Date:** 2026-12-12

## Context

Each node needs an IP that never changes: the k3s configs hard-code the server address (`node-ip`, `tls-san`, the agent's `server:` URL), and the runbooks and SSH config use it too. With plain DHCP the addresses already moved (`hl-node1` went from `.103` to `.108` after one night switched off; the lease time is 2 hours).

The plan was a DHCP reservation per node on the router. The router is managed by the internet provider and its admin page is locked; access has been requested but may never come. The router's DHCP range was inferred to start at `.100` (both of the Mac's leases were `.10x`), and `.11`/`.12` were checked to be unused.

## Options

1. **DHCP reservations on the router**: the nodes stay plain DHCP and the router hands out fixed addresses. Clean, but impossible without router access.
2. **Static IPs on the nodes**: each node sets its own address in `ifupdown`. Works today and survives a router swap or reset. Risk: a conflict if the router's DHCP range ever reaches the same address, and DNS must be configured on the node.
3. **Own router behind the provider's**: full control of DHCP and DNS for the lab. Costs money, adds double NAT, and makes lab services harder to reach from the rest of the home network.

## Decision

Static IPs on the nodes: `hl-node1` = `192.168.1.11`, `hl-node2` = `192.168.1.12`, gateway and DNS `192.168.1.1`. Everything the lab uses stays below `.100`, outside the router's inferred DHCP range.

## Consequences

- No dependency on router access; a router reset or replacement doesn't move the nodes.
- The config template `bootstrap/host/network-static.tmpl` is rendered on each node in runbook 02, because the interface name contains the adapter's MAC and stays out of this public repo.
- DNS on the nodes comes from `dns-nameservers` (needs the `resolvconf` package), not from DHCP.
- If the provider ever confirms a DHCP range that includes `.11`/`.12`, or the subnet changes, every node and the k3s configs must move; `grep -rn '192\.168\.1\.' .` lists the places.
- To reverse: delete `/etc/network/interfaces.d/10-homelab`, restore `/etc/network/interfaces` from the installer's original kept in `/etc/network/interfaces.orig`, and reboot (runbook 02 step 3 has the commands). If router access arrives, reservations can be added for the same addresses with no change on the nodes.
