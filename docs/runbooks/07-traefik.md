# 07: Traefik

Installs Traefik as the cluster's single entry point for web apps. It listens on `192.168.1.30`, a MetalLB address, and sends each request to the right app by hostname. Like MetalLB, it is installed by pushing to Git. At the end, `hello` moves off its own address (`.49`) and is reached by name through Traefik. Run it after [06-metallb](06-metallb.md), from your workstation.

Why: [ADR-0003](../decisions/0003-disable-bundled-lb-and-ingress.md) (our own Traefik instead of k3s's bundled one) and [ADR-0013](../decisions/0013-gateway-api-for-routing.md) (routes are Gateway API `HTTPRoute`s). The addresses are in the [inventory](../hardware-inventory.md).

The files:

| File | What it does |
| --- | --- |
| [`clusters/homelab/apps/traefik.yaml`](../../clusters/homelab/apps/traefik.yaml) | Application: the Traefik Helm chart, sync wave `-8`, namespace `traefik` with Pod Security `restricted` |
| [`infrastructure/traefik/values.yaml`](../../infrastructure/traefik/values.yaml) | Helm values: 2 replicas spread over the nodes, Service on `192.168.1.30`, Gateway API on with the HTTP listener `web`, and room for [runbook 13](13-traefik-tls.md)'s HTTPS ListenerSet, resource limits |
| [`apps/hello/httproute-hello.yaml`](../../apps/hello/httproute-hello.yaml) | The smoke test: `hello.lab.home.arpa` goes to the `hello` Service |
| [`clusters/homelab/apps/argocd-routes.yaml`](../../clusters/homelab/apps/argocd-routes.yaml) | Application: Argo CD's route, sync wave `-3`, after cert-manager. It belongs to [runbook 13](13-traefik-tls.md) now (step 6) |
| [`infrastructure/argocd/routes/`](../../infrastructure/argocd/routes/) | An HTTPRoute with a BackendTLSPolicy: Traefik ends TLS for `argocd.lab.home.arpa` and re-encrypts to Argo CD (runbook 13) |

How it fits together:

- The chart creates a **GatewayClass** `traefik` ("Traefik implements Gateways of this class") and one **Gateway**, `traefik-gateway` in the `traefik` namespace, with an HTTP listener `web`. Its HTTPS listener comes later, from a ListenerSet in [runbook 13](13-traefik-tls.md), because it needs a certificate from cert-manager ([ADR-0017](../decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md)). The Service already opens port 443 for it.
- Each app adds an **HTTPRoute** in its own namespace: "requests for this hostname go to this Service", with the shared Gateway as its parent.
- Traefik watches both and routes accordingly. The Gateway API CRDs that define these kinds come with k3s (v1.7.0), not with the chart.

Version: chart `traefik` **43.4.0**, which ships Traefik **v3.8.3** (first installed as 43.3.1 with v3.8.3 pinned in the values, because that chart still shipped v3.8.2 with known security issues). Renovate proposes newer charts (runbook 09); to look by hand, find newer ones with `helm search repo traefik/traefik --versions` after `helm repo add traefik https://traefik.github.io/charts`, or on the [chart releases page](https://github.com/traefik/traefik-helm-chart/releases).

## 1. Push

Everything is already committed; pushing is the install.

```bash
# on workstation, from the repo root
git status -sb                       # nothing to commit
git push
git log origin/main --oneline -1 -- clusters/homelab/apps/traefik.yaml
```

**Verify:** the last command prints a commit. If it prints nothing, the files aren't on GitHub yet.

## 2. Watch Argo CD install it

Within about 3 minutes, the root app creates the `traefik` Application (wave `-8`, after MetalLB). `argocd-routes` waits for cert-manager (wave `-3`, runbook 13). `hello` picks up its new HTTPRoute at the same time, and `claude-readonly` picks up read access to the new kinds.

```bash
# on workstation
klab -n argocd get applications -w    # Ctrl+C once traefik is Synced and Healthy
```

On the first install that was `traefik`, `argocd-routes`, `metallb`, `metallb-config`, `claude-readonly`, `hello` and `root`, all `Synced` and `Healthy`. On a rebuilt cluster, every Application in Git comes up together; check `traefik` here, and the rest in their own runbooks. If one stays `OutOfSync` or `Degraded` for more than 5 minutes, `klab -n argocd describe application NAME` shows why (see also step 7).

**Verify** Traefik itself:

```bash
# on workstation
klab -n traefik get pods -o wide
klab -n traefik get svc traefik
klab get namespace traefik --show-labels
```

- Pods: two `traefik-...` pods, `Running` and `1/1`, one on each node (`NODE` column).
- Service: `TYPE` `LoadBalancer`, `EXTERNAL-IP` `192.168.1.30`, ports `80` and `443`.
- The namespace has `pod-security.kubernetes.io/enforce=restricted`.

The Service uses `externalTrafficPolicy: Local`. A request stays on the node that receives it, and Traefik sees your device's real IP (step 4). It also means MetalLB only announces `.30` from a node that has a ready Traefik pod. That's why there are two pods, one per node.

**Verify** the Gateway API side:

```bash
# on workstation
klab get gatewayclass
klab -n traefik get gateway
klab -n hello get httproute
```

- GatewayClass `traefik`, `ACCEPTED` `True`.
- Gateway `traefik-gateway`, `CLASS` `traefik`, `ADDRESS` `192.168.1.30`, `PROGRAMMED` `True`.
- HTTPRoute `hello` with `HOSTNAMES` `["hello.lab.home.arpa"]`.

Claude's read-only identity can now see these too, except Traefik's middlewares, which can hold password hashes. Check it with the `kc` function from [runbook 04](04-claude-readonly-access.md), step 2:

```bash
# on workstation
kc() { kubectl --kubeconfig="$HOME/.kube/homelab-claude.yaml" "$@"; }
kc auth can-i list httproutes.gateway.networking.k8s.io -n hello   # yes
kc auth can-i list ingressroutes.traefik.io -n traefik             # yes
kc auth can-i list middlewares.traefik.io -n traefik               # no
```

## 3. Reach hello by name

Traefik picks the app from the hostname the client asks for (the HTTP `Host` header). There's no local DNS yet, so tell `curl` which address the name has with `--resolve`:

```bash
# on workstation
curl -s --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/ | grep '<title>'
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.1.30/
```

**Verify:** the first command prints `<title>Welcome to nginx!</title>`. The second prints `404`: Traefik answered, but no route matches the bare IP. A timeout instead means the request never reached Traefik (see step 7).

Check that the route was accepted:

```bash
# on workstation
klab -n hello get httproute hello -o jsonpath='{range .status.parents[*].conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
```

**Verify:** it prints `Accepted=True Accepted` and `ResolvedRefs=True ResolvedRefs`, once per parent: `web`, and after runbook 13 also `https`. The full story, with messages, is in `klab -n hello describe httproute hello`.

To open it in the Mac's browser, add the name to `/etc/hosts`. This affects only this Mac, and you remove the line again once local DNS serves the name:

```bash
# on workstation
echo '192.168.1.30 hello.lab.home.arpa' | sudo tee -a /etc/hosts
```

**Verify:** <http://hello.lab.home.arpa> shows the nginx welcome page. Your phone can't use this trick; it reaches hello by name once local DNS is set up.

When that time comes, take out every `*.lab.home.arpa` line again, including Argo CD's from [runbook 13 step 5](13-traefik-tls.md#5-check-https-from-the-mac) (BSD `sed` needs the `.bak` suffix):

```bash
# on workstation
sudo sed -i.bak '/\.lab\.home\.arpa/d' /etc/hosts && sudo rm /etc/hosts.bak
```

## 4. See the request in Traefik's access log

```bash
# on workstation
curl -s -o /dev/null --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/
klab -n traefik logs -l app.kubernetes.io/name=traefik --prefix --tail=3
```

**Verify:** one pod's log has a line starting with your Mac's LAN address (`192.168.1.x`), then `"GET / HTTP/1.1" 200`, then the router name, which contains `hello`. A `10.42.x.x` address instead means the client IP was replaced on the way, so `externalTrafficPolicy` isn't `Local`.

## 5. Move hello off its own address

Now that Traefik serves hello by name, hello's Service no longer needs a LAN address. Ask Claude to:

- make [`apps/hello/service-hello.yaml`](../../apps/hello/service-hello.yaml) a `ClusterIP` Service again, with no `metallb.io/loadBalancerIPs` annotation;
- mark `.49` free in the [inventory](../hardware-inventory.md);
- point [`scripts/metallb-failover-test.sh`](../../scripts/metallb-failover-test.sh) at Traefik (`192.168.1.30`, namespace and Service `traefik`), sending hello's name as the `Host` header, since `.49` is gone and the bare IP answers `404`;
- commit the change.

Then push:

```bash
# on workstation, from the repo root
git push
```

Within about 3 minutes Argo CD applies it, and MetalLB releases `.49`:

```bash
# on workstation
klab -n hello get svc hello
klab -n metallb-system get servicel2statuses
curl -s --resolve hello.lab.home.arpa:80:192.168.1.30 http://hello.lab.home.arpa/ | grep '<title>'
curl -s -m 5 http://192.168.1.49 || echo "no answer on .49"
```

**Verify:**

- `hello` is `TYPE` `ClusterIP` with no `EXTERNAL-IP`.
- `servicel2statuses` lists only the Traefik Service.
- The request by name still prints the nginx title.
- `.49` prints `no answer on .49`.

## 6. Reach Argo CD by name

A port-forward to Argo CD dies whenever `hl-node1` restarts or the pod moves. A route through Traefik doesn't. That route now comes from [runbook 13](13-traefik-tls.md) ([ADR-0017](../decisions/0017-tls-at-traefik-re-encrypt-to-argocd.md)): Traefik ends TLS with a certificate from the lab's CA, then re-encrypts to Argo CD. It needs cert-manager ([runbook 10](10-cert-manager.md)), so it doesn't come up with this runbook. Until then, use the port-forward from [runbook 05](05-argocd-bootstrap.md).

Skip this step, also on a rebuilt cluster: runbook 13 steps 4 and 5 check Argo CD's route, and add the `/etc/hosts` line for it.

When this runbook first ran (2026-12-21), this step routed Argo CD through a TLS passthrough listener `websecure` and a TLSRoute, `infrastructure/argocd/routes/tlsroute-argocd.yaml`, with Argo CD's self-signed certificate. Runbook 13 replaced both; Git's history still has them, in the commits before `219a510`.

## 7. If something is stuck

- **The `traefik` app is `Degraded` with no pods**: `klab -n traefik get events --sort-by=.lastTimestamp | tail` and look for `FailedCreate`. A message with `violates PodSecurity "restricted"` means a values change broke the pod's security settings. Undo it in Git.
- **`EXTERNAL-IP` stays `<pending>`**: `klab -n traefik describe svc traefik` shows MetalLB's reason. Check that the annotation names `192.168.1.30` and that the address is in the pool.
- **Gateway not `PROGRAMMED`**: `klab -n traefik describe gateway traefik-gateway` shows the condition's message. Also check the GatewayClass is `ACCEPTED`. If it isn't, Traefik isn't running its Gateway provider: look for `kubernetesgateway` errors with `klab -n traefik logs -l app.kubernetes.io/name=traefik --prefix | grep -i gateway`.
- **HTTPRoute not `Accepted`**:
  - `NotAllowedByListeners` means the Gateway's listener doesn't allow routes from the `hello` namespace (`namespacePolicy` in the values).
  - `NoMatchingParent` means the `parentRefs` name, namespace or `sectionName` doesn't match the Gateway.
- **`404` with the hostname**: the `Host` the request sent doesn't match `hostnames` in the HTTPRoute. Check the spelling in both places.
- **`https://argocd.lab.home.arpa` fails** (a certificate warning, `TRAEFIK DEFAULT CERT` or `500`): see [runbook 13 step 6](13-traefik-tls.md#6-if-something-is-stuck).
- **Both Traefik pods on one node** (for example after a node reboot): the spread rule is a preference, not a requirement, so that a single node can run both. Move one back with `klab -n traefik rollout restart deployment traefik`.

## 8. Record it

Done on 2026-12-21; runbook 13 has changed the Argo CD parts since.

- Tick **Traefik** in Phase 4 of the [plan](../plan.md).
- Update [`docs/architecture.md`](../architecture.md): web apps are reached by name through Traefik on `192.168.1.30`, routed by HTTPRoutes, and the Argo CD UI by TLS passthrough.
- Update [`docs/networking.md`](../networking.md): its walk-throughs use `hello` on `.49`; they become a request through Traefik on `.30`. The Argo CD UI is reached through Traefik, not only a port-forward; `.30` is in use, not planned; and the sync-wave table gains `-8` (`traefik`) and `-7` (`argocd-routes`).
- Write a journal entry for the day.
- Commit, and push.
