# 0013: Gateway API for HTTP routing through Traefik

- **Status:** accepted
- **Date:** 2026-12-21

## Context

Traefik is the cluster's entry point in Phase 4 ([ADR-0003](0003-disable-bundled-lb-and-ingress.md)): one MetalLB address (`192.168.1.30`) for every web app, routed by hostname.
Something has to tell Traefik which hostname goes to which Service, and Traefik reads three kinds of object for that.
k3s already installs the Gateway API CRDs (v1.7.0, standard channel), so none of the three needs an extra install.
The owner is learning Kubernetes, so the API we pick should be the one worth knowing outside this lab too.

## Options

1. **Ingress**: the classic API, supported by every controller and by almost every Helm chart. But it is frozen: anything beyond host and path (redirects, headers, weights) needs controller-specific annotations, and one object mixes the platform's concerns (TLS, entry point) with the app's.
2. **Traefik's IngressRoute CRDs**: the richest Traefik features (middlewares, TCP/UDP routing), but only Traefik understands them, so routes would have to be rewritten for any other controller.
3. **Gateway API (`Gateway` + `HTTPRoute`)**: the successor to Ingress, maintained by Kubernetes SIG Network and implemented by Traefik, Envoy Gateway, Cilium, NGINX and others. It splits roles: the platform owns the `Gateway` (address, listeners, TLS), and each app owns its `HTTPRoute`. Redirects, header changes and traffic splits are built in. Some third-party charts don't ship an `HTTPRoute` yet.

## Decision

Gateway API for every route this repo writes: one shared `Gateway` (`traefik-gateway` in the `traefik` namespace, created by the chart) that apps attach `HTTPRoute`s to.
Traefik's Ingress provider stays on for charts that only ship an Ingress, and its own CRDs stay on for middlewares Gateway API can't express.

## Consequences

- Apps don't touch Traefik's settings: an app adds an `HTTPRoute` in its own namespace and names the shared Gateway as its parent.
- The Gateway lets routes from any namespace attach (`from: All`). That's fine with one owner; a shared cluster would limit it with a label selector.
- Until cert-manager, the `websecure` listener passes TLS through untouched (a `TLSRoute`), for Argo CD, which brings its own certificate. (Replaced by [ADR-0017](0017-tls-at-traefik-re-encrypt-to-argocd.md): Traefik ends TLS and re-encrypts to Argo CD, with an HTTPRoute.)
- With cert-manager, Traefik ends TLS itself on the same Gateway, with a trusted certificate, and routes become `HTTPRoute`s again. Argo CD then has to serve plain HTTP behind Traefik (`server.insecure`), or Traefik would talk HTTP to a server that redirects to HTTPS. (Amended by [ADR-0017](0017-tls-at-traefik-re-encrypt-to-argocd.md): Traefik re-encrypts to Argo CD instead.) cert-manager supports Gateway API, but only once it's switched on (`enableGatewayAPI: true` in its config).
- The CRD version follows k3s. Before a k3s upgrade, check that the Traefik release in use supports the Gateway API version the new k3s ships.
- To reverse: turn off `providers.kubernetesGateway` in `infrastructure/traefik/values.yaml` and rewrite each `HTTPRoute` as an Ingress. That's about a dozen lines per app. A `TLSRoute` has no Ingress equivalent; it becomes Traefik's `IngressRouteTCP` with `tls.passthrough`.
