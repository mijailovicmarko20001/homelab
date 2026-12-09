# Hardware inventory

Fill in the blanks as you go. Update this file in the same commit as any hardware, IP or BIOS change.

**This repo is public.** Details that identify the actual hardware or household (serial numbers, MAC addresses, interface names, the router model and the provider) go in `docs/hardware-inventory.local.md` instead. That file is never committed: `.gitignore` excludes `*.local.md`. Create it once from the template:

```bash
# on workstation, from the repo root
cp docs/hardware-inventory.local.example.md docs/hardware-inventory.local.md
```

## Nodes

| Field | hl-node1 | hl-node2 | hl-node3 (planned) |
| --- | --- | --- | --- |
| Model | ThinkPad T14s Gen 1 | ThinkPad T14s Gen 1 | Mini PC (TBD) |
| CPU | | | |
| RAM | 32 GB | 16 GB | |
| Disk | | | |
| Role (now) | k3s server | k3s agent | - |
| Role (Phase 8) | k3s server | k3s server | k3s server |
| OS | Debian 13 | Debian 13 | Debian 13 |
| k3s version | | | |
| Ethernet adapter | | | |
| Serial number, MACs, interface name | local file | local file | local file |
| IP address | 192.168.1.11 (example) | 192.168.1.12 (example) | 192.168.1.13 (example) |
| Install date | | | |
| BIOS version | | | |

Tip: the interface name for a USB adapter often looks like `enx001122334455` (the MAC), so it goes in the local file too. Find it with `ip -br link`.

## Network

| Item | Value |
| --- | --- |
| Router | Provider-managed; model and provider in the local file |
| Router admin URL | http://192.168.1.1 (locked by the provider; access requested 2026-12-09) |
| LAN subnet | 192.168.1.0/24 (confirmed 2026-12-08) |
| Gateway | 192.168.1.1 (confirmed 2026-12-08) |
| Router DHCP range | Probably starts at .100; end unknown (.199 or .254). Inferred 2026-12-09, not confirmed (see below) |
| DHCP lease time | 2 hours (from the Mac's lease, 2026-12-09) |
| Node IP range (reserved) | e.g. .11-.19 |
| MetalLB pool (Phase 4) | .30-.49 (planned): below .100, so it's safe whichever way the DHCP range ends |
| kube-vip API VIP (Phase 8) | e.g. .10 |
| DNS domain | `home.arpa` |
| Switch | TP-Link TL-SG105, unmanaged, 5x 1 GbE |
| Cables | Cat5e |

### Confirm the network

Do this in Phase 0, before installing anything. You don't need the nodes connected: everything comes from your Mac, the router and the Ethernet adapters.

1. **Subnet and gateway.** With your Mac on the home network (Wi-Fi is fine):
   ```bash
   # on workstation
   route -n get default | grep -E 'gateway|interface'   # gateway, and which interface your Mac uses
   ipconfig getifaddr en0                               # your Mac's IP (use the interface from the line above)
   ipconfig getoption en0 subnet_mask                   # 255.255.255.0 means a /24
   ```
   Checked 2026-12-08: gateway `192.168.1.1`, mask `255.255.255.0`, so the LAN is `192.168.1.0/24`.
2. **DHCP range.** Log in to the router's admin page (usually the gateway address in a browser) and find the LAN / DHCP settings. Write the range into the table above. The node IPs (.11-.19), the MetalLB pool (.30-.49) and the VIP (.10) must all be **outside** it.

   Our router is locked by the provider, so the range was inferred instead (2026-12-09). The Mac's DHCP leases were `.102` (Wi-Fi) and `.104` (wired), which matches TP-Link's default start of `.100`. Whether the range ends at `.199` or `.254` is unknown, which is why everything the lab uses sits below `.100`. To repeat the check:
   ```bash
   # on workstation
   IF=$(route -n get default | awk '/interface/{print $2}')
   ipconfig getpacket "$IF" | grep -E 'yiaddr|lease_time|server_identifier'   # your lease, its length (hex seconds) and the DHCP server
   ping -c 2 192.168.1.11; arp -n 192.168.1.11                                  # before using an address: no reply, no ARP entry
   ```
   Replace the inferred values with the real ones once the provider confirms them.
3. **Ethernet adapter MACs.** Read them from the label, or plug each adapter into your Mac and run:
   ```bash
   # on workstation, with the adapter plugged in
   networksetup -listallhardwareports    # find the USB/Thunderbolt Ethernet entry, note "Ethernet Address"
   ```
   Write each MAC into the local inventory file, against the node that adapter will live on.
4. **Reserve the IPs.** In the router, add a DHCP reservation per MAC (`.11` for `hl-node1`, `.12` for `hl-node2`). Routers accept a reservation before the device has ever connected.
5. **Drop the "(example)" markers** in this file once each value is confirmed.

If your subnet ever turns out to be different, every place that needs changing is listed by:

```bash
# on workstation, from the repo root
grep -rn --exclude-dir=.git '192\.168\.1\.' .
```

**Wiring:** router LAN port -> switch port 1; `hl-node1` -> port 2; `hl-node2` -> port 3; port 4 reserved for `hl-node3`; port 5 spare/workstation.

### How IPs are assigned

Preferred: a **DHCP reservation** on the router for each node's Ethernet MAC. The node config stays plain DHCP, and the router hands out the same IP every time.

Fallback, if the router can't reserve: a static IP on the node, see [runbook 02](runbooks/02-node-prep.md#static-ip-fallback).

## BIOS settings (both ThinkPads)

| Setting | Value | Why |
| --- | --- | --- |
| Config > Power > Power On with AC Attach | Enabled | Auto-boot after power cut |
| Config > Network > Wake On LAN | AC Only | Remote wake if needed |
| Security > Secure Boot | Enabled (default) | Debian supports it via shim |
| Security > Virtualization > VT-x / AMD-V | Enabled | Useful later (VMs, Talos sandbox) |
| Startup > Boot order | USB first during install, then SSD | |

## Other gear

| Item | Notes |
| --- | --- |
| USB install stick | Debian 13 netinst |
| Ethernet adapters | Model and which node each is on: |
