# 0017: Traefik ends TLS, and re-encrypts to Argo CD

- **Status:** accepted
- **Date:** 2026-12-28

## Context

Phase 4's item "Traefik ends TLS itself" ([plan](../plan.md)) needs a certificate that devices trust, and a way to reach Argo CD.

- The lab's CA exists ([runbook 10](../runbooks/10-cert-manager.md)), so Traefik can serve a wildcard certificate for `*.lab.home.arpa`. Each device trusts the CA once. There's no public domain, so Let's Encrypt isn't an option yet.
- Argo CD's UI reaches Traefik today by TLS passthrough ([runbook 07](../runbooks/07-traefik.md)), with Argo CD's own self-signed certificate, so the browser warns.
- Argo CD was installed by hand with Helm ([runbook 05](../runbooks/05-argocd-bootstrap.md)) and doesn't manage itself. Changing its own settings, such as `server.insecure`, means a `helm upgrade` by hand.
- Traefik syncs at wave `-8`, before cert-manager (`-6`, `-5`). Argo CD v3.6 marks a Gateway Degraded when one of its listeners points at a Secret that doesn't exist, and a Degraded wave stalls every later one.

## Options

1. **Plain HTTP behind Traefik:** Traefik ends TLS, and Argo CD runs with `server.insecure` behind it. Fewest parts. But it needs a `helm upgrade` by hand. The hop from Traefik to Argo CD is then unencrypted, including the admin password when the two pods run on different nodes: it crosses the LAN inside flannel's unencrypted tunnel.
2. **Keep passthrough for Argo CD:** Argo CD serves a certificate from the lab's CA itself, and Traefik ends TLS only for the other apps. Encrypted end to end, with no `helm upgrade`. But a passthrough listener and an HTTPS listener would share port 443, which isn't confirmed to work in Traefik. Traefik also can't apply anything at the HTTP level (headers, middlewares) to Argo CD's traffic.
3. **Re-encrypt:** Traefik ends TLS with the wildcard certificate, then opens a second TLS connection to Argo CD (a Gateway API `BackendTLSPolicy`, standard since v1.4 and supported by Traefik v3.8). It checks Argo CD's certificate, also from the lab's CA, against the CA's public certificate. Encrypted end to end, one way in for every app, no `helm upgrade`. Most moving parts. And nothing in the cluster copies the CA's public certificate into a ConfigMap, so it goes into Git by hand.

## Decision

Option 3. Traefik ends TLS for `*.lab.home.arpa` with a wildcard certificate from `homelab-ca`, and re-encrypts to Argo CD, whose own certificate also comes from `homelab-ca`. The HTTPS listener is a `ListenerSet` in its own Application (`traefik-tls`, wave `-4`), after cert-manager. So the listener and its certificate sync together, and the Gateway never points at a missing Secret.

## Consequences

- No more certificate warning on a device that trusts the lab's CA. Every app gets HTTPS by attaching its HTTPRoute to the `lab-https` listener.
- Plain HTTP for any `*.lab.home.arpa` name is redirected to HTTPS. `hello` keeps answering on plain HTTP as well, because earlier runbooks and the failover test use it.
- The CA's public certificate is in Git (`infrastructure/argocd/routes/configmap-homelab-ca.yaml`). That's safe, because it can't sign anything without the CA's key. But a rebuilt cluster makes a new CA: the certificate in Git and on every device must be replaced ([runbook 13](../runbooks/13-traefik-tls.md)). trust-manager could copy it automatically, at the cost of one more component; that's worth revisiting if more backends need the CA.
- Two certificates now renew every 90 days. Traefik and Argo CD both reload theirs without a restart; Argo CD only because its Secret carries the label `app.kubernetes.io/part-of: argocd`, which the Certificate sets.
- The `argocd` command-line tool, if used through Traefik, needs `--grpc-web`.
- It replaces [ADR-0013](0013-gateway-api-for-routing.md)'s expectation that Argo CD would serve plain HTTP behind Traefik (`server.insecure`).
- Reversing it: restore the passthrough listener in Traefik's values and the TLSRoute from Git history, move `argocd-routes` back to wave `-7`, and remove `infrastructure/traefik/tls/` and its Application.
