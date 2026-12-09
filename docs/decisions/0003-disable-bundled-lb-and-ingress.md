# 0003: Disable k3s bundled servicelb and Traefik

- **Status:** accepted
- **Date:** 2026-12-08

## Context

k3s ships with ServiceLB (Klipper) for `LoadBalancer` services and a bundled Traefik ingress. We want MetalLB for real LAN IPs, and we want every platform component managed from Git with pinned versions.

## Options

1. **Keep both bundled**: works out of the box, but servicelb uses node IPs and conflicts with MetalLB; bundled Traefik is upgraded by k3s on its own schedule.
2. **Disable servicelb only**: avoids the MetalLB conflict, but Traefik is still configured through k3s HelmChartConfig rather than our GitOps tree.
3. **Disable both**: install MetalLB and Traefik ourselves through GitOps in Phase 4.

## Decision

Disable both (`disable: [servicelb, traefik]` in `bootstrap/k3s/server-config.yaml`).

## Consequences

- Between Phase 2 and Phase 4 there's no ingress and no LoadBalancer IPs. Use `kubectl port-forward` or NodePort for testing.
- Traefik version and config live in `infrastructure/` like everything else.
- To reverse: remove the entries from `disable` and restart k3s.
