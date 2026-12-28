# Networking, end to end

A study guide to how networking works in this lab today (MetalLB and Traefik are installed; the [plan](plan.md) has what comes next). It starts at the cables and the home network, goes through the nodes and k3s, and ends at Kubernetes Services, MetalLB and Traefik. [architecture.md](architecture.md) is the short overview; this page goes deeper into the network and explains the why behind each piece.

Every address comes from the [hardware inventory](hardware-inventory.md), and the decisions behind the setup are in [`docs/decisions/`](decisions/). Values marked **(live)** were checked against the running cluster with a read-only identity: on 2026-12-20, and on 2026-12-25 for the summary and every Traefik value. Values marked **(repo)** come from files in this repo and were not (or could not be) checked on the machines.

Sections 3, 6 and 7 still use their 2026-12-20 example: `hello` as a `LoadBalancer` on `192.168.1.49`. [Runbook 07](runbooks/07-traefik.md) retired that on 2026-12-21. `hello` is now a `ClusterIP` behind Traefik, and Traefik's Service is the only `LoadBalancer` (`.30`). The mechanics those sections explain are unchanged; [section 8](#8-traefik-and-the-gateway-api) shows what differs for Traefik.

## Contents

1. [The one-page summary](#1-the-one-page-summary)
2. [The physical and home network](#2-the-physical-and-home-network)
3. [Layers 2 and 3 basics](#3-layers-2-and-3-basics)
4. [Networking on a node](#4-networking-on-a-node)
5. [k3s cluster networking](#5-k3s-cluster-networking)
6. [Kubernetes Services in depth](#6-kubernetes-services-in-depth)
7. [MetalLB in depth](#7-metallb-in-depth)
8. [Traefik and the Gateway API](#8-traefik-and-the-gateway-api)
9. [How GitOps fits the network picture](#9-how-gitops-fits-the-network-picture)
10. [Ports and protocols](#10-ports-and-protocols)
11. [What changes next](#11-what-changes-next)
12. [Troubleshooting](#12-troubleshooting)
13. [Glossary](#13-glossary)

---

## 1. The one-page summary

If you read nothing else, read this.

- **One flat home network**, `192.168.1.0/24`. The provider's router (`192.168.1.1`) does DHCP, NAT and DNS, and its admin page is locked. A small unmanaged switch connects the two nodes to it, and the Mac joins over Wi-Fi.
- **Two nodes with fixed IPs**: `hl-node1` = `192.168.1.11` (k3s server), `hl-node2` = `192.168.1.12` (k3s agent). They set their own addresses because the router can't be configured.
- **Pods live on a private network inside the cluster**: `10.42.0.0/16`, one `/24` slice per node. **Services live on another**: `10.43.0.0/16`. Neither exists on the home LAN. Flannel carries pod traffic between the nodes inside VXLAN tunnels (UDP 8472).
- **A Service is a stable virtual IP in front of changing pods.** `kube-proxy` on every node turns that virtual IP into real pod IPs with iptables rules (a destination rewrite called DNAT).
- **MetalLB gives a Service a real LAN address** (from its pool `192.168.1.30` to `.49`). In Layer 2 mode, one node answers the "who has this IP?" question (ARP) for that address, so traffic from the LAN arrives at that node, and `kube-proxy` forwards it to a pod.
- **Traefik is the one entry point for web apps**, on `192.168.1.30`. It picks the app by the name the client asked for (the HTTP `Host` header; for HTTPS, Traefik ends TLS first and then reads the same header), following Gateway API routes. Apps themselves stay plain `ClusterIP` Services.
- **Today's example:** `http://hello.lab.home.arpa` (the `hello` app) reaches Traefik on `.30`, which sends it to an nginx pod on either node. `hl-node2` currently announces `.30` **(live)**. HTTPS works the same way: Traefik ends TLS with a wildcard certificate from the lab's CA, and for `https://argocd.lab.home.arpa` re-encrypts to Argo CD.

```mermaid
flowchart LR
  mac["Mac<br/>curl http://hello.lab.home.arpa<br/>(name -> .30 via /etc/hosts)"] -->|"1. ARP: who has .30?"| n2
  n2["hl-node2 (announcer)<br/>answers ARP, kube-proxy DNAT<br/>to its local Traefik pod"] -->|"2. Local: no hop, no SNAT"| t2["Traefik pod<br/>10.42.1.13"]
  t2 -->|"3. Host: hello.lab.home.arpa<br/>matches the HTTPRoute"| p2["hello pod<br/>10.42.1.11"]
  t2 -->|"3. or a hello pod on hl-node1<br/>(VXLAN, UDP 8472)"| p1["hello pods<br/>10.42.0.16, .17"]
```

---

## 2. The physical and home network

### What is plugged into what

```mermaid
flowchart TB
  internet((Internet))
  subgraph lan["Home LAN 192.168.1.0/24 - one broadcast domain"]
    router["Provider router 192.168.1.1<br/>DHCP, NAT, DNS, Wi-Fi access point<br/>(locked)"]
    switch["TP-Link TL-SG105<br/>5-port gigabit switch, unmanaged"]
    n1["hl-node1 192.168.1.11<br/>k3s server, built-in Ethernet port"]
    n2["hl-node2 192.168.1.12<br/>k3s agent, USB Ethernet adapter"]
    mac["Mac (workstation)<br/>DHCP address, .100 or higher"]
    phone["Phone and other home devices<br/>DHCP addresses"]
  end
  internet --- router
  router ---|"Cat5e"| switch
  switch ---|"Cat5e"| n1
  switch ---|"Cat5e"| n2
  router -. "Wi-Fi" .- mac
  router -. "Wi-Fi" .- phone
```

Solid lines are cables, dotted lines are Wi-Fi. The wiring is listed in the [inventory](hardware-inventory.md#network): router to switch port 1, `hl-node1` to port 2, `hl-node2` to port 3, port 4 reserved for `hl-node3`, port 5 spare.

- **The router** is the provider's box. It is the DHCP server, the DNS forwarder, the NAT gateway to the internet and the Wi-Fi access point, all in one. The lab can't change any of its settings.
- **The switch** is unmanaged: no web page, no VLANs, no configuration. It learns which MAC address sits behind which port and forwards frames accordingly (more in [section 3](#3-layers-2-and-3-basics)).
- **The nodes are wired** because Wi-Fi is slower, less reliable and a poor fit for a server. Wi-Fi is switched off on both laptops. `hl-node2` uses a USB Ethernet adapter (its built-in port is unused, as the inventory records).
- **The Mac** normally uses Wi-Fi. The router's access point *bridges* Wi-Fi to its wired ports, which means a Wi-Fi device and a wired device are on the same network segment, with addresses from the same `192.168.1.0/24`. To the lab there is no difference between "on Wi-Fi" and "on a cable" apart from speed.

### The address plan

The inventory is the source of truth. Everything the lab uses is **below `.100`**, because the router's DHCP pool probably starts at `.100`.

| Address | Used for | Status |
| --- | --- | --- |
| `192.168.1.1` | Router: gateway, DHCP server, DNS | In use |
| `.10` | kube-vip virtual IP for the API server | Planned (Phase 8) |
| `.11` | `hl-node1` (k3s server) | In use |
| `.12` | `hl-node2` (k3s agent) | In use |
| `.13` to `.19` | More nodes (`hl-node3` is planned at `.13`) | Reserved |
| `.30` to `.49` | MetalLB pool `lab` | In use, see below |
| `.30` | Traefik: every web app, by name | In use **(live)** |
| `.31` to `.49` | Free for later Services (`.49` was the `hello` smoke test until 2026-12-21) | Free |
| `.100` and up | Router DHCP pool (Mac, phones, TV, ...) | Inferred, **not confirmed** |

Why below `.100`: the router's DHCP range is unknown. The Mac's leases were `.102` (Wi-Fi) and `.104` (wired) once, which suggests the range starts at `.100`, but where it ends (`.199` or `.254`) was never confirmed. Keeping everything below `.100` makes the lab safe either way, because the router will never hand one of these addresses to a phone. If it did, two devices would claim one address and both would misbehave.

### DHCP, static IPs and why the nodes set their own

**DHCP** (Dynamic Host Configuration Protocol) is how a device joining a network asks "give me an address". The router answers with an address, the gateway and the DNS server, and lends it for a lease time (2 hours here, from the Mac's lease).

The nodes can't rely on that, for two reasons ([ADR-0009](decisions/0009-static-node-ips.md)):

1. k3s configs, certificates and the kubeconfig all contain the server's address. When `hl-node1` was on DHCP its address went from `.103` to `.108` after one night switched off, which would break all of them.
2. The usual fix is a DHCP reservation on the router ("this MAC always gets this IP"), but the router is locked.

So each node sets a **static IP** on itself, in `/etc/network/interfaces.d/10-homelab`, rendered from [`bootstrap/host/network-static.tmpl`](../bootstrap/host/network-static.tmpl) **(repo)**. The file uses `ifupdown`, Debian's classic network configuration tool. Its shape:

```text
# /etc/network/interfaces.d/10-homelab (shape only; the interface name is private)
auto enx...
allow-hotplug enx...
iface enx... inet static
    address 192.168.1.11/24
    gateway 192.168.1.1
    dns-nameservers 192.168.1.1
    dns-search home.arpa
```

- `address .../24` sets the node's IP and its subnet size (`/24`, see [CIDR](#cidr-and-subnets)).
- `gateway` creates the **default route**: where to send everything that isn't on the local network.
- `dns-nameservers` and `dns-search` are applied by the `resolvconf` package, which writes `/etc/resolv.conf`.
- `auto` makes boot wait for the interface, and `allow-hotplug` brings a USB adapter up even if it appears late.
- The interface name (a USB adapter's name usually looks like `enx` followed by its MAC address) stays out of the public repo, which is why the file is a template.

A static address that sits outside the router's DHCP pool survives a router reboot, a router replacement and a lease expiry.

### NAT and why nothing is reachable from the internet

Every device at home has a **private address** (`192.168.x.x` is one of the ranges reserved for private use and never routed on the internet). The router has one **public address** from the provider and does **NAT** (Network Address Translation, in practice "port address translation"):

1. The Mac sends a packet to GitHub: `192.168.1.102:51000 -> GitHub:443`.
2. The router rewrites the source to its own public address and a spare port, and remembers the mapping: `public:40000 <-> 192.168.1.102:51000`.
3. GitHub answers to `public:40000`. The router looks up the mapping and rewrites the destination back to the Mac.

An unsolicited packet from the internet matches no mapping, so the router drops it. This is why the nodes, the API server on `6443` and Traefik's `.30` address are invisible from outside. Nobody has to configure a firewall: the absence of a mapping is the protection.

Two caveats, both unverifiable because the router is locked: this assumes the provider hasn't set up port forwarding, and it relies on IPv6 not bypassing NAT, which is the next topic. Remote access is a Phase 7 topic (Tailscale), done deliberately.

### IPv6 is off on the nodes

IPv6 has no NAT, because every device can have a public address. The provider's router hands out public IPv6 addresses by itself, and each node picked one up. Whether the router's firewall blocks incoming IPv6 can't be seen ([ADR-0011](decisions/0011-ipv6-off-on-nodes.md)).

So both nodes switch IPv6 off with a sysctl file, [`bootstrap/host/sysctl-ipv6-off.conf`](../bootstrap/host/sysctl-ipv6-off.conf) **(repo)**. A **sysctl** is a kernel setting changed at run time. It was chosen over the `ipv6.disable=1` kernel parameter because that parameter removes the IPv6 stack entirely, which breaks `ip6tables` (used by `kube-proxy` and the network policy controller) and programs expecting `::1`. The sysctl keeps the stack and removes the addresses (loopback `::1` stays).

Consequence for the whole cluster: it is **IPv4-only**. You will see `ipFamilies: [IPv4]` and `ipFamilyPolicy: SingleStack` on Services **(live)**, and `node-ip` in both k3s configs is an IPv4 address.

### DNS today

**DNS** (Domain Name System) turns names into addresses. Three layers exist, none of them custom yet:

| Who asks | Where the answer comes from |
| --- | --- |
| The Mac and phones | The router's DNS forwarder (handed out by DHCP). The Mac can't resolve `hl-node1` by name; the Mac's `~/.ssh/config` maps `hl-node1` to `192.168.1.11` for SSH ([runbook 02](runbooks/02-node-prep.md)). App names (`hello.lab.home.arpa`, `argocd.lab.home.arpa`) resolve to `.30` only on the Mac, through lines in its `/etc/hosts` ([runbook 07](runbooks/07-traefik.md)). Phones can't use them yet. |
| The nodes | `192.168.1.1` (the router), from `dns-nameservers`, with search domain `home.arpa`. Plus **`/etc/hosts`** on each node, which lists both nodes (`192.168.1.11 hl-node1.home.arpa hl-node1`, and the same for `.12`), so nodes find each other without DNS. |
| Pods | CoreDNS inside the cluster (`10.43.0.10`), which answers cluster names itself and forwards everything else to the node's resolver, so ultimately the router. See [section 5](#coredns-and-how-a-pod-finds-a-service). |

`home.arpa` is the domain suffix **reserved for home networks** (RFC 8375). It will never exist in the public DNS, so it can't collide with a real website, and it is the right place for lab names. Nothing in the router knows `*.home.arpa`: names under it only work where we add them ourselves (`/etc/hosts` today, a local DNS server in Phase 4).

---

## 3. Layers 2 and 3 basics

Networking is described in layers. Two matter for this lab.

| Layer | Name | Address | Unit | Who handles it |
| --- | --- | --- | --- | --- |
| 2 | Data link ("Ethernet") | **MAC address** | frame | Network card, switch, Wi-Fi access point |
| 3 | Network ("IP") | **IP address** | packet | Router, the kernel's routing table, iptables |

### MAC vs IP

- A **MAC address** (Media Access Control address, six bytes like `aa:bb:cc:dd:ee:ff`) identifies a **network card**. It is burned in by the manufacturer and only matters on the local segment. This repo keeps real MACs private.
- An **IP address** identifies a **host on a network** and can be reassigned. It is structured, so routers can summarize "everything in `192.168.1.0/24`" as one entry.

On one segment, devices deliver frames by MAC. IP is how you say *who* you want to reach, and MAC is how the last hop is actually delivered.

### CIDR and subnets

**CIDR** (Classless Inter-Domain Routing) notation writes a network as `address/prefix-length`. `192.168.1.0/24` means "the first 24 bits are fixed, the last 8 vary", which gives 256 addresses (`.0` to `.255`). `.0` names the network, `.255` is the broadcast address and `.1` to `.254` are usable.

A device compares the destination of every packet with its own subnet:

- **Inside the subnet** (`192.168.1.x`): deliver directly to that device. No router is involved.
- **Outside the subnet**: hand the packet to the **default gateway** (`192.168.1.1`), which forwards it.

This has a consequence for MetalLB: `192.168.1.49` is inside the Mac's subnet, so the Mac never sends traffic for it to the router. It looks for `.49` *on the wire* with ARP. That is the entire reason Layer 2 mode works.

### Broadcast domains

A **broadcast domain** is the set of devices that receive each other's broadcast frames (destination MAC `ff:ff:ff:ff:ff:ff`). A switch forwards broadcasts out of every port, and the router bridges the Wi-Fi to its wired ports. So **every device in the house is one broadcast domain**: the Mac, the phones, both nodes, the router. There are no VLANs because the switch is unmanaged. That is simple, and it is what lets MetalLB's announcements reach every device. Guest Wi-Fi or an access point's "client isolation" feature could break it, because isolated clients can't see each other's ARP traffic (see [limits of Layer 2 mode](#limits-of-layer-2-mode)).

An unmanaged switch is a bit smarter than a hub. It keeps a table of "MAC seen on port N", forwards a unicast frame only to the right port, and **floods** broadcasts and frames for unknown MACs to every port.

### ARP, with a worked example

**ARP** (Address Resolution Protocol) answers: "I know the IP, what is the MAC?". The sender broadcasts a question, and the owner of that IP replies directly.

The Mac (say `192.168.1.102`) runs `curl http://192.168.1.49`. `.49` is in its subnet, so it needs the MAC of whoever owns `.49`. Placeholders `MAC_MAC`, `MAC_N1` stand for real addresses:

```text
1. Mac checks its ARP cache (arp -n 192.168.1.49): no entry.
2. Mac broadcasts an ARP request, to ff:ff:ff:ff:ff:ff:
      "Who has 192.168.1.49? Tell 192.168.1.102."
3. The switch floods it to all ports; the router bridges it to Wi-Fi.
   Every device sees it. Only one cares: the MetalLB speaker on hl-node1
   (the announcer for .49). Everyone else ignores it.
4. hl-node1's speaker replies, unicast, to MAC_MAC:
      "192.168.1.49 is at MAC_N1."     (MAC_N1 = hl-node1's Ethernet card)
5. Mac stores 192.168.1.49 -> MAC_N1 in its ARP cache.
6. Mac sends the TCP SYN as an Ethernet frame:
      destination MAC = MAC_N1, destination IP = 192.168.1.49.
   The switch forwards it to hl-node1's port only.
```

Observations:

- `.49` is not an address *of* `hl-node1`, which has `.11`. The node simply answers for `.49` too. So on the Mac, `arp -n 192.168.1.49` and `arp -n 192.168.1.11` show **the same MAC** while `hl-node1` is the announcer. That's a very handy check.
- The ARP cache is the reason failover isn't instant: the Mac keeps using the old MAC until the entry expires or a new announcement overwrites it.
- **Gratuitous ARP** is an ARP message nobody asked for: "192.168.1.49 is at MAC_N2". It makes everyone refresh their cache at once. MetalLB sends it when a node takes over.
- ARP only works inside one broadcast domain. Beyond the router, the protocol is IP routing only.

---

## 4. Networking on a node

```mermaid
flowchart TB
  subgraph node["One node (for example hl-node1)"]
    direction TB
    nic["Ethernet interface enx... (generic name)<br/>192.168.1.11/24"]
    subgraph kernel["Linux kernel"]
      direction TB
      ipt["iptables NAT rules from kube-proxy<br/>(Service IP to pod IP)"]
      flannel["flannel.1: VXLAN device<br/>10.42.0.0/32 (this node's tunnel end)"]
      cni0["cni0: bridge, 10.42.0.1/24<br/>the gateway of the pods on this node"]
    end
    podA["Pod A 10.42.0.12<br/>eth0"]
    podB["Pod B 10.42.0.13<br/>eth0"]
    podA ---|"veth pair"| cni0
    podB ---|"veth pair"| cni0
    cni0 --- ipt
    ipt --- flannel
    ipt --- nic
    flannel --- nic
  end
  lan["Home LAN"]
  nic --- lan
```

### Interfaces in general terms

An **interface** is a network attachment point on a machine. On each node you will find, in roughly this order:

- **`lo`**: loopback (`127.0.0.1`), traffic that never leaves the machine.
- **The Ethernet interface**: the one real network card the node uses, named like `enx...` for a USB adapter. It holds the node's IP (`192.168.1.11` or `.12`). The Wi-Fi interface is disabled.
- **`flannel.1`**: a VXLAN device created by flannel, the tunnel end for pod traffic to the other node.
- **`cni0`**: a software **bridge** (a virtual switch inside the kernel) that all pods on this node plug into. It also has an IP, the first of the node's pod `/24` (`10.42.0.1` on `hl-node1`), which is the pods' default gateway **(live: the hello pods' probe logs show the kubelet's requests arriving from `10.42.0.1` and `10.42.1.1`)**.
- **`vethXXXX`**, one per pod: see below.

Don't expect to find more than that; the interface names stay out of the repo, and `ip -br link` on a node shows them.

### The default route and the routing table

The **routing table** tells the kernel which interface and next hop to use for each destination. `ip route` on a node shows entries of roughly this form **(shape from k3s/flannel defaults, not captured from the nodes)**:

```text
# on hl-node1: ip route (shape, abbreviated)
default via 192.168.1.1 dev enx...                    # anything unknown goes to the router
192.168.1.0/24 dev enx... proto kernel src 192.168.1.11   # the home LAN is directly reachable
10.42.0.0/24 dev cni0 proto kernel src 10.42.0.1      # pods on this node, via the bridge
10.42.1.0/24 via 10.42.1.0 dev flannel.1 onlink       # pods on hl-node2, via the VXLAN tunnel
```

The kernel picks the **most specific** (longest prefix) match. A packet for `10.42.1.11` matches `10.42.1.0/24` (more specific than `default`) and goes into flannel's tunnel.

### What k3s adds on a node

- **Flannel** (built into the k3s process, not a separate pod) creates `flannel.1`, hands this node its pod `/24`, and keeps a table of "which node owns which pod `/24`, and what is its IP". It writes the routes above and the tunnel forwarding table.
- **The CNI plugin** (Container Network Interface: the standard way a container runtime asks for pod networking) creates, for each new pod: a network namespace, a **veth pair** and a plug into `cni0`.
  - A **network namespace** is an isolated copy of the network stack. Each pod has its own, so its own `eth0`, its own IP and its own routing table.
  - A **veth pair** is a virtual cable with two ends. One end is `eth0` inside the pod, the other end stays on the node and is plugged into `cni0`.
- **`kube-proxy`** (also built into the k3s process) writes **iptables** rules that implement Services, see [section 6](#how-kube-proxy-implements-a-service). **iptables** is the Linux packet filter and rewriter. On Debian 13 the `iptables` command is a front end to the newer **nftables** engine in the kernel, so tools may show the rules in either form. This lab leaves k3s's default proxy mode alone, which is iptables **(repo: no override in `bootstrap/k3s/`)**; confirm on a node with `sudo iptables-save -t nat | grep KUBE-SVC | head` or `sudo nft list tables`.
- **A network policy controller** (kube-router, embedded in k3s) enforces `NetworkPolicy` objects. Only Argo CD's chart creates any today, four in the `argocd` namespace **(live)**.

Pods talk to pods on the **same node** through `cni0` only. Pods on **different nodes** go through `flannel.1` and the tunnel ([section 5](#flannel-and-vxlan)).

---

## 5. k3s cluster networking

### The addresses

| Range | Used for | How it is divided |
| --- | --- | --- |
| `192.168.1.0/24` | Home LAN: nodes, API server, MetalLB addresses | We choose, see [section 2](#the-address-plan) |
| `10.42.0.0/16` | **Pods** (the "cluster CIDR") | A `/24` per node: `hl-node1` has `10.42.0.0/24`, `hl-node2` has `10.42.1.0/24` **(live)** |
| `10.43.0.0/16` | **Services** (the "service CIDR") | Virtual only; allocated by the API server |

These are k3s defaults: no `cluster-cidr` or `service-cidr` appears in [`bootstrap/k3s/`](../bootstrap/k3s/) **(repo)**. `10.42.x` and `10.43.x` are private ranges that don't overlap with the home `192.168.1.0/24`, which is why they work. A third node would get `10.42.2.0/24`.

A `/24` per node means a node has 256 pod addresses (and k3s allows 110 pods per node by default), and the kernel can route "which node?" by looking at the third number: `10.42.1.x` is on `hl-node2`.

**Pod IPs** are real in the sense that they are on interfaces and routable *between nodes*, but the home network knows nothing about `10.42.0.0/16`. A phone can't reach `10.42.0.12`. **Service IPs** are not on any interface at all: they are only matched in iptables rules ([section 6](#how-kube-proxy-implements-a-service)), so you can't ping a Service IP and it doesn't appear in `ip addr`.

Confirmed cluster state **(live)**:

```text
# on workstation: kubectl get nodes -o wide (abbreviated)
NAME       STATUS   ROLES                INTERNAL-IP    VERSION
hl-node1   Ready    control-plane,etcd   192.168.1.11   v1.37.3+k3s1
hl-node2   Ready    worker               192.168.1.12   v1.37.3+k3s1
```

### Flannel and VXLAN

**Flannel** is the CNI that makes the pod network span both nodes. **VXLAN** (Virtual eXtensible LAN) is its transport: it wraps a complete Ethernet frame from one node's pod network inside a UDP packet between the nodes, so the pod traffic crosses a physical network that knows nothing about `10.42.x.x`. Flannel's backend here is `vxlan` with network identifier (VNI) `1`, and each node advertises its own LAN IP as the tunnel endpoint **(live: node annotations `flannel.alpha.coreos.com/backend-type: vxlan`, `public-ip: 192.168.1.11` and `.12`)**. VXLAN uses **UDP port 8472** (the Linux kernel's default; the standard's number is 4789).

Why VXLAN and not plain routing: it works on any network without asking the router to learn pod routes, and the router is locked.

The cost is **overhead**: each wrapped packet carries 50 extra bytes (14 Ethernet, 20 IP, 8 UDP and 8 VXLAN). On a 1500-byte LAN the tunnel's payload is therefore limited to **1450 bytes**, and flannel sets the MTU of `flannel.1` and of the pods accordingly. (MTU is the largest packet an interface sends.) Mismatched MTUs cause "small requests work, big ones hang", a classic overlay-network symptom.

### A packet walk: pod on hl-node1 to pod on hl-node2

Take `hello` pod `10.42.0.12` (on `hl-node1`) sending a request to `hello` pod `10.42.1.11` (on `hl-node2`) **(live addresses)**:

```mermaid
sequenceDiagram
  participant A as Pod 10.42.0.12<br/>(hl-node1)
  participant K1 as hl-node1 kernel<br/>cni0, flannel.1
  participant LAN as Switch
  participant K2 as hl-node2 kernel<br/>flannel.1, cni0
  participant B as Pod 10.42.1.11<br/>(hl-node2)
  A->>K1: IP 10.42.0.12 to 10.42.1.11, out of eth0 into the veth, to cni0
  Note over K1: Route: 10.42.1.0/24 via flannel.1
  K1->>K1: flannel.1 wraps the frame in VXLAN (VNI 1)
  K1->>LAN: outer packet 192.168.1.11 to 192.168.1.12, UDP 8472
  LAN->>K2: forwards by MAC to hl-node2's port
  K2->>K2: flannel.1 unwraps, inner packet is 10.42.0.12 to 10.42.1.11
  Note over K2: Route: 10.42.1.0/24 dev cni0
  K2->>B: delivered over the veth pair
  B-->>A: the reply takes the same path in reverse
```

1. The pod sends to `10.42.1.11`. That is not in its own `/24`, so it sends to its gateway `10.42.0.1` (`cni0`) by ARP, as any host would.
2. In the node's kernel, the route for `10.42.1.0/24` points at `flannel.1`.
3. Flannel previously filled in two tables, so no ARP or broadcast happens in the tunnel: the *neighbor table* says "the next hop `10.42.1.0` has this virtual MAC", and the *forwarding database* (FDB, `bridge fdb show dev flannel.1`) says "that virtual MAC is reached at `192.168.1.12`".
4. The kernel builds the outer packet: source `192.168.1.11`, destination `192.168.1.12`, UDP, destination port `8472`, with the VXLAN header (VNI 1) and the original frame inside. From here on it is an ordinary packet between two nodes on the same subnet: ARP for `192.168.1.12`, then the switch forwards it.
5. `hl-node2` receives it on UDP 8472, unwraps it and routes `10.42.1.11` to `cni0` and down the veth into the pod.

The same path serves everything cross-node: `argocd` pods on `hl-node2` talk to CoreDNS on `hl-node1` this way, since CoreDNS (`10.42.0.7`) runs on `hl-node1` **(live)**.

**Pod to the outside** (for example Argo CD to GitHub, or the Argo CD controller to the API server at `192.168.1.11:6443`) takes a different branch. The destination isn't a pod subnet, so the packet leaves through the node's Ethernet interface and flannel adds a **masquerade** rule: the packet's source is rewritten from the pod IP to the node's IP (`192.168.1.12`), because nothing on the LAN knows how to route replies to `10.42.x.x`. The home router then NATs it a second time on the way to the internet.

### CoreDNS and how a pod finds a Service

**CoreDNS** is the cluster's DNS server. It runs as one pod in `kube-system` on `hl-node1` (`10.42.0.7`), behind the Service `kube-dns` with the fixed ClusterIP `10.43.0.10` **(live)**. The kubelet writes that address into every pod's `/etc/resolv.conf`.

The cluster's own names have the form `<service>.<namespace>.svc.cluster.local`. `hello.hello.svc.cluster.local` is the Service `hello` in the namespace `hello`, and CoreDNS answers it from the Kubernetes API (`10.43.145.182` **(live)**).

A pod in the `hello` namespace has roughly this `/etc/resolv.conf` **(expected from Kubernetes defaults; not read from a pod, since `exec` isn't available to the read-only identity)**:

```text
search hello.svc.cluster.local svc.cluster.local cluster.local home.arpa
nameserver 10.43.0.10
options ndots:5
```

- **`nameserver`**: CoreDNS.
- **`search`**: suffixes tried in order for names that don't look "complete". The last, `home.arpa`, is copied from the node's own resolver settings.
- **`ndots:5`**: a name with fewer than 5 dots is treated as relative, so the search suffixes are tried **first**.

So the short name `hello` from inside the namespace works: the resolver tries `hello.hello.svc.cluster.local` first and gets an answer. `hello.other-namespace` also works, because the second suffix completes it. The price of `ndots:5` is that an outside name such as `github.com` (1 dot) is tried against all four search suffixes before the real lookup, producing several useless queries. A trailing dot (`github.com.`) skips the search list.

What happens with the full name `hello.hello.svc.cluster.local` (4 dots, still below 5):

1. `hello.hello.svc.cluster.local.hello.svc.cluster.local`: `NXDOMAIN` (does not exist).
2. `...svc.cluster.local.svc.cluster.local`: `NXDOMAIN`.
3. `...cluster.local.cluster.local`: `NXDOMAIN`.
4. `...home.arpa`: CoreDNS doesn't own it, forwards it to the router, `NXDOMAIN`.
5. `hello.hello.svc.cluster.local` as given: **answer `10.43.145.182`**.

The Corefile k3s generates **(live)** is worth knowing, because it is where local DNS will hook in:

```text
.:53 {
    kubernetes cluster.local in-addr.arpa ip6.arpa { pods insecure; fallthrough in-addr.arpa ip6.arpa }
    hosts /etc/coredns/NodeHosts { ttl 60; reload 15s; fallthrough }   # hl-node1 and hl-node2 by name
    cache 30
    loop
    import /etc/coredns/custom/*.override
    forward . /etc/resolv.conf       # everything else: the node's resolver, i.e. the router
}
import /etc/coredns/custom/*.server
```

- `kubernetes` answers `*.cluster.local`.
- `hosts` lists the node names, so pods can resolve `hl-node1`.
- `forward . /etc/resolv.conf` sends other names to whatever the node uses, here the router. The CoreDNS pod has `dnsPolicy: Default` **(live)**, which means "use the node's resolver, not the cluster's", otherwise it would loop to itself.
- `import /etc/coredns/custom/*.server` is k3s's hook for extra zones. A `coredns-custom` ConfigMap can add one, which is how a lab DNS zone could be added without editing the managed file.

CoreDNS runs **one replica** on `hl-node1`, so if that node goes down, in-cluster name resolution goes with it.

### How the API server is reached

The API server (`kube-apiserver`, inside the `k3s server` process on `hl-node1`) listens on **`192.168.1.11:6443`** over HTTPS. Everyone reaches it there:

| Client | How |
| --- | --- |
| **kubectl on the Mac** (the owner's `klab`) | Kubeconfig `server: https://192.168.1.11:6443` with an admin client certificate. |
| **Claude's identity** | Its own kubeconfig, same address, authenticating as a ServiceAccount with a bearer token instead of a certificate. The API server only grants it read access and no Secrets ([ADR-0012](decisions/0012-claude-readonly-cluster-identity.md)). |
| **`hl-node2` (the agent)** | `server: https://192.168.1.11:6443` in [`agent-config.yaml`](../bootstrap/k3s/agent-config.yaml), authenticated with the join token. k3s agents also run a small local load balancer, so the kubelet talks to a local port that forwards to the server(s) (from k3s docs, not checked). That is why adding servers in Phase 8 needs no change on the agent side. |
| **Pods** | Every namespace has the Service `kubernetes` at `10.43.0.1:443`. Its endpoint is `192.168.1.11:6443` **(live)**, so a pod's call to `https://kubernetes.default.svc` is rewritten to the node address. Argo CD's controller on `hl-node2` does exactly this. |

The API server's certificate is only valid for names it was told about, in `tls-san` in [`server-config.yaml`](../bootstrap/k3s/server-config.yaml): `192.168.1.11`, `hl-node1` and `hl-node1.home.arpa`. Connecting by any other name or IP (like a future VIP) fails TLS verification, so Phase 8 must add the VIP there first.

### What k3s disables and why

[`server-config.yaml`](../bootstrap/k3s/server-config.yaml) disables two bundled components ([ADR-0003](decisions/0003-disable-bundled-lb-and-ingress.md)), and the node annotation `--disable servicelb --disable traefik` confirms it **(live)**:

- **servicelb** (also called Klipper): k3s's built-in answer to `type: LoadBalancer`. It starts a small pod on nodes that binds the Service's port on the **node's own IP**. It works out of the box but gives a LoadBalancer Service a node address (`192.168.1.11`), not an address of its own, so two Services can't both use port 80, and it conflicts with MetalLB.
- **Traefik**: k3s's bundled ingress controller. It is upgraded by k3s on its own schedule and configured outside Git. We install a pinned version through GitOps instead ([runbook 07](runbooks/07-traefik.md), [section 8](#8-traefik-and-the-gateway-api)).

k3s also installs the **Gateway API** CRDs (the newer successor to Ingress, v1.7.0) at startup **(live)**. Our Traefik routes with them ([ADR-0013](decisions/0013-gateway-api-for-routing.md)).

---

## 6. Kubernetes Services in depth

### Why Services exist

Pods are disposable: they are replaced when you roll out a change, when a node fails, and when you scale, and each new pod gets a new IP. Clients need a stable target. A **Service** is a stable name and virtual IP that always points at *the current set of healthy pods*.

### The three layers: ClusterIP, NodePort, LoadBalancer

The three Service types build on each other. Each one *includes* the one before it.

```text
LoadBalancer   = NodePort   + an external address (from MetalLB here)
NodePort       = ClusterIP  + a port opened on every node
ClusterIP      = a virtual IP inside the cluster (the base)
```

On 2026-12-20, `hello` was a `LoadBalancer`, so it had all three **(live then)**. Today only Traefik's Service is a `LoadBalancer` (`.30`, NodePorts `30463` and `30877`), and `hello` keeps just its ClusterIP:

| Layer | Value | Reachable from |
| --- | --- | --- |
| ClusterIP | `10.43.145.182`, port `80` | Pods in the cluster (and the nodes) only |
| NodePort (2026-12-20) | `30879` on every node's IP: `192.168.1.11:30879`, `192.168.1.12:30879` | Anything on the LAN |
| LoadBalancer IP (2026-12-20) | `192.168.1.49`, port `80` | Anything on the LAN |

All three led to the same pods. The Service manifest as it was on 2026-12-20, before runbook 07 made [`apps/hello/service-hello.yaml`](../apps/hello/service-hello.yaml) a `ClusterIP`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: hello
  namespace: hello
  labels:
    app.kubernetes.io/name: hello
  annotations:
    metallb.io/loadBalancerIPs: 192.168.1.49   # pins the IP (see MetalLB section)
spec:
  type: LoadBalancer
  selector:
    app.kubernetes.io/name: hello               # which pods belong to it
  ports:
    - name: http
      port: 80            # the Service's own port (ClusterIP:80, LoadBalancer IP:80)
      targetPort: http    # the pod's port, by name
```

The API server fills in the rest. This is the live Service on 2026-12-20 with what it added **(live then)**:

```yaml
spec:
  type: LoadBalancer
  clusterIP: 10.43.145.182
  clusterIPs: [10.43.145.182]
  ports:
    - name: http
      port: 80
      protocol: TCP
      targetPort: http
      nodePort: 30879                # picked from 30000-32767
  selector:
    app.kubernetes.io/name: hello
  externalTrafficPolicy: Cluster     # defaults, explained below
  internalTrafficPolicy: Cluster
  sessionAffinity: None
  allocateLoadBalancerNodePorts: true
  ipFamilies: [IPv4]
  ipFamilyPolicy: SingleStack
status:
  loadBalancer:
    ingress:
      - ip: 192.168.1.49             # written by the MetalLB controller
        ipMode: VIP
```

(Also added by MetalLB, in `metadata.annotations`: `metallb.io/ip-allocated-from-pool: lab`.)

### Selectors, labels and EndpointSlices

- **Labels** are key/value tags on objects. The pods get `app.kubernetes.io/name: hello` from the Deployment's pod template.
- A **selector** is a query on labels. The Service's `selector` picks every pod with that label in the Service's namespace. A typo in the selector means no pods match and the Service exists but leads nowhere, the most common Service mistake.
- An **EndpointSlice** is the list of addresses a Service currently points at. A controller keeps it up to date from the selector, and `kube-proxy` reads it. `hello` has one slice listing three pods **(live)**:

```text
# on workstation: kubectl -n hello get endpointslices
NAME          ADDRESSTYPE   PORTS   ENDPOINTS
hello-tvpvr   IPv4          80      10.42.1.11,10.42.0.12,10.42.0.13
```

Two of the three pods are on `hl-node1` (`10.42.0.12`, `.13`) and one on `hl-node2` (`10.42.1.11`) **(live)**. That detail matters for every walkthrough below.

Older material talks about *Endpoints* objects; EndpointSlices replace them and scale better (many small objects instead of one huge one). A Service without a selector gets no slices automatically, and you can write them yourself to point a Service at something outside the cluster.

### port, targetPort and nodePort

| Field | Meaning | `hello` |
| --- | --- | --- |
| `port` | The port **on the Service** (the ClusterIP and LoadBalancer IP) | `80` |
| `targetPort` | The port **on the pod** to forward to. A number, or the **name** of a container port. | `http` (which the Deployment defines as container port `80`) |
| `nodePort` | The port opened **on every node** (type `NodePort` or `LoadBalancer`). Range `30000-32767`; auto-picked if omitted. | `30879` |

Using a **named** `targetPort` is better than a number: the pod can change its port number later and the Service doesn't need to know. Here both name the same thing: the Deployment declares `ports: [{name: http, containerPort: 80}]`, and the Service says `targetPort: http`.

### Readiness probes: which pods receive traffic

A pod only appears in the EndpointSlice **as ready** if its **readiness probe** passes. The `hello` Deployment has one **(repo)**:

```yaml
readinessProbe:
  httpGet: {path: /, port: http}   # the kubelet sends GET / to the pod's port every 10 s (the default)
```

The kubelet on each node runs the probe. nginx's own access log shows those probes, arriving from the node's `cni0` address (`10.42.0.1` on `hl-node1`, `10.42.1.1` on `hl-node2`) with the user agent `kube-probe` **(live)**. When a probe fails, the pod is marked not ready, the EndpointSlice controller removes it, and `kube-proxy` stops sending traffic to it within moments. The pod keeps running (unlike a failing *liveness* probe, which restarts the container). This is how a rolling update avoids sending requests to a pod that is still starting.

The catch: this depends on the control plane noticing. A pod on a node that is *down* can't report anything, so it stays "ready" until Kubernetes marks the node `NotReady` (about 40 s). That is the heart of the failover timeline in [section 7](#failover-timeline).

### ExternalName and headless Services, briefly

**ExternalName** is a DNS alias and nothing else. There is no ClusterIP and no proxying:

```yaml
apiVersion: v1
kind: Service
metadata: {name: nas, namespace: backups}
spec:
  type: ExternalName
  externalName: nas.home.arpa     # CoreDNS answers a CNAME for nas.backups.svc.cluster.local
```

Useful for giving a stable in-cluster name to something outside, for example a NAS or an external database.

A **headless Service** has `clusterIP: None`. It gets no virtual IP and no kube-proxy rules: DNS returns the **pod IPs directly**, one record each. Use it for StatefulSets where clients must address individual pods (databases, clustering). Argo CD's `argocd-application-controller` Service is one **(live: `CLUSTER-IP None`)**.

### externalTrafficPolicy: Cluster vs Local

`externalTrafficPolicy` decides how traffic entering from **outside the cluster** (the LoadBalancer IP and the NodePort) is routed. `hello` used the default, `Cluster`, while it had a LoadBalancer IP. Traefik uses `Local`.

| | `Cluster` (default, `hello` until 2026-12-21) | `Local` (Traefik) |
| --- | --- | --- |
| Where traffic may go | Any ready pod, on any node | Only ready pods **on the node that received it** |
| Extra hop | Yes: the receiving node may forward to a pod on another node | No |
| Client source IP | **Lost**: replaced by the node's address (SNAT) | **Preserved**: the pod sees the real client IP |
| Load spread | Even across all pods (at the cost of the hop) | Uneven: depends on pods per node, and in L2 mode the announcing node gets everything |
| A node with no local pod | Still forwards | Drops (or, with MetalLB, doesn't announce from it) |

Why the source is lost under `Cluster`: the receiving node must send the **reply** back through itself so it can undo the destination rewrite. If it forwarded a packet to a pod on the other node with the Mac's address as source, the pod would reply directly to the Mac with a source of `10.42.1.11`, which the Mac didn't ask, and would drop. So the node also rewrites the source to its own address (SNAT/masquerade), and nginx sees the node as the client rather than the Mac.

`Local` for a LoadBalancer service also allocates a `healthCheckNodePort`: `kube-proxy` serves an HTTP endpoint there, saying "this node has local ready pods or not". Cloud load balancers probe it. **MetalLB's Layer 2 mode doesn't use it**: the speakers read the EndpointSlices themselves and only announce an address from a node that has a ready local pod.

When to use `Local`: when the application needs the real client IP (logging, allow-lists) and can live with the unevenness. Traefik uses it: its access log shows each device's real LAN address, and there's no hop. Its Service got `healthCheckNodePort` `32121` **(live)**, unused by MetalLB as described. Two Traefik pods, one per node, make sure either node can announce `.30` ([section 8](#8-traefik-and-the-gateway-api)).

### internalTrafficPolicy, sessionAffinity and loadBalancerClass

- **`internalTrafficPolicy`** is the same idea for traffic from **inside** the cluster to the ClusterIP. `Cluster` (default) uses any pod; `Local` uses only pods on the same node as the caller and fails if there are none. Useful for per-node agents (like a log collector), not for `hello`.
- **`sessionAffinity: ClientIP`** sends the same client IP to the same pod (for a timeout, 3 hours by default), instead of a random pod per connection. `hello` uses `None`. Under `externalTrafficPolicy: Cluster` the "client IP" a pod's node sees may be the SNATed node address, which weakens affinity.
- **`loadBalancerClass`** says *which* load balancer implementation should handle a `type: LoadBalancer` Service. It is unset on `hello`, and MetalLB by default handles only Services without a class. It matters once two implementations coexist: a Service with a class is ignored by MetalLB unless MetalLB is configured for that class. Nothing here needs it.

### Pinning an IP: the annotation, not loadBalancerIP

There are two ways to ask for a specific address, and one is deprecated:

```yaml
# Preferred, used here (MetalLB-specific, can list several IPs, comma-separated):
metadata:
  annotations:
    metallb.io/loadBalancerIPs: 192.168.1.49

# Deprecated in Kubernetes (since 1.24), still seen in old guides:
spec:
  loadBalancerIP: 192.168.1.49
```

`spec.loadBalancerIP` was never well defined (it is cloud-specific and can't express dual-stack), so Kubernetes deprecated it and MetalLB uses its own annotation. This lab uses the annotation everywhere, and the pool is set to `autoAssign: false`, so nothing gets an address unless it names one ([section 7](#our-exact-configuration-and-why)).

### How kube-proxy implements a Service

`kube-proxy` is not in the data path in the sense of a proxy process. In the iptables mode it only **programs rules**; the kernel then rewrites packets with no further involvement. It runs on every node (inside the k3s process) and:

1. Watches Services and EndpointSlices through the API server.
2. Writes **iptables NAT rules** so that traffic to a Service address is rewritten (**DNAT**, Destination NAT) to one of the pod IPs.
3. Rewrites rules within about a second of a change.

The chains, in simplified form (real names carry a hash, like `KUBE-SVC-XXXXXXXXXXXXXXXX`). The rules for `hello`:

```text
# nat table, abbreviated; `sudo iptables-save -t nat` shows the real ones
-A KUBE-SERVICES -d 10.43.145.182/32 -p tcp --dport 80    -j KUBE-SVC-HELLO     # ClusterIP
-A KUBE-SERVICES -d 192.168.1.49/32  -p tcp --dport 80    -j KUBE-EXT-HELLO     # LoadBalancer IP
-A KUBE-NODEPORTS                    -p tcp --dport 30879 -j KUBE-EXT-HELLO     # NodePort

-A KUBE-EXT-HELLO -j KUBE-MARK-MASQ        # (externalTrafficPolicy: Cluster) remember: SNAT this packet later
-A KUBE-EXT-HELLO -j KUBE-SVC-HELLO

# Random load balancing across the three endpoints:
-A KUBE-SVC-HELLO -m statistic --mode random --probability 0.33333 -j KUBE-SEP-1
-A KUBE-SVC-HELLO -m statistic --mode random --probability 0.50000 -j KUBE-SEP-2
-A KUBE-SVC-HELLO                                                  -j KUBE-SEP-3

-A KUBE-SEP-1 -p tcp -j DNAT --to-destination 10.42.1.11:80
-A KUBE-SEP-2 -p tcp -j DNAT --to-destination 10.42.0.12:80
-A KUBE-SEP-3 -p tcp -j DNAT --to-destination 10.42.0.13:80

# In POSTROUTING: packets marked above get masqueraded (SNAT) to the outgoing interface's address
-A KUBE-POSTROUTING -m mark --mark 0x4000/0x4000 -j MASQUERADE
```

Things to take from it:

- The probabilities (1/3, then 1/2 of the remainder, then the rest) give each pod an equal share of **new connections**. This is random, not round-robin, and not aware of load.
- Once a connection exists, the kernel's **conntrack** table remembers which pod it was sent to, so all its packets stick to that pod and replies are rewritten back automatically.
- The LoadBalancer IP `192.168.1.49` is **never assigned to an interface** on any node. The rule matches packets *arriving* for that destination. DNAT happens in `PREROUTING`, before the kernel decides whether a packet is "for me" or "to forward", and that's why it works.
- Because only TCP port 80 is rewritten, **ping to `.49` typically gets no reply**, even though the Service works. Ping isn't a bug indicator here.
- The same rules exist on **every** node, so any node would handle traffic for `.49` correctly. MetalLB decides which node *receives* it.

### Full packet walk: Mac to 192.168.1.49 and back

Recorded on 2026-12-20, with `hello` as a `LoadBalancer` under `externalTrafficPolicy: Cluster`; the walk through Traefik is in [section 8](#8-traefik-and-the-gateway-api). The scenario: the Mac runs `curl http://192.168.1.49/`. `hl-node1` is the announcer. The chosen pod is the one on `hl-node2` (`10.42.1.11`), the more interesting case; with 2 of 3 pods on `hl-node1`, two in three requests will take the shorter local path **(live pod placement)**.

```mermaid
sequenceDiagram
  autonumber
  participant Mac as Mac 192.168.1.102
  participant N1 as hl-node1 192.168.1.11<br/>(announces .49)
  participant N2 as hl-node2 192.168.1.12
  participant Pod as hello pod 10.42.1.11
  Mac->>N1: ARP request: who has 192.168.1.49? (broadcast)
  N1-->>Mac: ARP reply: .49 is at hl-node1's MAC
  Mac->>N1: TCP SYN to 192.168.1.49:80 (frame to hl-node1's MAC)
  Note over N1: PREROUTING: conntrack, KUBE-EXT-HELLO marks for SNAT,<br/>KUBE-SVC picks pod 10.42.1.11, DNAT to 10.42.1.11:80
  Note over N1: Route: 10.42.1.0/24 via flannel.1<br/>POSTROUTING: SNAT source to hl-node1's flannel address
  N1->>N2: VXLAN over UDP 8472 (192.168.1.11 to 192.168.1.12)
  N2->>Pod: inner packet: src hl-node1 tunnel address, dst 10.42.1.11:80
  Pod-->>N2: SYN-ACK to hl-node1's tunnel address
  N2-->>N1: VXLAN back over UDP 8472
  Note over N1: conntrack reverses both rewrites:<br/>source becomes 192.168.1.49 again, destination the Mac
  N1-->>Mac: SYN-ACK from 192.168.1.49:80
  Mac->>N1: ACK, then HTTP GET / on the same connection
```

In words:

1. **ARP (steps 1 and 2).** The Mac needs the MAC for `.49`. `hl-node1`'s MetalLB speaker answers with `hl-node1`'s own MAC (see [section 3](#arp-with-a-worked-example)). Without a MetalLB speaker, nobody would answer and the connection would never start.
2. **Arrival (step 3).** The frame is addressed to `hl-node1`'s MAC, so the node accepts it. The IP header says destination `192.168.1.49`, which is not one of the node's addresses.
3. **DNAT (first note in the diagram).** In `PREROUTING`, the `KUBE-SERVICES` rule matches `192.168.1.49:80`, `KUBE-EXT-HELLO` marks the packet for later SNAT, `KUBE-SVC-HELLO` picks an endpoint at random, and the destination becomes `10.42.1.11:80`. Conntrack records both before and after.
4. **Routing (same note).** The kernel now routes the packet as if it had always been for `10.42.1.11`: the route says via `flannel.1`.
5. **SNAT (second note).** In `POSTROUTING` the mark triggers `MASQUERADE`: the source (the Mac) is replaced with the address of the outgoing interface. For the tunnel, that is `hl-node1`'s flannel address, not the Mac's, so the pod's reply must come back through `hl-node1`.
6. **Tunnel (steps 4 and 5).** As in [section 5](#a-packet-walk-pod-on-hl-node1-to-pod-on-hl-node2): VXLAN to `hl-node2` and into the pod.
7. **Return (steps 6 to 9).** The pod replies to the address it saw, the tunnel address of `hl-node1`. `hl-node1`'s conntrack entry recognises the reply, undoes both rewrites (source back to `192.168.1.49`, destination back to the Mac) and sends it out of its Ethernet port to the Mac's MAC.
8. The Mac sees a clean conversation with `192.168.1.49` and never learns that a pod on another node answered. The nginx log shows the node, not the Mac, as the client.

If the chosen pod is local (`10.42.0.12` or `.13`), steps 5 to 6 simply don't happen: DNAT, route via `cni0`, SNAT to `cni0`'s address (`10.42.0.1`), the veth into the pod, and the same reversal on the way back.

---

## 7. MetalLB in depth

### The problem it solves

A `type: LoadBalancer` Service says "give me an external address". On a cloud (AWS, GCP, Azure) a cloud controller does it: it creates a managed load balancer with a public or VPC address and writes it back into the Service. On bare metal nothing answers that request, and the Service stays `<pending>` forever.

Options on bare metal:

| Option | How it works | Why (not) here |
| --- | --- | --- |
| **servicelb** (k3s) | A tiny pod per node binds the port on the node's own IP | Uses node IPs, one Service per port per node, no separate address. **Disabled** ([ADR-0003](decisions/0003-disable-bundled-lb-and-ingress.md)) |
| **NodePort** | Use `192.168.1.11:30879` directly | Ugly high ports, and clients hard-code a node |
| **MetalLB** | Gives each Service its own LAN address from a pool and announces it on the network | **Chosen.** Real addresses, any port, works with plain home hardware |
| kube-vip | Similar; mostly for the API VIP | Planned for Phase 8, for the API server |
| Cloud LB | Not applicable | |

MetalLB does two jobs: **address allocation** (pick an IP for the Service) and **announcement** (make the LAN send that IP's traffic to a node). It does not forward traffic itself. After a packet reaches a node, `kube-proxy` takes over.

### Controller and speaker

```mermaid
flowchart TB
  api["Kubernetes API server<br/>Services, EndpointSlices, MetalLB CRDs"]
  subgraph ml["Namespace metallb-system"]
    direction TB
    ctrl["metallb-controller (Deployment, 1 pod)<br/>allocates IPs, validating webhook :9443"]
    subgraph spk["metallb-speaker (DaemonSet, one pod per node, hostNetwork)"]
      direction LR
      s1["speaker on hl-node1<br/>(announcing .49)"]
      s2["speaker on hl-node2"]
    end
  end
  lan["Home LAN: Mac, phones, router"]
  api <--> ctrl
  api --> s1
  api --> s2
  s1 <-->|"memberlist gossip, 7946 TCP+UDP"| s2
  s1 -->|"ARP replies and gratuitous ARP"| lan
```

| Component | Kind | Runs on | Job |
| --- | --- | --- | --- |
| **controller** | Deployment, one replica **(live: on `hl-node1`)** | Anywhere | Watches Services of type `LoadBalancer`, picks an address from a matching pool, writes it to `status.loadBalancer.ingress` and the annotation `metallb.io/ip-allocated-from-pool`. Also serves the **validating webhook** and creates the memberlist secret. |
| **speaker** | DaemonSet, one pod per node **(live: 2 of 2)** | Every node | Decides whether *this node* announces a given Service IP, and if so, answers ARP for it. Talks to the other speakers with memberlist. |

The controller never touches the network; the speakers never allocate. If the controller is down, existing addresses keep working (the speakers announce from cached state), and new Services just don't get addresses until it is back.

**The speaker pod is special**, in ways that determine our Pod Security labels:

- **`hostNetwork: true`**: it uses the node's real network stack, not a pod network. It needs this to see and use the node's Ethernet interface for ARP, and so its memberlist port binds to the node's IP. That is why `kubectl get pods -o wide` shows speaker IPs `192.168.1.11` and `.12` instead of `10.42.x.x` **(live)**.
- **`NET_RAW` capability** (and everything else dropped, root filesystem read-only, no privilege escalation) **(live)**: to send and receive raw ARP frames it needs a raw socket (`AF_PACKET`), which requires `NET_RAW`.
- **`hostPort`s** `7946` (TCP and UDP, memberlist) and `9120` (metrics) **(live)**.
- A **health probe port** `17472`, bound to `127.0.0.1`, used by its own liveness and readiness probes **(live)**.

### The CRDs

A **CRD** (CustomResourceDefinition) adds a new object type to the Kubernetes API. MetalLB installs these (all in `metallb.io`) **(live)**:

| Object | Purpose | Used here? |
| --- | --- | --- |
| **IPAddressPool** | A named set of addresses MetalLB may hand out, with options such as `autoAssign` | Yes: pool `lab`, `192.168.1.30-192.168.1.49` |
| **L2Advertisement** | "Announce these pools using Layer 2 (ARP/NDP)". Can limit to some nodes or interfaces | Yes: `lab`, for the pool `lab` |
| **ServiceL2Status** | Written by the speaker: which node currently announces which Service | Yes, read-only for us |
| **BGPPeer**, **BGPAdvertisement**, **BFDProfile**, **Community** | BGP mode configuration | No (not possible, see below) |
| **ServiceBGPStatus**, **ConfigurationState** | Status objects | Exist; unused / internal |

Our two configuration objects live in [`infrastructure/metallb/config/`](../infrastructure/metallb/config/) **(repo, and live)**:

```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: lab, namespace: metallb-system}
spec:
  addresses: ["192.168.1.30-192.168.1.49"]
  autoAssign: false              # pinned addresses only
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: lab, namespace: metallb-system}
spec:
  ipAddressPools: ["lab"]        # announce the pool lab with ARP
```

The current state of announcements is readable **(live, 2026-12-20)**:

```text
# on workstation: kubectl -n metallb-system get servicel2statuses
NAME              ALLOCATED NODE   SERVICE NAME   SERVICE NAMESPACE
l2-jhh9w          hl-node1         hello          hello
```

The **validating webhook** is an admission check: when you create or change a MetalLB object, the API server first calls MetalLB's controller (the Service `metallb-webhook-service`, `10.43.60.52:443`, to pod port `9443` **(live)**) which can reject it, for example for an invalid address range or conflicting pools. Mistakes surface at `kubectl apply`, instead of as silence later. The webhook also explains a startup problem: while the controller isn't running, any attempt to create a pool fails with `failed calling webhook`, which is why the config is a separate Application in a later sync wave with retries.

### Layer 2 mode step by step

**How a Service gets announced:**

1. You create a Service with `type: LoadBalancer` and the annotation `metallb.io/loadBalancerIPs: 192.168.1.49`.
2. The **controller** sees it, finds a pool containing `.49` (the pool `lab`; pinned IPs work even with `autoAssign: false`) and writes the address to the Service status. A Kubernetes event `IPAllocated: Assigned IP ["192.168.1.49"]` appears **(live)**.
3. Every **speaker** sees the Service now has an IP and an L2Advertisement covers it.
4. The speakers decide **which one node** announces it ([below](#how-the-announcing-node-is-chosen)). One does, and logs `service has IP, announcing` **(live)**, and an event `nodeAssigned: announcing from node "hl-node1" with protocol "layer2"` appears **(live)**. The speaker writes a `ServiceL2Status` object.
5. That speaker answers every ARP request for `192.168.1.49` with its **node's** MAC address, and sends a gratuitous ARP once so devices update stale caches.
6. Devices send traffic for `.49` to that node. `kube-proxy` already has the DNAT rules for `.49` on every node, from the Service ([section 6](#how-kube-proxy-implements-a-service)), and forwards to a pod.

MetalLB adds no address to any interface and does not change routes. The *only* thing that makes the LAN believe `.49` exists is the ARP answers.

**Memberlist** is how speakers know about each other. It is a gossip library: each speaker periodically contacts others and shares "who is alive". It uses port **7946**, TCP and UDP, on the node IPs (`hostNetwork`). The speakers find each other through the Kubernetes API (they list pods with the label `app.kubernetes.io/component=speaker`), and the gossip is encrypted with a shared key from the secret `metallb-memberlist`, created by the controller. (We don't read that secret; the read-only identity can't.) If a speaker stops responding, the others mark it dead within seconds and take over its Services. One odd thing visible at install: both speakers logged a `FailedMount ... secret "metallb-memberlist" not found` event **(live)**, because the controller creates that secret a moment after the speakers are scheduled. The kubelet retried and the pods started normally. It is harmless.

#### How the announcing node is chosen

There is **no election with votes**. Each speaker looks at the same inputs (the list of live speakers from memberlist, and, for `externalTrafficPolicy: Local`, which nodes have a ready pod) and picks the winner by a deterministic hash of the node name and the Service IP. All speakers compute the same answer, so exactly one claims it. A different Service IP can hash to a different node, which spreads *multiple* addresses over the nodes, while a single address is always on one node. This was designed so no extra coordination traffic is needed, and a speaker dying just changes the inputs.

*(This is how MetalLB's design is documented; the source wasn't read for this guide. What you can observe is the result: `servicel2statuses` names the node.)*

#### Why only one node announces

ARP has no concept of "several owners". If both nodes answered, the Mac would get two replies with two MACs, and flip between them as each arrives (and a switch could see the same IP on two ports). Packets would then arrive at random at either node, caches would be inconsistent, and TCP connections could break mid-stream when the mapping flips. So exactly one speaker owns each IP.

### Failover timeline

If the announcing node dies, **two independent things** have to recover, and they run on different clocks. This is the 40 to 50 second effect from [runbook 06](runbooks/06-metallb.md#5-see-which-node-answers-and-test-failover).

```mermaid
sequenceDiagram
  participant Mac
  participant A as Announcer node (dies)
  participant B as Other node
  participant CP as Control plane (API server, controllers)
  Note over A: t = 0 s: power lost or reboot starts
  Mac->>A: requests for .49 still go to the old MAC: lost
  B->>B: memberlist: the other speaker stopped answering
  Note over B: t = a few seconds: B's speaker computes that it now owns .49
  B->>Mac: gratuitous ARP: .49 is at B's MAC
  Mac->>B: requests now arrive at B
  Note over B: But B's kube-proxy still lists the dead node's pods as ready.<br/>Connections that DNAT to them hang.
  Note over CP: t = about 40 s: node marked NotReady
  CP->>CP: its pods marked not ready, EndpointSlices updated
  CP->>B: kube-proxy removes the dead pods from the rules
  Note over Mac,B: t = about 40 to 50 s: every request succeeds again
```

1. **The address moves quickly** (seconds, not measured here). Memberlist notices the dead speaker, the survivor takes the address, and its gratuitous ARP refreshes the Mac's cache. If a device ignores gratuitous ARP, it keeps using the dead MAC until its own cache entry expires.
2. **The pods lag.** Until Kubernetes declares the node `NotReady`, which takes about 40 s (the node controller's default grace period for missed heartbeats), then marks its pods not ready, the EndpointSlice still lists the dead node's pods. `kube-proxy` on the survivor keeps DNAT-ing a share of *new* connections to them. They hang until they time out. This is why the runbook's loop shows a mix of `000` and `200` for up to a minute.

For `hello`, the share of broken connections depends on which node died. If `hl-node1` dies, **two of the three pods** are gone (`10.42.0.12`, `.13`), so about two in three new connections fail during the window. If `hl-node2` dies, one in three.

**What changes if the announcer is `hl-node1`**: it is also the k3s server. Its death takes out the API server, the controller manager that marks nodes and pods unready, and etcd. So nothing can mark the pods not ready or update the EndpointSlices, and the dead pods stay in the rules **until `hl-node1` is back**, not just for 40 s. The speaker on `hl-node2` should still take over `.49`, since it works from cached state and memberlist, though this is not tested here. And **the API server is unreachable the whole time**, so `klab`, Argo CD and anything that calls the API fail, while the pods already running on `hl-node2` keep serving. `hl-node1` was announcing `.49` on 2026-12-20, so this was the scenario then. Traefik's `.30` can be announced from either node (today `hl-node2` **(live)**), so it applies whenever `hl-node1` holds `.30`. Phase 8 (three servers) removes it.

### Limits of Layer 2 mode

- **One node carries all traffic per IP.** Its 1 GbE link and its CPU are the ceiling for that address. `kube-proxy` spreads it across pods afterwards, but the first hop is always the announcer. Fine for a homelab; it is also not "load balancing" in the sense that a BGP router offers.
- **Failover isn't instant** and depends on client ARP caches ([section 3](#arp-with-a-worked-example)).
- **Same LAN only.** Clients must be in the same broadcast domain as the nodes. This works at home, where everything is one segment. Guest Wi-Fi, a VPN, or "client isolation" on the access point can break it.
- **Not a health check.** MetalLB checks that nodes are alive (memberlist), not that the *application* works.
- **The announcing node sees everything** under `externalTrafficPolicy: Cluster`: clients get hidden behind SNAT.
- **Possible conflicts:** if another device on the LAN uses an address in the pool, two devices answer ARP for it. That is why [runbook 06 step 1](runbooks/06-metallb.md#1-check-the-pool-is-free) pings the range first.

### BGP mode, and why it isn't possible here

In **BGP mode** each speaker opens a BGP session (Border Gateway Protocol, the routing protocol of the internet) with a router and advertises "`192.168.1.49` is reachable via me". The router then holds several equal routes and spreads traffic over all nodes at once (ECMP, equal-cost multi-path). Failover is a router decision within seconds, and there is no single announcer.

It needs a router that speaks BGP and is configured to peer with the nodes. A provider's locked home router does neither, so BGP is ruled out. It would need a router the lab controls (a separate router behind the provider's, which [ADR-0009](decisions/0009-static-node-ips.md) considered and rejected for double-NAT and cost).

Consequently the Helm values switch off the BGP machinery. MetalLB's BGP speaker uses **FRR** (Free Range Routing, a routing daemon) either built into the speaker pod (`speaker.frr`) or as a separate **FRR-K8s** controller (`frrk8s`) that runs a router pod on every node. The chart's default turns FRR-K8s on, which would cost an extra pod and memory per node for features L2 never touches, so both are disabled:

```yaml
frrk8s:
  enabled: false
speaker:
  frr:
    enabled: false
```

The BGP CRDs still exist (they come with the chart), but there are no BGP pods **(live: only the controller and two speakers run)**.

### Our exact configuration and why

Chart `metallb` **0.16.2** (MetalLB v0.16.2), from `https://metallb.github.io/metallb`, installed by Argo CD ([`clusters/homelab/apps/metallb.yaml`](../clusters/homelab/apps/metallb.yaml)) **(repo, images confirmed live)**.

| Setting | Where | Why |
| --- | --- | --- |
| Version pinned: chart `0.16.2` | `metallb.yaml`, `targetRevision` | CLAUDE.md rule 5: pin versions. Upgrading is a commit. |
| `frrk8s.enabled: false`, `speaker.frr.enabled: false` | `values.yaml` | No BGP, so no routing daemons. Saves RAM on a 16 GB node. |
| `autoAssign: false` on pool `lab` | `ipaddresspool-lab.yaml` | Addresses are handed out only when a Service pins one with the annotation. `.30` was kept for Traefik this way, so no automatic pick could take it first. |
| Pinned IPs via `metallb.io/loadBalancerIPs` | Traefik's `service.annotations` in `infrastructure/traefik/values.yaml` (`hello`'s Service had one until 2026-12-21) | Predictable addresses that match the inventory and, later, DNS records. |
| Pool `.30-.49` | `ipaddresspool-lab.yaml` | Below `.100`, so it can't collide with DHCP, whichever way the router's range ends. 20 addresses is plenty for a two-node lab. |
| Namespace labels `pod-security.kubernetes.io/{enforce,audit,warn}: privileged` | `metallb.yaml`, `managedNamespaceMetadata` | See below. |
| Resource requests/limits: controller 10m/32Mi to 200m/128Mi, speaker 20m/48Mi to 200m/128Mi | `values.yaml` | CLAUDE.md rule 7: hardware limits are real. Requests reserve capacity for the scheduler; limits cap runaway use. |
| Sync waves `-10` (chart) and `-9` (config), `retry` on both | `metallb.yaml`, `metallb-config.yaml` | See below. |

**Why the namespace needs the `privileged` Pod Security level.** Kubernetes' **Pod Security Admission** checks pods against a policy level set by namespace labels. The `baseline` level forbids host networking, `hostPort`s and capabilities beyond a short allow list (`NET_RAW` isn't on it), and `restricted` is stricter still. The speaker needs all three, so `metallb-system` is labelled `privileged`, as MetalLB's install docs ask. The labels are set by Argo CD through `managedNamespaceMetadata`, so they are in Git and come back if someone removes them by hand. `enforce` blocks violations, `audit` records them and `warn` prints a warning to the user. The label applies to this one namespace only; no other namespace gets it.

**Why sync waves and retries.** Argo CD applies resources in **waves**, from low to high, and waits for each wave to be Healthy before starting the next (the Healthy check on child Applications is in [`infrastructure/argocd/values.yaml`](../infrastructure/argocd/values.yaml)):

| Wave | What | Why this order |
| --- | --- | --- |
| `-10` | `metallb`: chart (CRDs, controller, speakers, webhook) | Everything else needs these |
| `-9` | `metallb-config`: the pool and the advertisement | These objects don't exist as a type until the CRDs are installed, and the webhook must be running to validate them |
| `-8` | `traefik`: the chart, its Service and the shared Gateway | Its Service needs MetalLB's pool to get `.30` |
| `-6` | `cert-manager`: chart (CRDs, controller, webhook, cainjector) | Nothing before it needs certificates; External Secrets after it does |
| `-5` | `cert-manager-config`: the lab's CA and its issuers | Like MetalLB's config: needs the CRDs and a running webhook |
| `-4` | `external-secrets`: chart (CRDs, controller, webhook, cert-controller, Bitwarden's SDK server) and the SDK server's certificate | The certificate needs the lab's CA from `-5` |
| `-4` | `traefik-tls`: Traefik's wildcard certificate, the ListenerSet `lab-https` with the HTTPS listener, and the redirect to HTTPS | The certificate needs the lab's CA from `-5`. The HTTPS listener isn't in Traefik's own values (`-8`): a Gateway listener whose certificate doesn't exist yet makes Argo CD mark the Gateway Degraded, which would stall every later wave ([ADR-0017](decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md)) |
| `-3` | `external-secrets-config`: the Bitwarden store and the test secret | Needs the CRDs, a running webhook and the SDK server, and the hand-made token Secret |
| `-3` | `argocd-routes`: Argo CD's HTTPRoute, its server certificate, the BackendTLSPolicy and the CA ConfigMap | Its route attaches to the HTTPS listener from `-4`. It shares `-3` with the store, so it doesn't wait for the Bitwarden token on a rebuilt cluster |
| `-1` | `claude-readonly` | Read-only identity |
| `0` | `hello` | Its HTTPRoute attaches to Traefik's Gateway (`web`) and to the HTTPS listener from `-4`. While it had its own `.49`, it showed `Progressing` until MetalLB was working **(live events, 2026-12-20)** |

Even with waves, "Healthy" means the controller pod is Running, not that its webhook is ready to answer. The first sync can lose that race, and a failed automatic sync isn't retried for the same commit by default. So both MetalLB Applications, both cert-manager ones, both External Secrets ones, `traefik`, `traefik-tls` and `argocd-routes` (every Application except `claude-readonly` and `hello`) have `retry: {limit: 5, backoff: {duration: 10s, factor: 2, maxDuration: 3m}}`: retry after 10 s, 20 s, 40 s and so on, up to 3 minutes, five times.

### Useful inspection commands

For you, with `klab` (Claude uses plain `kubectl` with its own read-only identity):

```bash
# on workstation: who announces what, and what addresses exist
klab -n metallb-system get servicel2statuses
klab get svc -A | grep LoadBalancer
klab -n metallb-system get ipaddresspools,l2advertisements

# on workstation: the components
klab -n metallb-system get pods -o wide        # speakers show node IPs, not 10.42.x.x
klab -n metallb-system logs -l app.kubernetes.io/component=speaker --prefix --tail=30
klab -n metallb-system logs deploy/metallb-controller --tail=30

# on workstation: the Service side (Traefik's, the only LoadBalancer)
klab -n traefik describe svc traefik           # events: IPAllocated, nodeAssigned
klab -n traefik get endpointslices
klab get events -A --sort-by=.lastTimestamp | tail -20
```

```bash
# on hl-node1 (or hl-node2): the node side
ip neigh show 192.168.1.30                    # what this node believes about .30
sudo tcpdump -i any -n arp and host 192.168.1.30   # watch ARP questions and answers live
sudo iptables-save -t nat | grep -E '192\.168\.1\.30|30463|30877'   # the Service rules for Traefik
```

---

## 8. Traefik and the Gateway API

### The problem it solves

With MetalLB alone, every web app needs its own LAN address, and a client has to know which address is which app. An **ingress controller** turns that around: one address for everything, and the app is chosen by **name**. Browsers send the name they want in every request: in the HTTP `Host` header, and for HTTPS in the TLS handshake's **SNI** (Server Name Indication) field, before anything is encrypted. Traefik reads that name and forwards the request to the matching app.

So `.30` serves `hello.lab.home.arpa` and `argocd.lab.home.arpa` today, and every later app, and each app stays a plain `ClusterIP` Service that the LAN never sees directly.

### The objects

Routing is configured with the **Gateway API** ([ADR-0013](decisions/0013-gateway-api-for-routing.md)), whose CRDs come with k3s. It splits the job by role:

| Object | Who owns it | Here **(live)** |
| --- | --- | --- |
| **GatewayClass** | The controller: "I implement Gateways of this class" | `traefik`, controller `traefik.io/gateway-controller`, `ACCEPTED` `True` |
| **Gateway** | The platform: which ports and protocols are open, and which namespaces may attach routes | `traefik-gateway` in `traefik`, address `192.168.1.30`, the listener `web`; it accepts ListenerSets from its own namespace (`allowedListeners`) |
| **ListenerSet** | Adds listeners to a Gateway from a separate object, so another Application can own them | `lab-https` in `traefik`: the listener `https`, with the wildcard certificate `lab-wildcard-tls` ([ADR-0017](decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md)) |
| **HTTPRoute** | Each app, in its own namespace: "this hostname goes to this Service" | `hello` in `hello`: `hello.lab.home.arpa` to Service `hello` port 80, on `web` and `https`. `argocd-server` in `argocd`: `argocd.lab.home.arpa` to Service `argocd-server` port 443, on `https`. `https-redirect` in `traefik`: any other `*.lab.home.arpa` on `web` gets a `301` to HTTPS |
| **BackendTLSPolicy** | The app, for a Service that speaks TLS itself: "connect with TLS, and check the certificate like this" | `argocd-server` in `argocd`: TLS to the Service's `https` port, certificate checked against the ConfigMap `homelab-ca` for `argocd-server.argocd.svc.cluster.local` |

The two listeners, one from the Gateway and one from the ListenerSet **(live)**:

| Listener | Port in the pod | Port on the Service | Protocol | Routes allowed from |
| --- | --- | --- | --- | --- |
| `web` | `8000` | `80` (NodePort `30463`) | HTTP | All namespaces; 2 routes attached (`hello`, `https-redirect`) |
| `https` (ListenerSet `lab-https`) | `8443` | `443` (NodePort `30877`) | HTTPS, `Terminate`, hostname `*.lab.home.arpa` | All namespaces; 2 routes attached |

The chart runs Traefik as a non-root user on the unprivileged ports 8000 and 8443, which suits the namespace's `restricted` Pod Security level. The Service maps the usual 80 and 443 onto them, so clients never notice.

### Traefik's Service and MetalLB

Traefik's Service is a `LoadBalancer` on `192.168.1.30` (pinned with the MetalLB annotation in [`values.yaml`](../infrastructure/traefik/values.yaml)), with `externalTrafficPolicy: Local` **(live)**:

- A node only receives traffic for `.30` if it runs a ready Traefik pod: MetalLB's speakers announce `.30` only from such a node. Today that's `hl-node2` **(live: `servicel2statuses`)**.
- `kube-proxy` on the announcer sends the request to **its own** Traefik pod: no hop to the other node, and no SNAT, so Traefik sees the device's real LAN address. Its access log records it ([runbook 07 step 4](runbooks/07-traefik.md#4-see-the-request-in-traefiks-access-log)).
- Two replicas, spread one per node (`10.42.0.22` on `hl-node1`, `10.42.1.13` on `hl-node2` **(live)**), with a PodDisruptionBudget of `minAvailable: 1`. Either node can take over `.30` if the other goes down.

### Packet walk: Mac to hello by name

The scenario: the Mac runs `curl http://hello.lab.home.arpa/`, with `192.168.1.30 hello.lab.home.arpa` in its `/etc/hosts`.

```mermaid
sequenceDiagram
  autonumber
  participant Mac as Mac 192.168.1.x
  participant N2 as hl-node2 192.168.1.12<br/>(announces .30)
  participant T as Traefik pod 10.42.1.13
  participant H as hello pod
  Mac->>Mac: /etc/hosts: hello.lab.home.arpa is 192.168.1.30
  Mac->>N2: ARP for .30, then TCP SYN to 192.168.1.30:80
  Note over N2: PREROUTING: Local policy, so DNAT only to the local<br/>Traefik endpoint 10.42.1.13:8000. No SNAT mark
  N2->>T: via cni0, source still the Mac's address
  Note over T: HTTP request: Host hello.lab.home.arpa<br/>matches HTTPRoute hello on listener web
  T->>H: new connection to a hello pod IP from the EndpointSlice<br/>(local, or over VXLAN to hl-node1)
  H-->>T: 200 OK, nginx page
  T-->>Mac: 200 OK (conntrack reverses the DNAT: source 192.168.1.30:80)
```

In words:

1. **Name to address.** No DNS server knows the name yet, so the Mac's `/etc/hosts` answers. A phone has no such line, which is why phones need local DNS (Phase 4).
2. **ARP and arrival.** As in [section 6](#full-packet-walk-mac-to-192168149-and-back), but for `.30`, answered by `hl-node2`.
3. **DNAT to the local Traefik pod.** With `Local`, the iptables rules on `hl-node2` list only the Traefik pod on `hl-node2`, and don't mark the packet for SNAT. The pod receives the Mac's real address as the source.
4. **Routing by name.** Traefik terminates the TCP connection, reads the `Host` header and finds the HTTPRoute. A request for an unknown name, or for the bare IP, gets Traefik's own `404`.
5. **Second leg.** Traefik opens its own connection to one of `hello`'s pods (three endpoints: `10.42.1.11` on `hl-node2`, `10.42.0.16` and `.17` on `hl-node1` **(live)**). By default Traefik picks a pod IP from the EndpointSlice itself instead of going through hello's ClusterIP **(Traefik's documented default)**. If the pod is on `hl-node1`, this leg crosses the VXLAN tunnel. nginx sees Traefik's pod IP as the client; Traefik passes the real one along in the `X-Forwarded-For` header.
6. **Return.** The reply goes back over the same two connections. On `hl-node2`, conntrack rewrites the source back to `192.168.1.30:80`.

The difference to the old `.49` walk: there are now **two TCP connections** (Mac to Traefik, Traefik to the pod), with an application in the middle that understands HTTP. That's what makes name-based routing, access logs, and later TLS certificates and middlewares possible.

### HTTPS: Traefik ends TLS, and re-encrypts to Argo CD

Since [runbook 13](runbooks/13-traefik-tls.md), Traefik ends TLS itself ([ADR-0017](decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md)):

1. The browser connects to `192.168.1.30:443` (Service port 443, pod port 8443) and starts a TLS handshake with the SNI `argocd.lab.home.arpa`.
2. Traefik answers with its wildcard certificate for `*.lab.home.arpa`, issued by the lab's CA `homelab internal CA`. The Mac trusts that CA (System keychain), so there's no warning. cert-manager renews the certificate every 90 days, and Traefik picks up the new one by itself.
3. Traefik decrypts the request, reads the `Host` header and finds the HTTPRoute `argocd-server`, like any HTTP app.
4. The BackendTLSPolicy for the Service `argocd-server` tells Traefik to connect with TLS. Traefik opens a **second** TLS connection to one of Argo CD's pods (Service port 443, pod port 8080 **(live)**), and checks Argo CD's certificate against the CA in the ConfigMap `homelab-ca`, for the name `argocd-server.argocd.svc.cluster.local`.
5. Argo CD presents its own certificate from the same CA (the Secret `argocd-server-tls`, from cert-manager). If the check fails, Traefik answers `500 Internal Server Error` and logs the reason, for example `certificate signed by unknown authority`.

So the connection is encrypted on both legs, and Traefik can see the HTTP in between: it logs URLs, and could route by path. Plain HTTP to any `*.lab.home.arpa` name gets a `301` to HTTPS; `hello` names its host exactly, which wins over the wildcard, so it answers on plain HTTP too. A name outside `*.lab.home.arpa` on 443 gets Traefik's own `TRAEFIK DEFAULT CERT`.

Argo CD reloads `argocd-server-tls` only because the Secret carries the label `app.kubernetes.io/part-of: argocd`: Argo CD watches only Secrets with that label for changes. Without it, Argo CD kept its self-signed certificate on 2026-12-28 ([journal](journal/2026-12-28-traefik-tls.md)).

### Useful inspection commands

For you, with `klab` (Claude uses plain `kubectl` with its own read-only identity, which can read all of these except Traefik's middlewares):

```bash
# on workstation: the routing objects and their status
klab get gatewayclass
klab -n traefik get gateway traefik-gateway -o jsonpath='{range .status.listeners[*]}{.name}: {.attachedRoutes} routes{"\n"}{end}'
klab -n traefik get listenerset lab-https -o jsonpath='{range .status.listeners[*]}{.name}: {.attachedRoutes} routes{"\n"}{end}'
klab get httproute,listenerset -A
klab -n argocd get backendtlspolicy argocd-server
klab -n hello describe httproute hello        # conditions: Accepted, ResolvedRefs

# on workstation: Traefik itself
klab -n traefik get pods -o wide               # one per node
klab -n traefik logs -l app.kubernetes.io/name=traefik --prefix --tail=5   # access log, real client IPs
curl -s -o /dev/null -w '%{http_code}\n' --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/
openssl s_client -connect 192.168.1.30:443 -servername argocd.lab.home.arpa </dev/null 2>/dev/null | openssl x509 -noout -text | grep -E 'Issuer:|DNS:'
```

---

## 9. How GitOps fits the network picture

Argo CD runs inside the cluster and keeps pulling from GitHub; nothing pushes into the cluster from outside. That keeps the network side simple: inbound connections only ever come from the home network (to the API server, and to Traefik's `.30`), and the only outbound one Argo CD needs is HTTPS.

```mermaid
flowchart LR
  mac["Mac"] -->|"git push (HTTPS or SSH to GitHub)"| gh[(GitHub, main)]
  subgraph cluster["Cluster"]
    repo["argocd-repo-server<br/>(hl-node2)"]
    ctrl["argocd-application-controller<br/>(hl-node2)"]
    api["API server 192.168.1.11:6443"]
    kp["kube-proxy on each node"]
    mlc["MetalLB controller"]
    spk["MetalLB speaker"]
    tr["Traefik (2 pods)"]
  end
  repo -->|"HTTPS :443, polls every 2 to 3 min,<br/>through node NAT and the router"| gh
  repo --> ctrl
  ctrl -->|"apply Services, HTTPRoutes"| api
  api -->|"watch"| mlc
  api -->|"watch"| kp
  api -->|"watch"| spk
  api -->|"watch Gateways, routes, EndpointSlices"| tr
  kp -->|"iptables DNAT rules"| ipt["iptables (every node)"]
  spk -->|"ARP replies for .30"| lan["Home LAN"]
  lan -->|"HTTP :80, TLS :443 to .30"| tr
```

- **Argo CD to GitHub.** The repo is public, so Argo CD needs no credentials. The `argocd-repo-server` pod (on `hl-node2` **(live)**) opens an HTTPS connection (`:443`) to `github.com`. The packet leaves the pod, is masqueraded to the node's IP, leaves via the router's NAT, and the reply returns the same way. DNS for `github.com` goes pod to CoreDNS to router. The poll interval is 120 s plus up to 60 s jitter (the `timeout.reconciliation` setting). Helm charts like MetalLB's come from `https://metallb.github.io/metallb` over the same path, and container images are pulled from registries (`docker.io`, `quay.io`) over HTTPS by containerd on each node.
- **The UI through Traefik.** Argo CD's Service is `ClusterIP` only (`argocd-server`, ports `80` and `443`, **(live)**). `https://argocd.lab.home.arpa` reaches it through Traefik, which ends TLS and re-encrypts to Argo CD ([section 8](#https-traefik-ends-tls-and-re-encrypts-to-argo-cd)), from any device on the home network, so the admin password is the only thing in front of it. The port-forward still works as a fallback: `klab -n argocd port-forward svc/argocd-server 8080:443` opens `https://localhost:8080` on the Mac and tunnels over the API server's connection (Mac to `192.168.1.11:6443`, API server to the kubelet on the pod's node, into the pod), opening nothing on the LAN.
- **From a commit to traffic, then and now.** When `hello` got `.49` (2026-12-20), a push changed the LAN: MetalLB assigned the address, `kube-proxy` on every node wrote rules for it, and a speaker started answering ARP. Adding an app behind Traefik changes nothing on the LAN side:
  1. `git push` puts the app's `ClusterIP` Service and its `HTTPRoute` on GitHub.
  2. Argo CD notices within about 3 minutes and applies both through the API server.
  3. `kube-proxy` writes rules for the new ClusterIP only, inside the cluster.
  4. Traefik sees the HTTPRoute, checks that the Gateway's listener allows its namespace, writes `Accepted` into the route's status, and starts routing the name.
  5. From then on, requests for the name to `.30` reach the app. `.30`, its ARP announcements and its iptables rules stay exactly as they were.

A manual change to a Service or route (for example `klab edit httproute hello -n hello`) is undone within seconds by Argo CD's self-heal, so the network config has a single source of truth: this repo.

---

## 10. Ports and protocols

Everything the lab depends on, and who uses it. Nothing here is exposed to the internet ([section 2](#nat-and-why-nothing-is-reachable-from-the-internet)). "Confirmed" means seen in the cluster; the others come from the repo or the k3s documentation.

| Port | Protocol | Where | Used by | Notes |
| --- | --- | --- | --- | --- |
| 22 | TCP | Both nodes | SSH from the Mac | Keys only, no root login |
| 6443 | TCP | `hl-node1` | Kubernetes API server (and the k3s supervisor): kubectl/`klab`, Claude's identity, the `hl-node2` agent, pods via `10.43.0.1:443` | Confirmed: endpoint of the `kubernetes` Service |
| 8472 | UDP | Both nodes | Flannel VXLAN: pod-to-pod traffic between nodes | Confirmed: backend `vxlan` in node annotations. Must be open between the nodes |
| 10250 | TCP | Both nodes | Kubelet API: the API server uses it for logs, port-forward and exec; metrics-server reads node metrics through it | Documented k3s port |
| 2379, 2380 | TCP | `hl-node1` | Embedded etcd: client and peer ports | Documented k3s ports; peers matter from Phase 8 |
| 7946 | TCP + UDP | Both nodes | MetalLB speakers: memberlist gossip | Confirmed: `hostPort` on the speaker |
| 9120 | TCP | Both nodes | MetalLB speaker metrics (`hostPort`). The controller also serves metrics on 9120 in its own pod | Confirmed |
| 17472 | TCP | `127.0.0.1` on each node | MetalLB speaker health probes | Confirmed, local only |
| 9443 | TCP | MetalLB controller pod | Validating webhook, reached through the Service `metallb-webhook-service` on port 443 | Confirmed |
| ARP | Layer 2 (not TCP/UDP) | The whole LAN | MetalLB announcing `.30` | `tcpdump ... arp` |
| 80 | TCP | `192.168.1.30` (LoadBalancer IP) | Traefik's `web` listener (pod port 8000): every HTTP app, by `Host` header | Confirmed |
| 443 | TCP | `192.168.1.30` (LoadBalancer IP) | Traefik's `https` listener from the ListenerSet `lab-https` (pod port 8443; the Service port is still named `websecure`): HTTPS for every `*.lab.home.arpa` app, ended by Traefik | Confirmed |
| 30000-32767 | TCP | Every node | NodePort range. Traefik uses **30463** (80) and **30877** (443) | Confirmed |
| 32121 | TCP | Every node | Traefik Service's `healthCheckNodePort` (from `externalTrafficPolicy: Local`); MetalLB doesn't use it | Confirmed |
| 53 | UDP + TCP | `10.43.0.10` (CoreDNS) | Name resolution for every pod. Metrics on 9153 | Confirmed |
| 443 | TCP | Outbound to the internet | Argo CD repo-server to `github.com`; Helm repos `metallb.github.io`, `traefik.github.io`, `charts.jetstack.io` and `charts.external-secrets.io`; image registries; Bitwarden's `api.bitwarden.com` and `identity.bitwarden.com` (from the SDK server) | Through the router's NAT |
| 80 / 443 | TCP | Argo CD `argocd-server` Service (ClusterIP) | The UI, forwarded to the pod's 8080. Reached through Traefik, which re-encrypts to it, or a local `8080` port-forward | Confirmed Service ports 80, 443 |
| 6379, 8081, 7000 | TCP | Argo CD pods, in-cluster | Redis, repo-server, ApplicationSet webhook | Cluster-internal only |

Firewalls: nothing in this lab filters traffic on the nodes besides the rules k3s adds (kube-proxy and the network policy controller). A node firewall is mentioned as a possible later decision in [ADR-0011](decisions/0011-ipv6-off-on-nodes.md); if it is ever added, it must allow `8472/udp`, `10250/tcp`, `6443/tcp`, `7946` and the NodePort range between the nodes, or the cluster breaks in confusing ways.

---

## 11. What changes next

Short version; each item gets its own runbook when it arrives ([plan](plan.md)). Traefik on `.30` is done ([section 8](#8-traefik-and-the-gateway-api)), cert-manager is installed too, with the lab's own CA ([runbook 10](runbooks/10-cert-manager.md)), External Secrets fetches secrets from Bitwarden ([runbook 11](runbooks/11-external-secrets.md)), and Traefik ends TLS itself ([runbook 13](runbooks/13-traefik-tls.md)).

- **Let's Encrypt (Phase 4, only with a domain).** A second issuer, so devices that don't trust the lab's CA get trusted HTTPS too.
- **Local DNS (Phase 4).** The router is locked, so a Pi-hole or AdGuard Home instance would hold records like `*.lab.home.arpa -> 192.168.1.30`. Its address must be handed out by DHCP (not possible on a locked router, so devices set it by hand) or used per device, and CoreDNS can forward that zone to it through the `coredns-custom` hook shown in [section 5](#coredns-and-how-a-pod-finds-a-service).
- **kube-vip for the API VIP (Phase 8).** A virtual IP (`.10`) that floats between the three servers, using the same ARP trick as MetalLB, so `kubectl` and the agents keep one address when a server dies. The VIP is added to `tls-san`, and the kubeconfigs switch to it. It also removes the "`hl-node1` is also the announcer and the API server" problem.
- **A third node (Phase 8).** `hl-node3` at `.13` gets `10.42.2.0/24`, another flannel tunnel peer and another MetalLB speaker.

---

## 12. Troubleshooting

The method: walk the packet's path in order, and find where it stops. Test each layer on its own, as below.

```text
Mac --ARP--> announcer node --iptables--> Traefik pod --route--> app pod
 (1)               (2)                        (3)                  (4)
```

1. **Does the Mac find the node?** (the name in `/etc/hosts`, ARP, MetalLB)
2. **Does the node have rules for Traefik's Service, with a local Traefik pod?** (kube-proxy, `externalTrafficPolicy: Local`)
3. **Does Traefik have a route for the name?** (Gateway, ListenerSet and HTTPRoute status)
4. **Does the app's pod answer?** (the app, EndpointSlices)

### Step by step

```bash
# on workstation: 1. what does the Mac believe about the name and .30?
grep lab.home.arpa /etc/hosts            # the name must point at 192.168.1.30
arp -n 192.168.1.30                      # no entry or "(incomplete)": nobody answered ARP
klab -n metallb-system get servicel2statuses     # which node announces .30; its MAC should match
sudo arp -d 192.168.1.30                 # forget the entry and ask again (macOS)

# on workstation: 2. skip MetalLB, go straight to the announcer's NodePort
#    (Local policy: only a node with a ready Traefik pod answers)
curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 -H 'Host: hello.lab.home.arpa' http://192.168.1.11:30463
curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 -H 'Host: hello.lab.home.arpa' http://192.168.1.12:30463

# on workstation: 3. does Traefik know the name?
curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/
klab -n hello describe httproute hello   # Accepted and ResolvedRefs must be True
klab -n traefik logs -l app.kubernetes.io/name=traefik --prefix --tail=10

# on workstation: 4. is there anything to send traffic to?
klab -n hello get endpointslices         # empty or missing ENDPOINTS: selector or readiness problem
klab -n hello get pods -o wide
```

```bash
# on hl-node2 (the announcer; confirm with servicel2statuses first)
ip neigh show 192.168.1.30                          # this node's own ARP view
sudo tcpdump -i any -n arp and host 192.168.1.30    # do ARP requests arrive? are replies sent?
sudo tcpdump -i any -n tcp port 80 and host 192.168.1.30   # does the SYN arrive at all?
sudo tcpdump -i any -n udp port 8472                # cross-node pod traffic (VXLAN)
sudo iptables-save -t nat | grep 192.168.1.30       # Service rules exist?
ip route | grep -E 'flannel|cni0'                   # pod routes present?
```

### What each symptom means

| Symptom | Meaning | Where to look |
| --- | --- | --- |
| `EXTERNAL-IP` shows `<pending>` | MetalLB did not assign an address | `klab -n traefik describe svc traefik` for the controller's event. Is the annotation's IP inside the pool `lab`? Does the pool exist and is the controller running? With `autoAssign: false`, a Service **without** the annotation gets nothing. |
| `arp -n` shows `(incomplete)`, `curl` times out | Nobody answers ARP for `.30` | Speaker logs; `servicel2statuses` is empty (no announcer, for example no ready Traefik pod anywhere, under `Local`); the speakers not running; the Mac and nodes on different network segments (Wi-Fi isolation). On the announcer, `tcpdump arp` shows whether the request arrives. |
| `.30` MAC on the Mac is **not** the announcing node's MAC | A stale entry from an old announcer, or **another device** answers for `.30` (address conflict) | `sudo arp -d 192.168.1.30` and retry; run [runbook 06 step 1](runbooks/06-metallb.md#1-check-the-pool-is-free); look for two different MACs for the same IP |
| ARP is fine, but `curl` hangs and `tcpdump` on the node sees the SYN | The node has no (or wrong) rules, or no ready Traefik pod on that node | `iptables-save -t nat \| grep 192.168.1.30`; `klab -n traefik get pods -o wide`; `kube-proxy` is inside the k3s process, so check `sudo journalctl -u k3s` |
| `curl` by name to `.30` fails but the announcer's NodePort works | The problem is only MetalLB or ARP | Speaker logs, ARP cache |
| NodePort fails too | `kube-proxy` rules, or Traefik's pods | Traefik's EndpointSlices and pods, node's iptables |
| Traefik answers `404` | No route matches the name: a typo in the `Host` or in `hostnames`, a request to the bare IP, or the route isn't `Accepted` | `klab get httproute -A`; `describe` the route for `NotAllowedByListeners` or `NoMatchingParent` ([runbook 07 step 7](runbooks/07-traefik.md#7-if-something-is-stuck)) |
| `https://...` shows `TRAEFIK DEFAULT CERT` | No HTTPS listener serves the name: it isn't under `*.lab.home.arpa`, or the ListenerSet isn't programmed | `klab -n traefik describe listenerset lab-https`; the certificate `lab-wildcard` ([runbook 13 step 6](runbooks/13-traefik-tls.md#6-if-something-is-stuck)) |
| Argo CD answers `500 Internal Server Error` over HTTPS | Traefik doesn't accept Argo CD's certificate on the second leg | Traefik's log names the reason; Argo CD's log says which certificate it loaded ([runbook 13 step 6](runbooks/13-traefik-tls.md#6-if-something-is-stuck)) |
| Traefik answers, but `502` or `503` | Traefik found the route, but no ready app pod answers | The app's EndpointSlices and pods; Traefik's log line for the request |
| Works for some requests, hangs for others | Some endpoints are dead or unreachable: a pod on the other node, or the VXLAN tunnel is broken | `klab -n hello get endpointslices` (stale pods?); `tcpdump udp port 8472` on both nodes; pod MTU |
| Fails for about 40 to 50 s after a node went down, then recovers | Normal failover: stale endpoints until the node is `NotReady` ([section 7](#failover-timeline)) | `klab get nodes` |
| Works from the Mac, not from a pod (or the reverse) | Different paths: pods use the Service IP and DNS, the Mac uses the LAN IP | CoreDNS (`klab -n kube-system get pods`), `kubectl exec`ing into a pod with `getent hosts hello.hello.svc.cluster.local` |
| Pod can't resolve names, or resolves slowly | CoreDNS (one replica on `hl-node1`) is down, or the tunnel to it is broken, or `ndots:5` causes extra queries | `klab -n kube-system get pods`; `klab -n hello exec deploy/hello -- cat /etc/resolv.conf` |
| Small requests work, large ones hang | MTU mismatch on the overlay | `ip link` MTU of `flannel.1` and `cni0` (1450 expected on a 1500 LAN) |
| After a router reset, nodes lose DNS or the LAN | Static IP outside DHCP: nodes should keep their addresses | `ip -br addr`, `resolvconf` output |
| Argo CD stays `Progressing` after pushing a Service | Waiting for the Service's IP, or the sync waves | `klab -n argocd describe application NAME` |
| Works on the Mac, not on a phone | Only the Mac has the names in `/etc/hosts` | Expected until local DNS (Phase 4) |

Two cautions: ping isn't a good test here (see [section 6](#how-kube-proxy-implements-a-service)), and `tcpdump -i any` captures a lot. Always filter by `host` and `port`.

---

## 13. Glossary

| Term | Meaning |
| --- | --- |
| **ARP** | Address Resolution Protocol: asks "who has this IP?" by broadcast, answered with a MAC address |
| **Gratuitous ARP** | An unsolicited ARP announcement that makes everyone refresh their cache |
| **BGP** | Border Gateway Protocol: routers exchange routes; MetalLB's alternative mode, not possible here |
| **Broadcast domain** | All devices that receive each other's broadcast frames; here the whole home LAN |
| **CIDR** | Notation `address/prefix`, e.g. `10.42.0.0/16`: how many leading bits are the network |
| **CNI** | Container Network Interface: the plugin API for pod networking; flannel here |
| **Conntrack** | The kernel's table of connections, which makes DNAT/SNAT reversible for replies |
| **DHCP** | Hands out IP addresses, gateway and DNS to devices that ask |
| **DNAT** | Destination NAT: rewriting a packet's destination address, how Services pick pods |
| **SNAT / masquerade** | Source NAT: rewriting the source address, so replies come back to the right place |
| **EndpointSlice** | The list of pod addresses behind a Service |
| **Flannel** | The CNI that connects the pod networks of the nodes |
| **Gateway (default gateway)** | The router address that takes everything not on the local subnet (`192.168.1.1`) |
| **Gateway (Gateway API)** | A Kubernetes object saying which ports and protocols an ingress controller opens; here `traefik-gateway` |
| **GatewayClass** | Names the controller that implements Gateways of that class; here `traefik` |
| **Host header** | The part of an HTTP request that names the site the client wants; how one address serves many apps |
| **HTTPRoute** | Gateway API route: requests for a hostname (and path) go to a Service |
| **Ingress controller** | A proxy that routes incoming HTTP(S) to Services by name and path; Traefik here |
| **iptables / nftables** | Linux packet filtering and rewriting; where `kube-proxy` writes Service rules |
| **kube-proxy** | Component on each node that turns Services and EndpointSlices into iptables rules |
| **MAC address** | The hardware address of a network card, used for local delivery |
| **Memberlist** | Gossip library the MetalLB speakers use to know who is alive |
| **MTU** | Maximum transmission unit: the largest packet an interface sends |
| **NAT** | Network address translation: the router's rewrite of private addresses to its public one |
| **Network namespace** | An isolated network stack; every pod has its own |
| **NodePort** | A port opened on every node for a Service (30000-32767) |
| **Overlay network** | A virtual network carried inside packets of a physical one (VXLAN) |
| **Readiness probe** | A check that decides whether a pod receives Service traffic |
| **Selector / label** | Tags on objects and a query on them; how a Service finds its pods |
| **SNI** | Server Name Indication: the hostname a client sends, unencrypted, at the start of a TLS handshake |
| **TLS passthrough** | The proxy routes by SNI and forwards the connection still encrypted; the app keeps its own certificate. This lab used it for Argo CD until runbook 13 |
| **TLS termination and re-encryption** | The proxy ends the client's TLS, then opens a new TLS connection to the app and checks the app's certificate (a BackendTLSPolicy in Gateway API) |
| **Sysctl** | A kernel setting changed at run time |
| **veth pair** | A virtual Ethernet cable; one end in the pod, one on the node |
| **VIP** | Virtual IP: an address not tied to one machine (MetalLB's, kube-vip's) |
| **VXLAN** | Wraps Ethernet frames in UDP packets (port 8472), flannel's tunnel |
